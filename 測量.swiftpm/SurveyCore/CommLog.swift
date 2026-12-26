import Foundation

/// 受信機との通信を、端末内に時刻つきで残す。あとから不具合を追うための記録。
public enum CommLogKind: String, Sendable {
    case link = "LINK"
    case nmea = "NMEA"
    case nmeaBad = "NMEA-BAD"
    case rtcm = "RTCM"
    case ntrip = "NTRIP"
    case fix = "FIX"
    case config = "CONFIG"
}

public enum CommLogFormat {
    /// `<端末時刻> gnss=<UTC|-> <KIND> <本文>`。本文の改行は潰し、資格情報らしき語は伏せる。
    public static func line(kind: CommLogKind, text: String, device: Date, gnssUTC: Date?) -> String {
        let g = gnssUTC.map(stamp) ?? "-"
        let body = redact(text).replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ")
        return "\(stamp(device)) gnss=\(g) \(kind.rawValue) \(body)\n"
    }

    /// NTRIP のパスワード・Authorization 行をログへ出さない。
    public static func redact(_ text: String) -> String {
        let pattern = "(Authorization: Basic |password=|Password: )[^ \\r\\n&]+"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1***")
    }

    /// `$...*HH` のチェックサム検査。無い・不一致なら false。
    public static func nmeaChecksumOK(_ sentence: String) -> Bool {
        let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("$"), let star = s.lastIndex(of: "*") else { return false }
        let body = String(s[s.index(after: s.startIndex)..<star])
        let given = String(s[s.index(after: star)...])
        guard given.count == 2, let want = UInt8(given, radix: 16) else { return false }
        var sum: UInt8 = 0
        for byte in body.utf8 { sum ^= byte }
        return sum == want
    }

    /// GGA の品質値（第7欄）。0=無効 1=単独 2=DGPS 4=FIX 5=FLOAT。
    public static func ggaQuality(_ sentence: String) -> Int? {
        guard sentence.hasPrefix("$"), sentence.dropFirst(3).hasPrefix("GGA") else { return nil }
        let fields = sentence.split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count > 6 else { return nil }
        return Int(fields[6])
    }

    public static func qualityName(_ quality: Int) -> String {
        switch quality {
        case 0: return "無効"
        case 1: return "単独"
        case 2: return "DGPS"
        case 4: return "FIX"
        case 5: return "FLOAT"
        default: return "品質\(quality)"
        }
    }

    static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}

/// 書き込みは直列のキューでまとめて行い、画面の動きを止めない。
public final class CommLog: @unchecked Sendable {
    public struct Summary: Equatable, Sendable {
        public var files: Int
        public var bytes: Int
    }

    public let directory: URL
    public let maxFileBytes: Int
    public let maxTotalBytes: Int
    public var enabled: Bool

    private let queue = DispatchQueue(label: "artsx.commlog")
    private var buffer: [String] = []
    private var flushScheduled = false
    private var lastQuality: Int?
    private let batchDelay: TimeInterval

    public init(
        directory: URL,
        maxFileBytes: Int = 512 * 1024,
        maxTotalBytes: Int = 4 * 1024 * 1024,
        enabled: Bool = true,
        batchDelay: TimeInterval = 0.5
    ) {
        self.directory = directory
        self.maxFileBytes = maxFileBytes
        self.maxTotalBytes = maxTotalBytes
        self.enabled = enabled
        self.batchDelay = batchDelay
    }

    public func log(_ kind: CommLogKind, _ text: String, gnssUTC: Date? = nil, at: Date = Date()) {
        guard enabled else { return }
        let line = CommLogFormat.line(kind: kind, text: text, device: at, gnssUTC: gnssUTC)
        queue.sync {
            self.buffer.append(line)
            guard !self.flushScheduled else { return }
            self.flushScheduled = true
            self.queue.asyncAfter(deadline: .now() + self.batchDelay) { self.writeBuffered() }
        }
    }

    /// 受け取った NMEA 1行。そのまま残し、不一致は別種で残し、GGA の品質が変わったら FIX 行を足す。
    public func logNMEA(_ sentence: String, gnssUTC: Date? = nil, at: Date = Date()) {
        let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled else { return }
        if !CommLogFormat.nmeaChecksumOK(s) {
            log(.nmeaBad, s, gnssUTC: gnssUTC, at: at)
            return
        }
        log(.nmea, s, gnssUTC: gnssUTC, at: at)
        guard let quality = CommLogFormat.ggaQuality(s) else { return }
        let changed: Bool = queue.sync {
            let different = lastQuality != quality
            lastQuality = quality
            return different
        }
        if changed {
            let fields = s.split(separator: ",", omittingEmptySubsequences: false)
            let sats = fields.count > 7 ? String(fields[7]) : "?"
            log(.fix, "\(CommLogFormat.qualityName(quality)) 衛星数=\(sats)", gnssUTC: gnssUTC, at: at)
        }
    }

    /// 書き終わるまで待つ。試験の直前に使う。
    public func flush() {
        queue.sync { writeBuffered() }
    }

    private func writeBuffered() {
        flushScheduled = false
        guard !buffer.isEmpty else { return }
        let data = Data(buffer.joined().utf8)
        buffer.removeAll(keepingCapacity: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var current = currentFile()
        let size = (try? current.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > 0 && size + data.count > maxFileBytes {
            current = newFile()
        }
        if FileManager.default.fileExists(atPath: current.path) {
            if let handle = try? FileHandle(forWritingTo: current) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: current)
        }
        prune()
    }

    private func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.hasPrefix("commlog-") && $0.pathExtension == "log" }
            .sorted { lhs, rhs in
                let a = Self.stamp(of: lhs.lastPathComponent)
                let b = Self.stamp(of: rhs.lastPathComponent)
                if a.time != b.time { return a.time < b.time }
                return a.index < b.index
            }
    }

    private func currentFile() -> URL {
        files().last ?? newFile()
    }

    private func newFile() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stamp = formatter.string(from: Date())
        let used = files().map { Self.stamp(of: $0.lastPathComponent) }.filter { $0.time == stamp }.map(\.index)
        let n = used.isEmpty ? 0 : (used.max() ?? 0) + 1
        let name = n == 0 ? "commlog-\(stamp).log" : "commlog-\(stamp)-\(n).log"
        return directory.appendingPathComponent(name)
    }

    /// 合計が上限を超えたら古いファイルから消す。いま書いている最新は消さない。
    private func prune() {
        var list = files()
        func total() -> Int {
            list.reduce(0) { sum, url in
                sum + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        while list.count > 1 && total() > maxTotalBytes {
            let oldest = list.removeFirst()
            try? FileManager.default.removeItem(at: oldest)
        }
    }

    public func summary() -> Summary {
        flush()
        let list = files()
        let bytes = list.reduce(0) { sum, url in
            sum + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return Summary(files: list.count, bytes: bytes)
    }

    public func fileURLs() -> [URL] {
        flush()
        return files()
    }

    /// "commlog-<時刻>.log" / "commlog-<時刻>-<n>.log" を（時刻, n）に分ける。
    static func stamp(of name: String) -> (time: String, index: Int) {
        var body = name
        if body.hasPrefix("commlog-") { body.removeFirst("commlog-".count) }
        if body.hasSuffix(".log") { body.removeLast(4) }
        if let dash = body.lastIndex(of: "-") {
            let tail = body[body.index(after: dash)...]
            if let n = Int(tail), body[..<dash].contains("T") {
                return (String(body[..<dash]), n)
            }
        }
        return (body, 0)
    }
}

import Foundation

/// 図面・座標のサーバー送信（F-53）。最初の版は送るだけ。位置合わせは次の版。
public enum ZumenLimits {
    public static let drawingBytes = 50 * 1_024 * 1_024
    public static let coordinateBytes = 10 * 1_024 * 1_024
    public static let siteDrawings = 60
    public static let siteBytes = 400 * 1_024 * 1_024
    /// 送信と合わせの待ち。順番待ち 540 秒より長くする。
    public static let uploadTimeout: TimeInterval = 900
    public static let drawingExtensions: Set<String> = ["dxf", "dwg", "sfc", "p21", "jww", "pdf"]
    public static let coordinateExtensions: Set<String> = ["sima", "sim", "csv", "xlsx", "xls", "txt"]
}

public enum ZumenFileKind: String, Equatable, Sendable {
    case drawing
    case coordinate
}

public struct ZumenFile: Equatable, Sendable, Identifiable {
    public var id: String { "\(kind.rawValue):\(name)" }
    public var name: String
    public var kind: ZumenFileKind
    public var byteCount: Int
    public var url: URL?

    public init(name: String, kind: ZumenFileKind, byteCount: Int, url: URL? = nil) {
        self.name = name
        self.kind = kind
        self.byteCount = byteCount
        self.url = url
    }
}

public struct ZumenPlan: Equatable, Sendable {
    public var drawings: [ZumenFile]
    public var coordinates: [ZumenFile]
    public var chosenCoordinate: ZumenFile?
    public var blocked: [ZumenFailure]

    public init(drawings: [ZumenFile], coordinates: [ZumenFile], chosenCoordinate: ZumenFile?, blocked: [ZumenFailure]) {
        self.drawings = drawings
        self.coordinates = coordinates
        self.chosenCoordinate = chosenCoordinate
        self.blocked = blocked
    }

    public var coordinateChoices: [ZumenFile] { coordinates }

    public var needsCoordinateChoice: Bool { coordinates.count > 1 && chosenCoordinate == nil }

    public var sendItems: [ZumenFile] {
        var items = drawings
        if let chosenCoordinate { items.append(chosenCoordinate) }
        else if coordinates.count == 1 { items.append(coordinates[0]) }
        return items
    }

    public var drawingCount: Int { drawings.count }
    public var coordinateCount: Int { chosenCoordinate != nil || coordinates.count == 1 ? 1 : 0 }
    public var totalBytes: Int { sendItems.reduce(0) { $0 + $1.byteCount } }

    public var confirmText: String {
        "図面 \(drawingCount)枚、座標 \(coordinateCount)件（合わせて \(ZumenCopy.megabytes(totalBytes))）をサーバーへ送ります。"
    }
}

public struct ZumenFailure: Error, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var reason: String

    public init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }
}

public struct ZumenSendOutcome: Equatable, Sendable {
    public var drawingsSent: Int
    public var coordinatePoints: Int
    public var failures: [ZumenFailure]
    public var remaining: [ZumenFile]
    public var offline: Bool
    public var cancelled: Bool

    public init(
        drawingsSent: Int,
        coordinatePoints: Int,
        failures: [ZumenFailure],
        remaining: [ZumenFile],
        offline: Bool,
        cancelled: Bool
    ) {
        self.drawingsSent = drawingsSent
        self.coordinatePoints = coordinatePoints
        self.failures = failures
        self.remaining = remaining
        self.offline = offline
        self.cancelled = cancelled
    }

    public var allSucceeded: Bool { failures.isEmpty && remaining.isEmpty && !offline && !cancelled }

    public var doneText: String {
        "送りました。図面 \(drawingsSent)枚、座標 \(coordinatePoints)点"
    }

    public var partialText: String {
        "\(failures.count)枚は送れませんでした。"
    }
}

public enum ZumenCopy {
    public static let childNotice = "図面は司令塔が送ります"
    public static let offline = "電波がありません。つながってから、もう一度押してください。"
    public static let unreadableReply = "サーバーの返事を読めませんでした。"
    public static let send = "送る"
    public static let cancel = "やめる"
    public static let close = "閉じる"
    public static let retryRest = "残りを送る"
    public static let button = "サーバー送信"

    public static func progress(done: Int, total: Int) -> String {
        "送っています（\(done)/\(total)）"
    }

    public static func megabytes(_ bytes: Int) -> String {
        let mb = Double(bytes) / 1_024.0 / 1_024.0
        if bytes == 0 { return "0MB" }
        if mb < 0.1 { return "0.1MB" }
        if mb >= 10 { return "\(Int(mb.rounded()))MB" }
        return String(format: "%.1fMB", mb)
    }
}

public enum ZumenSite {
    /// 業務口で開いた現場は `S-…` をそのまま使う。それ以外は端末の現場番号。
    public static func number(businessSiteID: String?, deviceSiteID: String) -> String {
        if let business = businessSiteID?.trimmingCharacters(in: .whitespacesAndNewlines),
           business.hasPrefix("S-"),
           isAllowed(business) {
            return business
        }
        let cleaned = sanitize(deviceSiteID)
        return cleaned.isEmpty ? "local" : cleaned
    }

    public static func isShared(_ site: String) -> Bool {
        site.hasPrefix("S-")
    }

    public static func isAllowed(_ raw: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return (1...64).contains(raw.count) && raw.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    public static func sanitize(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let filtered = String(raw.unicodeScalars.filter { allowed.contains($0) }.map(Character.init))
        if filtered.isEmpty { return "" }
        return String(filtered.prefix(64))
    }
}

public enum ZumenClassify {
    public static func kind(fileName: String) -> ZumenFileKind? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ZumenLimits.drawingExtensions.contains(ext) { return .drawing }
        if ZumenLimits.coordinateExtensions.contains(ext) { return .coordinate }
        return nil
    }
}

public enum ZumenPlanBuilder {
    public static func plan(files: [ZumenFile], chosenCoordinateName: String? = nil) -> ZumenPlan {
        var drawings: [ZumenFile] = []
        var coordinates: [ZumenFile] = []
        var blocked: [ZumenFailure] = []
        var seen = Set<String>()
        for file in files {
            let key = "\(file.kind.rawValue):\(file.name.lowercased())"
            if seen.contains(key) { continue }
            seen.insert(key)
            switch file.kind {
            case .drawing:
                if file.byteCount > ZumenLimits.drawingBytes {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが大きすぎます。50MBまでです。"))
                } else if file.byteCount < 1 {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが空です"))
                } else {
                    drawings.append(file)
                }
            case .coordinate:
                if file.byteCount > ZumenLimits.coordinateBytes {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが大きすぎます。10MBまでです。"))
                } else if file.byteCount < 1 {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが空です"))
                } else {
                    coordinates.append(file)
                }
            }
        }
        drawings.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        coordinates.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if drawings.count > ZumenLimits.siteDrawings {
            let extra = drawings.suffix(from: ZumenLimits.siteDrawings)
            for file in extra {
                blocked.append(ZumenFailure(name: file.name, reason: "1つの現場に置ける図面は、60枚・合わせて400MBまでです"))
            }
            drawings = Array(drawings.prefix(ZumenLimits.siteDrawings))
        }
        var chosen: ZumenFile?
        if let chosenCoordinateName {
            chosen = coordinates.first { $0.name == chosenCoordinateName }
        } else if coordinates.count == 1 {
            chosen = coordinates[0]
        }
        var plan = ZumenPlan(drawings: drawings, coordinates: coordinates, chosenCoordinate: chosen, blocked: blocked)
        if plan.totalBytes > ZumenLimits.siteBytes {
            plan.blocked.append(ZumenFailure(name: "この現場", reason: "1つの現場に置ける図面は、60枚・合わせて400MBまでです"))
        }
        return plan
    }
}

public enum ZumenReply {
    /// 失敗の理由はサーバーの `ayamari` をそのまま出す。JSON でない時だけ端末の文。
    public static func ayamari(code: Int, body: Data) -> String? {
        if (200..<300).contains(code) { return nil }
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let text = obj["ayamari"] as? String,
           !text.isEmpty {
            return text
        }
        if code == 0 { return ZumenCopy.offline }
        return ZumenCopy.unreadableReply
    }

    public static func coordinatePoints(from body: Data) -> Int {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return 0 }
        if let n = obj["ten"] as? Int { return n }
        if let n = obj["ten"] as? Double { return Int(n) }
        return 0
    }
}

public enum ZumenSiteFiles {
    /// 設計・下敷きの図面と、座標簿の座標ファイルを集める。
    public static func collect(projectName: String, at root: URL) -> [ZumenFile] {
        guard let directory = try? ProjectStore.projectDirectory(projectName, at: root) else { return [] }
        var files: [ZumenFile] = []
        files.append(contentsOf: scan(directory.appendingPathComponent("設計", isDirectory: true), kind: .drawing))
        files.append(contentsOf: scan(directory.appendingPathComponent("下敷き", isDirectory: true), kind: .drawing))
        files.append(contentsOf: scan(directory.appendingPathComponent("座標簿", isDirectory: true), kind: .coordinate))
        return files
    }

    public static func saveCoordinateOriginal(data: Data, fileName: String, projectName: String, at root: URL) throws {
        guard ZumenClassify.kind(fileName: fileName) == .coordinate else { return }
        let url = try ProjectStore.controlCatalogURL(projectName: projectName, at: root, fileName: fileName)
        try data.write(to: url, options: .atomic)
    }

    private static func scan(_ folder: URL, kind: ZumenFileKind) -> [ZumenFile] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return urls.compactMap { url in
            let name = url.lastPathComponent
            if name == "sheet.json" || name.hasSuffix(".json") && kind == .drawing { return nil }
            guard ZumenClassify.kind(fileName: name) == kind else { return nil }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile != false else { return nil }
            let size = values?.fileSize ?? ((try? Data(contentsOf: url))?.count ?? 0)
            return ZumenFile(name: name, kind: kind, byteCount: size, url: url)
        }
    }
}

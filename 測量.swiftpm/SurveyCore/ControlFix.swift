import Foundation

public struct ControlObservation: Sendable, Equatable {
    public var position: GeodeticPosition
    public var fixDurationSeconds: TimeInterval
    public var horizontalAccuracyMeters: Double
    public var verticalAccuracyMeters: Double?
    public var satelliteCount: Int?
    public var epochCount: Int

    public init(
        position: GeodeticPosition,
        fixDurationSeconds: TimeInterval,
        horizontalAccuracyMeters: Double,
        verticalAccuracyMeters: Double?,
        satelliteCount: Int?,
        epochCount: Int = 0
    ) {
        self.position = position
        self.fixDurationSeconds = fixDurationSeconds
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
        self.verticalAccuracyMeters = verticalAccuracyMeters
        self.satelliteCount = satelliteCount
        self.epochCount = epochCount
    }
}

/// 基準点は RTK FIX が続いているあいだだけ記録できる。FLOAT と単独は始められない。
/// 観測の途中で FIX が切れたら、それまでの秒数は捨ててやり直す。
public struct ControlFixSession: Sendable, Equatable {
    public private(set) var fixBeganAt: Date?
    public private(set) var latest: GeodeticPosition?
    public private(set) var restarted = false
    public private(set) var epochCount = 0

    public init() {}

    /// 強制終了の直前まで続いていた FIX。秒数は開始時刻から数え直す。
    public init(restoring began: Date?, latest: GeodeticPosition?, epochCount: Int, restarted: Bool) {
        fixBeganAt = began
        self.latest = latest
        self.epochCount = epochCount
        self.restarted = restarted
    }

    public mutating func observe(_ position: GeodeticPosition, at time: Date) {
        latest = position
        if position.isTrustedRTKFix {
            if fixBeganAt == nil {
                fixBeganAt = time
                epochCount = 1
            } else {
                epochCount += 1
            }
            restarted = false
            return
        }
        if fixBeganAt != nil {
            fixBeganAt = nil
            epochCount = 0
            restarted = true
        }
    }

    /// 段階が下がったとき、続いている FIX の秒数を捨てる。測位そのものは止めない。
    public mutating func abort() {
        guard fixBeganAt != nil else { return }
        fixBeganAt = nil
        epochCount = 0
        restarted = true
    }

    public var canRecord: Bool {
        fixBeganAt != nil && latest?.isTrustedRTKFix == true
    }

    public func continuousSeconds(at now: Date) -> TimeInterval? {
        guard let began = fixBeganAt, latest?.isTrustedRTKFix == true else { return nil }
        return max(0, now.timeIntervalSince(began))
    }

    /// FIX が続いていないときは nil。切れたあとは、新しい FIX が付くまで nil。
    public func record(at now: Date) -> ControlObservation? {
        guard let latest, latest.isTrustedRTKFix, let seconds = continuousSeconds(at: now) else { return nil }
        return ControlObservation(
            position: latest,
            fixDurationSeconds: seconds,
            horizontalAccuracyMeters: latest.horizontalAccuracyMeters,
            verticalAccuracyMeters: latest.verticalAccuracyMeters,
            satelliteCount: latest.satelliteCount,
            epochCount: epochCount
        )
    }
}

public enum PointNamer {
    public static let defaultPrefix = "T"
    public static let prefixLimit = 30

    /// 入力した文字をそのまま使う。空、改行、制御文字、見えない文字、31文字以上は使わない。
    public static func normalizePrefix(_ raw: String) -> String? {
        guard raw.unicodeScalars.allSatisfy({ scalar in
            !scalar.properties.isDefaultIgnorableCodePoint
                && scalar.properties.generalCategory != .format
                && scalar.properties.generalCategory != .lineSeparator
                && scalar.properties.generalCategory != .paragraphSeparator
                && !CharacterSet.controlCharacters.contains(scalar)
                && !CharacterSet.newlines.contains(scalar)
        }) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= prefixLimit else { return nil }
        return trimmed
    }

    /// 数えるときだけ、全角と半角、大文字と小文字を同じにする。
    public static func fold(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.uppercased()
    }

    /// 接頭辞のあとに数字だけが続く名前。`K12-1` や `K5+3` は数えない。
    public static func countedNumber(name: String, prefix raw: String) -> Int? {
        guard let prefix = normalizePrefix(raw) else { return nil }
        let foldedName = fold(name)
        let foldedPrefix = fold(prefix)
        let stem = endsWithDigit(foldedPrefix) ? foldedPrefix + "-" : foldedPrefix
        guard foldedName.hasPrefix(stem) else { return nil }
        let rest = foldedName.dropFirst(stem.count)
        guard !rest.isEmpty, rest.allSatisfy(\.isNumber), let number = Int(rest), number > 0 else { return nil }
        return number
    }

    /// 使用済みの最大番号の次。消した番号や改名で空いた番号は使わない。
    public static func nextName(prefix raw: String, existing: Set<String>, highWater: Int = 0) -> String? {
        guard let prefix = normalizePrefix(raw) else { return nil }
        let counted = existing.compactMap { countedNumber(name: $0, prefix: prefix) }.max() ?? 0
        let number = max(highWater, counted) + 1
        guard number <= 100_000 else { return nil }
        if endsWithDigit(prefix) { return "\(prefix)-\(number)" }
        return "\(prefix)\(number)"
    }

    private static func endsWithDigit(_ prefix: String) -> Bool {
        prefix.last?.isNumber == true
    }
}

/// 現場ごと・接頭辞ごとの使用済み最大番号。消しても下げない。
public struct PointSequenceStore: Codable, Equatable, Sendable {
    public static let fileName = "point-sequence.json"
    /// 現場名 → 数えるときの接頭辞 → 最大番号。
    public var highWater: [String: [String: Int]]

    public init(highWater: [String: [String: Int]] = [:]) {
        self.highWater = highWater
    }

    public func maximum(project: String, prefix: String) -> Int {
        highWater[project]?[PointNamer.fold(prefix)] ?? 0
    }

    public mutating func note(project: String, prefix: String, names: some Sequence<String>) {
        guard let normalized = PointNamer.normalizePrefix(prefix) else { return }
        let key = PointNamer.fold(normalized)
        var site = highWater[project] ?? [:]
        var current = site[key] ?? 0
        for name in names {
            if let number = PointNamer.countedNumber(name: name, prefix: normalized) {
                current = max(current, number)
            }
        }
        site[key] = current
        highWater[project] = site
    }

    public static func load(from directory: URL) -> PointSequenceStore {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(PointSequenceStore.self, from: data) else {
            return PointSequenceStore()
        }
        return stored
    }

    public func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

/// 測った端末の名前。未設定なら機種名を使う。
public enum DeviceNameStore {
    public static let fileName = "device-name.json"
    public static let limit = 30

    public static func sanitize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= limit else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ scalar in
            !CharacterSet.controlCharacters.contains(scalar) && !CharacterSet.newlines.contains(scalar)
        }) else { return nil }
        return trimmed
    }

    public static func resolved(stored: String?, machine: String) -> String {
        if let stored, let clean = sanitize(stored) { return clean }
        let fallback = machine.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "iPhone" : String(fallback.prefix(limit))
    }

    public static func load(from directory: URL) -> String? {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(String.self, from: data) else { return nil }
        return sanitize(stored)
    }

    public static func save(_ name: String?, to directory: URL) throws {
        let url = directory.appendingPathComponent(fileName)
        guard let name, let clean = sanitize(name) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(clean).write(to: url, options: .atomic)
    }
}

/// 点名の頭文字。記録が無いときは「共通」。記録ごとに別の頭文字を覚えておく。
public struct PointPrefixStore: Codable, Equatable, Sendable {
    public static let sharedKey = "共通"
    public static let fileName = "point-prefixes.json"
    public var activeKey: String
    public var prefixes: [String: String]

    public init(activeKey: String = PointPrefixStore.sharedKey, prefixes: [String: String] = [:]) {
        self.activeKey = activeKey
        self.prefixes = prefixes
    }

    public func prefix(for key: String?) -> String {
        prefixes[key ?? activeKey] ?? prefixes[activeKey] ?? ""
    }

    /// 現場ごとの接頭辞。記録が無いときはその現場の共通。
    public func prefix(project: String, record: String?) -> String {
        let scoped = Self.scopedKey(project: project, record: record ?? Self.sharedKey)
        if let value = prefixes[scoped], !value.isEmpty { return value }
        let shared = Self.scopedKey(project: project, record: Self.sharedKey)
        if let value = prefixes[shared], !value.isEmpty { return value }
        return prefix(for: record)
    }

    public mutating func setPrefix(_ prefix: String, project: String, record: String?) {
        let key = Self.scopedKey(project: project, record: record ?? Self.sharedKey)
        activeKey = key
        prefixes[key] = prefix
    }

    public static func scopedKey(project: String, record: String) -> String {
        "\(project)\u{1f}\(record)"
    }

    public static func load(from directory: URL) -> PointPrefixStore {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(PointPrefixStore.self, from: data) else {
            return PointPrefixStore()
        }
        return stored
    }

    public func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

/// プロジェクトを開いていないときも、点名が飛ばせるように現場フォルダへ残す。
public enum SiteCoordinateBook {
    public static let fileName = "座標簿.json"

    public static func load(from directory: URL) -> [CoordinateBookEntry] {
        if FieldJournal.exists(in: directory) {
            let stored = FieldJournal(directory: directory).bookEntries()
            if !stored.isEmpty { return stored }
        }
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CoordinateBookEntry].self, from: data)) ?? []
    }

    public static func append(_ entry: CoordinateBookEntry, to directory: URL) throws {
        try FieldJournal(directory: directory).upsertBook(entry)
    }
}

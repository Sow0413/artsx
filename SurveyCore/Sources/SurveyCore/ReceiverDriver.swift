import Foundation

/// 項目の裏付け。動かすのは確認できたものだけ。推測、不明、知らない言葉は動かさない。
public enum ReceiverCheck: String, Sendable {
    case field, code, document, guess, unknown

    public var executable: Bool { self == .field || self == .code || self == .document }

    init(wire: String?) { self = wire.flatMap(ReceiverCheck.init(rawValue:)) ?? .unknown }
}

/// NMEA を出させる手順。`start` を書いて `readyText` を待ち、`nmea` を書く。
public struct ReceiverBootScript: Equatable, Sendable {
    public var start: Data
    public var readyText: String
    public var readyWait: TimeInterval
    public var nmea: Data
    public var nmeaWait: TimeInterval
    public var maxRetries: Int

    public init(start: Data, readyText: String, readyWait: TimeInterval, nmea: Data, nmeaWait: TimeInterval, maxRetries: Int) {
        self.start = start
        self.readyText = readyText
        self.readyWait = readyWait
        self.nmea = nmea
        self.nmeaWait = nmeaWait
        self.maxRetries = maxRetries
    }

    public static let viDoc = ReceiverBootScript(
        start: ViDocLink.startCommand, readyText: "ready", readyWait: ViDocLink.readyWaitSeconds,
        nmea: ViDocLink.nmeaCommand, nmeaWait: ViDocLink.nmeaWaitSeconds, maxRetries: ViDocLink.maxStartRetries
    )
}

/// 機種のプロファイルのうち、この端末が受信機を動かすのに使う部分。
/// 接続の口、補正の渡し方、開始の手順のどれかが確認できていなければ作らない。
public struct ReceiverDriver: Equatable, Sendable {
    public struct Frames: Equatable, Sendable {
        public var action: String
        public var commands: Set<UInt8>
        public var payloads: ClosedRange<UInt8>
    }

    public var id: String
    public var gatt: ReceiverGATT
    public var maxChunkBytes: Int
    public var chunkIntervalMs: Int
    public var boot: ReceiverBootScript
    /// 確認できた `55` 形の命令だけ。
    public var frames: [Frames]
    /// 観測中の生データ出力の切り替え。中身は RawCapture が作り、元の値へ戻す。
    public var allowsRawCapture: Bool

    public func chunkSize(maximumWriteLength: Int) -> Int {
        min(maxChunkBytes, max(ViDocLink.minimumChunkBytes, maximumWriteLength))
    }

    /// この命令を受信機へ書いてよいか。
    public func permits(_ command: Data) -> Bool {
        let bytes = [UInt8](command)
        guard bytes.count == 4 || bytes.count == 10, bytes[0] == 0x55 else { return false }
        return frames.contains { $0.commands.contains(bytes[1]) && $0.payloads.contains(bytes[2]) }
    }
}

/// サーバーのプロファイルの1版。
public struct ReceiverDriverTable: Equatable, Sendable {
    public static let schema = 1
    public static let maximumBytes = 500_000

    public enum Failure: Error, Equatable { case tooLarge, unreadable, unknownSchema(Int) }

    public var version: Int
    public private(set) var drivers: [String: ReceiverDriver]

    /// 読めない機種は落とし、読める機種だけを残す。
    public init(serverJSON data: Data, platform: String = "ios") throws {
        guard data.count <= Self.maximumBytes else { throw Failure.tooLarge }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw Failure.unreadable }
        guard wire.schema == Self.schema else { throw Failure.unknownSchema(wire.schema) }
        version = wire.version
        drivers = [:]
        for item in wire.profiles {
            if let driver = item.value?.driver(platform: platform) { drivers[driver.id] = driver }
        }
    }

    /// 同梱の版。viDoc だけ。
    public static let bundled: ReceiverDriverTable = {
        guard let table = try? ReceiverDriverTable(serverJSON: Data(bundledJSON.utf8)) else {
            preconditionFailure("同梱のプロファイルが読めない")
        }
        return table
    }()

    static let bundledJSON = """
    {"schema":1,"version":0,"profiles":[{
      "id":"vidoc",
      "links":[
        {"platform":"ios","transport":"ble","service":"FFF0","notify":"FFF1","write":"FFF2","check":"field"},
        {"platform":"android","transport":"ble","service":"FFF0","notify":"FFF1","write":"FFF2","check":"field"}],
      "corrections":[
        {"platform":"ios","via":"same_link","format":"rtcm3","max_chunk":180,"interval_ms":12,"check":"code"},
        {"platform":"android","via":"same_link","format":"rtcm3","max_chunk":180,"interval_ms":12,"check":"code"}],
      "start":{"max_retries":3,"steps":[
        {"hex":"73 74 61 72 74 0D 0A","until":"ready","wait_ms":1000,"check":"code"},
        {"hex":"02 6E 6D 65 61 03","until":"nmea","wait_ms":3000,"check":"code"}]},
      "frames":[
        {"action":"switch","commands":[22],"payload":[1,1],"check":"field"},
        {"action":"version","commands":[0],"payload":[1,1],"check":"code"},
        {"action":"tilt","commands":[11],"payload":[0,6],"check":"field"},
        {"action":"laser_on","commands":[4,20],"payload":[0,0],"check":"field"},
        {"action":"laser_off","commands":[5,21],"payload":[0,0],"check":"code"},
        {"action":"laser_status","commands":[9],"payload":[0,0],"check":"code"},
        {"action":"laser_range","commands":[1,2,3,17,18,19],"payload":[1,30],"check":"code"}],
      "raw_capture":{"method":"ubx_valset_ram","check":"code"}
    }]}
    """

    private struct Wire: Decodable {
        var schema: Int
        var version: Int
        var profiles: [Lenient<Item>]
    }

    /// 1件の形が違っても、ほかの機種は読む。
    private struct Lenient<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private struct Item: Decodable {
        struct Link: Decodable {
            var platform: String
            var transport: String
            var service: String?
            var notify: String?
            var write: String?
            var check: String?
        }
        struct Correction: Decodable {
            var platform: String
            var via: String
            var format: String
            var max_chunk: Int?
            var interval_ms: Int?
            var check: String?
        }
        struct Start: Decodable {
            struct Step: Decodable {
                var hex: String
                var until: String
                var wait_ms: Int
                var check: String?
            }
            var max_retries: Int
            var steps: [Step]
        }
        struct Frame: Decodable {
            var action: String
            var commands: [Int]
            var payload: [Int]
            var check: String?
        }
        struct Raw: Decodable {
            var method: String
            var check: String?
        }

        var id: String
        var links: [Link]
        var corrections: [Correction]
        var start: Start
        var frames: [Frame]?
        var raw_capture: Raw?

        func driver(platform: String) -> ReceiverDriver? {
            guard let link = links.first(where: {
                $0.platform == platform && $0.transport == "ble" && ReceiverCheck(wire: $0.check).executable
            }), let service = link.service, let notify = link.notify, let write = link.write,
                [service, notify, write].allSatisfy(ReceiverDatabase.isUUID) else { return nil }
            guard let correction = corrections.first(where: {
                $0.platform == platform && $0.via == "same_link" && $0.format == "rtcm3"
                    && ReceiverCheck(wire: $0.check).executable
            }), let chunk = correction.max_chunk, (ViDocLink.minimumChunkBytes...512).contains(chunk),
                let interval = correction.interval_ms, (1...1_000).contains(interval) else { return nil }
            guard let boot = script else { return nil }
            return ReceiverDriver(
                id: id,
                gatt: ReceiverGATT(service: service, notify: notify, write: write),
                maxChunkBytes: chunk,
                chunkIntervalMs: interval,
                boot: boot,
                frames: Self.withLightOff((frames ?? []).compactMap(Self.usable)),
                allowsRawCapture: raw_capture.map {
                    $0.method == "ubx_valset_ram" && ReceiverCheck(wire: $0.check).executable
                } ?? false
            )
        }

        /// 今のアプリが知っている手順の形は、書いて `ready` を待ち、書いて NMEA を待つ、だけ。
        private var script: ReceiverBootScript? {
            guard start.steps.count == 2, (0...10).contains(start.max_retries),
                  start.steps.allSatisfy({ ReceiverCheck(wire: $0.check).executable && (100...30_000).contains($0.wait_ms) }),
                  !start.steps[0].until.isEmpty, start.steps[0].until != "nmea", start.steps[1].until == "nmea",
                  let first = Self.text(start.steps[0].hex), let second = Self.text(start.steps[1].hex) else { return nil }
            return ReceiverBootScript(
                start: first, readyText: start.steps[0].until, readyWait: Double(start.steps[0].wait_ms) / 1_000,
                nmea: second, nmeaWait: Double(start.steps[1].wait_ms) / 1_000, maxRetries: start.max_retries
            )
        }

        /// 開始の手順に書けるのは文字の命令だけ。UBX や `55` 形、穴あき `<...>` は通さない。
        private static func text(_ hex: String) -> Data? {
            let parts = hex.split(separator: " ")
            let bytes = parts.compactMap { $0.count == 2 ? UInt8($0, radix: 16) : nil }
            guard !bytes.isEmpty, bytes.count == parts.count, bytes.count <= 64, bytes[0] != 0x55,
                  bytes.allSatisfy({ (0x20..<0x7F).contains($0) || [0x02, 0x03, 0x0A, 0x0D].contains($0) }),
                  !bytes.contains(0x3C), !bytes.contains(0x3E) else { return nil }
            return Data(bytes)
        }

        /// 消す命令が確認できていなければ、点ける命令と測る命令も使わない。
        private static func withLightOff(_ frames: [ReceiverDriver.Frames]) -> [ReceiverDriver.Frames] {
            let lights: Set<UInt8> = [1, 2, 3, 4, 17, 18, 19, 20]
            guard !frames.contains(where: { $0.commands.isSuperset(of: [5, 21]) && $0.payloads.contains(0) }) else { return frames }
            return frames.filter { $0.commands.isDisjoint(with: lights) }
        }

        private static func usable(_ frame: Frame) -> ReceiverDriver.Frames? {
            let commands = frame.commands.compactMap(UInt8.init(exactly:))
            let ends = frame.payload.compactMap(UInt8.init(exactly:))
            guard ReceiverCheck(wire: frame.check).executable, !commands.isEmpty, commands.count == frame.commands.count,
                  frame.payload.count == 2, ends.count == 2, ends[0] <= ends[1] else { return nil }
            return ReceiverDriver.Frames(action: frame.action, commands: Set(commands), payloads: ends[0]...ends[1])
        }
    }
}

/// 今使うプロファイル。サーバーの版で動かせない機種は、同梱の版のまま動かす。
public final class ReceiverDriverLibrary: @unchecked Sendable {
    public static let shared = ReceiverDriverLibrary(file: defaultFile)

    private let lock = NSLock()
    private let file: URL?
    private var held: ReceiverDriverTable

    public init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? ReceiverDriverTable(serverJSON: data) {
            held = saved
        } else {
            held = .bundled
        }
    }

    public var version: Int {
        lock.lock()
        defer { lock.unlock() }
        return held.version
    }

    public func driver(for profileID: String) -> ReceiverDriver? {
        lock.lock()
        defer { lock.unlock() }
        return held.drivers[profileID] ?? ReceiverDriverTable.bundled.drivers[profileID]
    }

    /// 新しい版だけを受け入れて端末に残す。
    @discardableResult
    public func accept(_ data: Data) throws -> Bool {
        let next = try ReceiverDriverTable(serverJSON: data)
        lock.lock()
        defer { lock.unlock() }
        guard next.version > held.version else { return false }
        held = next
        if let file {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return true
    }

    private static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("receiver-profiles.json")
    }
}

extension ArtsAccount {
    /// 受信機の動かし方を取り直す。取れないときは手元の版のまま。使うのは次の接続から。
    @discardableResult
    public func refreshReceiverDrivers(into library: ReceiverDriverLibrary = .shared) async -> ReceiverRefresh {
        guard let me = identity else { return .kept }
        var headers = ["Authorization": "Device \(me.deviceId) \(me.token)"]
        let version = library.version
        if version > 0 { headers["If-None-Match"] = "\"\(version)\"" }
        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let (code, data) = try? await http.exchange(
            method: "GET", url: root + "\(ArtsServer.fieldPath)/v1/receiver-profiles", headers: headers, body: nil
        ) else { return .kept }
        if code == 304 { return .unchanged }
        guard code == 200, let changed = try? library.accept(data) else { return .kept }
        return changed ? .updated : .unchanged
    }
}

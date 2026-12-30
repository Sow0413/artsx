import Foundation

/// サーバーの機種データベースの1版。読めない接続方法は「準備中」に落とし、機種は残す。
public struct ReceiverDatabase: Equatable, Sendable {
    public static let schema = 1
    public static let maximumBytes = 2_000_000

    public var version: Int
    public var models: [ReceiverModel]

    public enum Failure: Error, Equatable { case tooLarge, unreadable, unknownSchema(Int), empty }

    /// アプリに同梱の一覧。サーバーの版は必ずこれより新しい。
    public static let bundled = ReceiverDatabase(version: 0, models: ReceiverCatalog.bundledModels)

    public init(version: Int, models: [ReceiverModel]) {
        self.version = version
        self.models = models
    }

    public init(serverJSON data: Data, platform: String = "ios") throws {
        guard data.count <= Self.maximumBytes else { throw Failure.tooLarge }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw Failure.unreadable }
        guard wire.schema == Self.schema else { throw Failure.unknownSchema(wire.schema) }
        var profiles: [String: ReceiverProfile] = [:]
        for item in wire.profiles where item.platforms.contains(platform) {
            if let profile = item.usable { profiles[item.id] = profile }
        }
        let builtIn = [ReceiverCatalog.viDoc, ReceiverCatalog.generic, ReceiverCatalog.r10]
        var seen = Set(builtIn.map(\.id))
        var models = builtIn
        for item in wire.models where !item.id.isEmpty && !item.name.isEmpty && seen.insert(item.id).inserted {
            models.append(ReceiverModel(
                id: item.id,
                maker: item.maker,
                name: item.name,
                registrations: item.registrations ?? [],
                profile: item.profiles.lazy.compactMap { profiles[$0] }.first ?? .pending
            ))
        }
        guard models.count > builtIn.count else { throw Failure.empty }
        self.init(version: wire.version, models: models)
    }

    private struct Wire: Decodable {
        var schema: Int
        var version: Int
        var profiles: [WireProfile]
        var models: [WireModel]
    }

    private struct WireModel: Decodable {
        var id: String
        var maker: String
        var name: String
        var registrations: [String]?
        var profiles: [String]
    }

    private struct WireGATT: Decodable {
        var service: String
        var notify: String
        var write: String
    }

    private struct WireProfile: Decodable {
        var id: String
        var transport: String
        var gatt: WireGATT?
        var handshake: String
        var name_prefixes: [String]?
        var platforms: [String]
        var verified: Bool?
        var note: String?

        /// ViDoc の手順と命令はアプリの中だけにある。サーバーの行では、流しっぱなしの BLE だけを受け入れる。
        /// レーザーや生データの命令も ViDoc 専用なので、ほかの機種に機能の印が付いていても使わない。
        var usable: ReceiverProfile? {
            guard transport == "ble", handshake == "streaming", let gatt,
                  [gatt.service, gatt.notify, gatt.write].allSatisfy(ReceiverDatabase.isUUID) else { return nil }
            let prefixes = (name_prefixes ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return ReceiverProfile(
                id: id,
                gatt: ReceiverGATT(service: gatt.service, notify: gatt.notify, write: gatt.write),
                handshake: .streaming,
                namePrefixes: prefixes,
                fieldVerified: verified ?? false,
                note: note ?? ""
            )
        }
    }

    /// CBUUID は形の違う文字列で落ちる。16、32、128 ビットの形だけを通す。
    static func isUUID(_ text: String) -> Bool {
        if text.count == 4 || text.count == 8 {
            return text.allSatisfy { $0.isASCII && $0.isHexDigit }
        }
        return text.count == 36 && UUID(uuidString: text) != nil
    }
}

/// 今使う機種一覧。サーバーから受けた最新版 → 端末に残した版 → 同梱、の順。
public final class ReceiverLibrary: @unchecked Sendable {
    public static let shared = ReceiverLibrary(file: defaultFile)

    private let lock = NSLock()
    private let file: URL?
    private var held: ReceiverDatabase

    public init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? ReceiverDatabase(serverJSON: data) {
            held = saved
        } else {
            held = .bundled
        }
    }

    public var database: ReceiverDatabase {
        lock.lock()
        defer { lock.unlock() }
        return held
    }

    /// 新しい版だけを受け入れて端末に残す。読めない返事では今の一覧を変えない。
    @discardableResult
    public func accept(_ data: Data) throws -> Bool {
        let next = try ReceiverDatabase(serverJSON: data)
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
            .appendingPathComponent("receivers.json")
    }
}

extension ArtsAccount {
    public enum ReceiverRefresh: Equatable, Sendable { case updated, unchanged, kept }

    /// 機種一覧を取り直す。圏外、席なし、読めない返事では手元の一覧のまま（kept）。
    @discardableResult
    public func refreshReceivers(into library: ReceiverLibrary = .shared) async -> ReceiverRefresh {
        guard let me = identity else { return .kept }
        var headers = ["Authorization": "Device \(me.deviceId) \(me.token)"]
        let version = library.database.version
        if version > 0 { headers["If-None-Match"] = "\"\(version)\"" }
        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let (code, data) = try? await http.exchange(
            method: "GET", url: root + "\(ArtsServer.fieldPath)/v1/receivers", headers: headers, body: nil
        ) else { return .kept }
        if code == 304 { return .unchanged }
        guard code == 200, let changed = try? library.accept(data) else { return .kept }
        return changed ? .updated : .unchanged
    }
}

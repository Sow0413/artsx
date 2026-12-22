import Foundation

/// BLE でつなぐ口。機種ごとに UUID だけが違う。
public struct ReceiverGATT: Equatable, Sendable {
    public var service: String
    public var notify: String
    public var write: String

    public init(service: String, notify: String, write: String) {
        self.service = service
        self.notify = notify
        self.write = write
    }
}

/// つないだあと、NMEA が出るまでの手順。
public enum ReceiverHandshake: Equatable, Sendable {
    /// `start` → `ready` → `nmea`。ViDoc だけ。
    case viDoc
    /// 電源を入れれば NMEA が流れている。何も書かない。
    case streaming
}

/// 機種固有の機能。無い機種へは、その命令を一切送らない。
public struct ReceiverCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let laser = ReceiverCapabilities(rawValue: 1 << 0)
    public static let tilt = ReceiverCapabilities(rawValue: 1 << 1)
    /// 観測中に UBX の生データ出力を切り替えて残す。
    public static let rawCapture = ReceiverCapabilities(rawValue: 1 << 2)
}

/// 受信機ごとに違う所だけをまとめたもの。NMEA の読み取り、RTCM の送り込み、判定は全機種で共通。
public struct ReceiverProfile: Identifiable, Equatable, Sendable {
    public var id: String
    /// この端末から直接つなぐ口。nil は口の仕様が未確定で、選べない。
    public var gatt: ReceiverGATT?
    public var handshake: ReceiverHandshake
    public var capabilities: ReceiverCapabilities
    /// 広告の名前の先頭。ViDoc は名前以外も見るので使わない。
    public var namePrefixes: [String]
    public var fieldVerified: Bool
    public var note: String

    public init(
        id: String,
        gatt: ReceiverGATT?,
        handshake: ReceiverHandshake = .streaming,
        capabilities: ReceiverCapabilities = [],
        namePrefixes: [String] = [],
        fieldVerified: Bool = false,
        note: String
    ) {
        self.id = id
        self.gatt = gatt
        self.handshake = handshake
        self.capabilities = capabilities
        self.namePrefixes = namePrefixes
        self.fieldVerified = fieldVerified
        self.note = note
    }

    public var connectable: Bool { gatt != nil }

    public static let viDoc = ReceiverProfile(
        id: "vidoc",
        gatt: ReceiverGATT(service: "FFF0", notify: "FFF1", write: "FFF2"),
        handshake: .viDoc,
        capabilities: [.laser, .tilt, .rawCapture],
        fieldVerified: true,
        note: "実機で確認済み"
    )

    /// UUID と名前はメーカー公開のサンプル（github.com/bizstationjp/DroggerSampleAppiOS）による。
    public static let droggerBLE = ReceiverProfile(
        id: "drogger-ble",
        gatt: ReceiverGATT(
            service: "0BABA001-0000-1000-8000-00805F9B34FB",
            notify: "0BABA002-0000-1000-8000-00805F9B34FB",
            write: "0BABA003-0000-1000-8000-00805F9B34FB"
        ),
        namePrefixes: ["RZS", "RWS", "DG-PRO1RWS"],
        note: "実機未確認。受信機を BLE 用ファームウェアにしてください"
    )

    public static let pending = ReceiverProfile(id: "pending", gatt: nil, note: "接続は準備中")

    public func matches(
        localName: String,
        serviceUUIDs: [String] = [],
        overflowServiceUUIDs: [String] = [],
        serviceDataUUIDs: [String] = [],
        manufacturerData: Data? = nil
    ) -> Bool {
        switch handshake {
        case .viDoc:
            return ViDocDiscovery.matches(
                localName: localName,
                serviceUUIDs: serviceUUIDs,
                overflowServiceUUIDs: overflowServiceUUIDs,
                serviceDataUUIDs: serviceDataUUIDs,
                manufacturerData: manufacturerData
            )
        case .streaming:
            guard let gatt else { return false }
            let advertised = (serviceUUIDs + overflowServiceUUIDs).map { $0.uppercased() }
            if advertised.contains(gatt.service.uppercased()) { return true }
            let name = localName.uppercased()
            return namePrefixes.contains { name.hasPrefix($0.uppercased()) }
        }
    }
}

/// 画面で選ぶ1機種。
public struct ReceiverModel: Identifiable, Equatable, Sendable {
    public var id: String
    public var maker: String
    public var name: String
    /// 国土地理院の登録。「1級 第235号」。無い機種は空。
    public var registrations: [String]
    public var profile: ReceiverProfile

    public init(id: String, maker: String, name: String, registrations: [String], profile: ReceiverProfile) {
        self.id = id
        self.maker = maker
        self.name = name
        self.registrations = registrations
        self.profile = profile
    }
}

public enum ReceiverCatalog {
    /// 名前は IMU 校正の記録の鍵にもなっている。変えない。
    public static let viDoc = ReceiverModel(
        id: "vidoc", maker: "viGram", name: "ViDoc", registrations: [], profile: .viDoc
    )

    private static let unregistered: [ReceiverModel] = [
        viDoc,
        ReceiverModel(id: "drogger-rws", maker: drogger, name: "RWS", registrations: [], profile: .droggerBLE),
        ReceiverModel(id: "drogger-dg-pro1rws", maker: drogger, name: "DG-PRO1RWS", registrations: [], profile: .droggerBLE),
        ReceiverModel(id: "allynav-r10", maker: "AllyNav", name: "R10", registrations: [], profile: .pending)
    ]

    private static let drogger = "ビズステーション（Drogger）"

    static let bundledModels: [ReceiverModel] = unregistered + registered(ReceiverRegistry.table)
        .filter { !ReceiverRegistry.fixedStations.contains($0.id) }

    public static var models: [ReceiverModel] { ReceiverLibrary.shared.database.models }

    /// この端末でつなげる機種。
    public static var connectable: [ReceiverModel] { models.filter(\.profile.connectable) }

    public static func model(id: String?) -> ReceiverModel? {
        guard let id else { return nil }
        return models.first { $0.id == id }
    }

    /// 空白区切りの語をすべて含む機種。空なら全件。
    public static func search(_ text: String) -> [ReceiverModel] {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return models }
        return models.filter { model in
            let line = "\(model.maker) \(model.name) \(model.registrations.joined(separator: " "))".lowercased()
            return words.allSatisfy { line.contains($0) }
        }
    }

    static func registered(_ table: String) -> [ReceiverModel] {
        table.split(separator: "\n").compactMap { row in
            let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 4 else { return nil }
            return ReceiverModel(
                id: "gsi-\(cells[0])-\(cells[1])",
                maker: cells[2] == "ビズステーション" ? drogger : cells[2],
                name: cells[3],
                registrations: ["\(cells[0])級 第\(cells[1])号"],
                profile: cells[3].hasPrefix("RZS") ? .droggerBLE : .pending
            )
        }
    }
}

/// 選んだ機種は端末ごとに残す。現場を切り替えても変わらない。
public struct ReceiverSelection {
    public static let key = "survey.receiver.model"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 未選択と、つなげない機種が残っていたときは ViDoc。
    public var current: ReceiverModel {
        guard let stored = ReceiverCatalog.model(id: defaults.string(forKey: Self.key)),
              stored.profile.connectable else { return ReceiverCatalog.viDoc }
        return stored
    }

    /// つなげない機種は残さない。
    @discardableResult
    public func select(_ model: ReceiverModel) -> Bool {
        guard model.profile.connectable else { return false }
        defaults.set(model.id, forKey: Self.key)
        return true
    }
}

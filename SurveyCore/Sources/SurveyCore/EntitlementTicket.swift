import Foundation

/// サーバーが発行する署名付き権利票。署名の対象は、この JSON のバイト列そのもの。
/// クライアントでエンコードし直したバイトには、署名が合わない。
///
/// 鍵 `ver` `kid` `seat_id` `device_id` `tenant_id` `plan` `features` `status`
/// `store` `iat` `exp` `grace_until` `server_time`。時刻は Unix 秒。
public struct EntitlementTicket: Equatable, Sendable {
    public static let supportedVersion = 1

    public var ver: Int
    public var kid: String
    public var seatId: String
    public var deviceId: String
    public var tenantId: String
    public var plan: SubscriptionPlan
    public var features: [PaidFeature]
    public var status: TicketStatus
    public var store: TicketStore
    public var iat: Date
    public var exp: Date
    public var graceUntil: Date?
    public var serverTime: Date

    public init(
        ver: Int = EntitlementTicket.supportedVersion,
        kid: String,
        seatId: String,
        deviceId: String,
        tenantId: String,
        plan: SubscriptionPlan,
        features: [PaidFeature],
        status: TicketStatus,
        store: TicketStore,
        iat: Date,
        exp: Date,
        graceUntil: Date? = nil,
        serverTime: Date
    ) {
        self.ver = ver
        self.kid = kid
        self.seatId = seatId
        self.deviceId = deviceId
        self.tenantId = tenantId
        self.plan = plan
        self.features = features
        self.status = status
        self.store = store
        self.iat = iat
        self.exp = exp
        self.graceUntil = graceUntil
        self.serverTime = serverTime
    }

    /// 期限切れ・保留・返金・失効は有料を開けない。猶予中だけは猶予期限まで開ける。
    public func grantsPaidAccess(at now: Date) -> Bool {
        switch status {
        case .active:
            if now <= exp { return true }
            if let graceUntil, now <= graceUntil { return true }
            return false
        case .grace:
            return now <= (graceUntil ?? exp)
        case .expired, .onHold, .refunded, .revoked:
            return false
        }
    }

    public static func decode(_ data: Data) throws -> EntitlementTicket {
        try JSONDecoder().decode(EntitlementTicket.self, from: data)
    }

    /// テストと、サーバーへ渡す前の下書き用。署名対象のバイトはサーバーが確定する。
    public func encodedPayload() throws -> Data {
        try JSONEncoder.entitlement.encode(self)
    }
}

public enum TicketStatus: String, Codable, Sendable, Equatable {
    case active
    case grace
    case expired
    case onHold = "on_hold"
    case refunded
    case revoked
}

public enum TicketStore: String, Codable, Sendable, Equatable {
    case appStore = "app_store"
    case play
    case none
}

extension EntitlementTicket: Codable {
    enum CodingKeys: String, CodingKey {
        case ver
        case kid
        case seatId = "seat_id"
        case deviceId = "device_id"
        case tenantId = "tenant_id"
        case plan
        case features
        case status
        case store
        case iat
        case exp
        case graceUntil = "grace_until"
        case serverTime = "server_time"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ver = try container.decode(Int.self, forKey: .ver)
        kid = try container.decode(String.self, forKey: .kid)
        seatId = try container.decode(String.self, forKey: .seatId)
        deviceId = try container.decode(String.self, forKey: .deviceId)
        tenantId = try container.decode(String.self, forKey: .tenantId)
        plan = try container.decode(SubscriptionPlan.self, forKey: .plan)
        let rawFeatures = try container.decode([String].self, forKey: .features)
        features = rawFeatures.compactMap(PaidFeature.init(rawValue:))
        status = try container.decode(TicketStatus.self, forKey: .status)
        store = try container.decode(TicketStore.self, forKey: .store)
        iat = try Self.decodeUnix(container, .iat)
        exp = try Self.decodeUnix(container, .exp)
        graceUntil = try Self.decodeUnixIfPresent(container, .graceUntil)
        serverTime = try Self.decodeUnix(container, .serverTime)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ver, forKey: .ver)
        try container.encode(kid, forKey: .kid)
        try container.encode(seatId, forKey: .seatId)
        try container.encode(deviceId, forKey: .deviceId)
        try container.encode(tenantId, forKey: .tenantId)
        try container.encode(plan, forKey: .plan)
        try container.encode(features.map(\.rawValue), forKey: .features)
        try container.encode(status, forKey: .status)
        try container.encode(store, forKey: .store)
        try container.encode(UnixTime.seconds(iat), forKey: .iat)
        try container.encode(UnixTime.seconds(exp), forKey: .exp)
        if let graceUntil {
            try container.encode(UnixTime.seconds(graceUntil), forKey: .graceUntil)
        } else {
            try container.encodeNil(forKey: .graceUntil)
        }
        try container.encode(UnixTime.seconds(serverTime), forKey: .serverTime)
    }

    private static func decodeUnix(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Date {
        if let seconds = try? container.decode(Int64.self, forKey: key) {
            return UnixTime.date(seconds)
        }
        if let seconds = try? container.decode(Double.self, forKey: key) {
            return Date(timeIntervalSince1970: seconds)
        }
        throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "unix seconds")
    }

    private static func decodeUnixIfPresent(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) throws -> Date? {
        guard container.contains(key), try container.decodeNil(forKey: key) == false else { return nil }
        return try decodeUnix(container, key)
    }
}

extension JSONEncoder {
    static var entitlement: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

public enum TicketRejection: Equatable, Sendable {
    case verifierNotConfigured
    case invalidSignature
    case malformedPayload
    case unknownKey
    case unsupportedVersion
}

public enum TicketVerificationResult: Equatable, Sendable {
    case verified(EntitlementTicket)
    case rejected(TicketRejection)
}

/// Ed25519 の検証口。公開鍵とテストベクトルが決まるまで、本番の鍵はここに置かない。
public protocol EntitlementTicketVerifier: Sendable {
    /// 公開鍵が入り、署名を確かめられるとき true。空の鍵は false。
    var isConfigured: Bool { get }
    func verify(signedPayload: Data, signature: Data) -> TicketVerificationResult
}

extension EntitlementTicketVerifier {
    public var isConfigured: Bool { true }
}

public struct UnconfiguredTicketVerifier: EntitlementTicketVerifier {
    public init() {}

    public var isConfigured: Bool { false }

    public func verify(signedPayload: Data, signature: Data) -> TicketVerificationResult {
        .rejected(.verifierNotConfigured)
    }
}

/// サーバーから受け取る、署名とその対象バイト。
public struct SignedTicketEnvelope: Codable, Equatable, Sendable {
    public var payload: Data
    public var signature: Data

    public init(payload: Data, signature: Data) {
        self.payload = payload
        self.signature = signature
    }
}

public struct SeatSyncRequest: Equatable, Sendable {
    public var appAccountToken: UUID
    public var deviceId: String
    public var seatId: String?
    public var tenantId: String?
    public var store: TicketStore

    public init(
        appAccountToken: UUID,
        deviceId: String,
        seatId: String? = nil,
        tenantId: String? = nil,
        store: TicketStore = .appStore
    ) {
        self.appAccountToken = appAccountToken
        self.deviceId = deviceId
        self.seatId = seatId
        self.tenantId = tenantId
        self.store = store
    }
}

public enum SeatSyncError: Error, Equatable, Sendable {
    case notConfigured
    case transport(String)
}

/// 座席の同期口。サーバー仕様が決まったら、この先に実装を差す。
public protocol SeatSyncing: Sendable {
    /// サーバーへ権利票を取りに行けるとき true。未接続は false。
    var isConfigured: Bool { get }
    func fetchTicket(_ request: SeatSyncRequest) async throws -> SignedTicketEnvelope
}

extension SeatSyncing {
    public var isConfigured: Bool { true }
}

public struct UnconfiguredSeatSync: SeatSyncing {
    public init() {}

    public var isConfigured: Bool { false }

    public func fetchTicket(_ request: SeatSyncRequest) async throws -> SignedTicketEnvelope {
        throw SeatSyncError.notConfigured
    }
}

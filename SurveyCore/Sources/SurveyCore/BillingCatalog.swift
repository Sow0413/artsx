import Foundation

/// App Store / Play で同じ ID を使う購読カタログ。
/// 有料機能のロックは `EntitlementController.enforced` が true のとき入る。v1 の既定は true。
public enum SubscriptionPlan: String, Codable, CaseIterable, Sendable, Equatable, Hashable {
    case free
    case standard
    case advance

    /// ストアの商品 ID。無料には商品が無い。
    public var productID: String? {
        switch self {
        case .free:
            return nil
        case .standard:
            return "artsx_standard"
        case .advance:
            return "artsx_advance"
        }
    }

    public init?(productID: String) {
        switch productID {
        case SubscriptionPlan.standard.productID:
            self = .standard
        case SubscriptionPlan.advance.productID:
            self = .advance
        default:
            return nil
        }
    }

    /// 月額。円。
    public var priceYen: Int {
        switch self {
        case .free:
            return 0
        case .standard:
            return 2_980
        case .advance:
            return 7_980
        }
    }

    public var priceLabel: String {
        switch self {
        case .free:
            return "¥0"
        case .standard:
            return "¥2,980"
        case .advance:
            return "¥7,980"
        }
    }

    /// 高いプランほど大きい。Advance は Standard の機能をすべて含む。
    public var rank: Int {
        switch self {
        case .free:
            return 0
        case .standard:
            return 1
        case .advance:
            return 2
        }
    }

    /// Apple のサブスクリプションレベル。1 が最上位。同じグループに入れる。
    public var storeKitLevel: Int? {
        switch self {
        case .free:
            return nil
        case .advance:
            return 1
        case .standard:
            return 2
        }
    }

    public func includes(_ feature: PaidFeature) -> Bool {
        switch feature.tier {
        case .free:
            return true
        case .standard:
            return self == .standard || self == .advance
        case .advance:
            return self == .advance
        }
    }
}

public enum EntitlementTier: String, Codable, Sendable, Equatable {
    case free
    case standard
    case advance
}

/// 機能の枠。`commander` は枠だけで、指揮塔の中身はこのリポジトリに置かない。
public enum PaidFeature: String, Codable, CaseIterable, Sendable, Equatable, Hashable {
    case builtinGNSS = "builtin_gnss"
    case mapPositionAccuracy = "map_position_accuracy"
    case siteCoordinateBook = "site_coordinate_book"
    case csvBackup = "csv_backup"
    case externalReceiver = "external_receiver"
    case ntripRTK = "ntrip_rtk"
    case drawingsOverlay = "drawings_overlay"
    case localization
    case cadStakeout = "cad_stakeout"
    case sima
    case server
    case commander

    public var tier: EntitlementTier {
        switch self {
        case .builtinGNSS, .mapPositionAccuracy, .siteCoordinateBook, .csvBackup:
            return .free
        case .externalReceiver, .ntripRTK, .drawingsOverlay, .localization, .cadStakeout, .sima, .server:
            return .standard
        case .commander:
            return .advance
        }
    }

    public static var freeFeatures: [PaidFeature] {
        allCases.filter { $0.tier == .free }
    }

    public static var standardFeatures: [PaidFeature] {
        allCases.filter { $0.tier == .standard }
    }

    public static var advanceFeatures: [PaidFeature] {
        allCases.filter { $0.tier == .advance }
    }
}

public enum SubscriptionCatalog {
    /// 両方の月額を入れる、ただ一つのサブスクリプショングループ。
    public static let groupID = "artsx_plans"
    public static let productIDs = ["artsx_standard", "artsx_advance"]
    public static let trialDays = 14
    /// ISO 8601。14 日は StoreKit では 2 週。
    public static let trialPeriod = "P2W"
    public static let billingPeriod = "P1M"
    /// 購入 1 件で同時に使える端末。ローバーの台数ではない。
    public static let concurrentDevicesPerPurchase = 1
    /// 端末やストアをまたぐ移し替えの上限。
    public static let transfersPerWindow = 3
    public static let transferWindowDays = 30
    /// Apple 自身のサブスクリプション管理。これ以外の支払い先へは案内しない。
    public static let appleManageSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    public static let paidPlans: [SubscriptionPlan] = [.standard, .advance]
}

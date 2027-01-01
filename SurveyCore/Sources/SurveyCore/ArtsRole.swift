import Foundation

/// RTK 画面の一番上に出す立場（サーバーの `role` だけで決める。端末側では決めない）。
/// 色・名前はサーバーの perms.py（LABEL・COLOR）と管理コンソールに合わせる。
public enum ArtsRole: String, CaseIterable, Sendable {
    case admin, staff, advance, standard, trial, free

    public var label: String {
        switch self {
        case .admin: return "管理者"
        case .staff: return "社員"
        case .advance: return "アドバンス"
        case .standard: return "スタンダード"
        case .trial: return "お試し中"
        case .free: return "席なし"
        }
    }

    /// 帯の色（perms.py の COLOR と同じ）。
    public var colorHex: UInt32 {
        switch self {
        case .admin: return 0x6B1F4F
        case .staff: return 0x14713F
        case .advance: return 0x1E2F6B
        case .standard: return 0x1F5FBF
        case .trial: return 0xBFE6F5
        case .free: return 0xD6D9DE
        }
    }

    /// 帯の文字が暗い色か（明るい帯＝お試し・席なしは黒い文字）。
    public var darkText: Bool { self == .trial || self == .free }

    /// SF Symbols の名前。
    public var symbol: String {
        switch self {
        case .admin: return "key.fill"
        case .staff: return "person.badge.shield.checkmark.fill"
        case .advance: return "star.circle.fill"
        case .standard: return "checkmark.seal.fill"
        case .trial: return "hourglass"
        case .free: return "cart"
        }
    }

    /// 帯の文字。お試しは残り日数を添える。
    public func bandText(daysLeft: Int?) -> String {
        if self == .trial, let daysLeft { return "お試し中・残り\(daysLeft)日" }
        if self == .free { return "席なし・購読すると使えます" }
        return label
    }
}

/// 「この立場でできること」の1行。
public struct ArtsAbility: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    /// 帯の下の格子に出す短い名前。
    public var short: String
    public var ok: Bool
    /// できない時に、どの立場・プランで使えるか。
    public var whereAvailable: String?
}

public enum ArtsAbilities {
    /// サーバーの perms.ACTIONS と同じ順・同じ文。
    public static let actions: [(String, String, String)] = [
        ("staff_qr", "社員登録 QR を出す", "社員登録QR"),
        ("demo_poster", "掲示用デモ QR（展示会）を出す", "掲示用デモQR"),
        ("demo_single", "デモ QR（その場で1人に7日）を出す", "デモQR（1人）"),
        ("trial_qr", "お試し QR（14日お試しへ案内）を出す", "お試しQR"),
        ("add_device", "自分の契約に2台目を足す QR を出す", "端末を足すQR"),
        ("transfer", "機種変更の QR・購入の復元で移す", "機種変更"),
    ]

    static func whereAction(_ action: String) -> String {
        switch action {
        case "staff_qr", "demo_poster", "trial_qr": return "管理者だけ"
        case "demo_single": return "社員・管理者"
        case "add_device": return "お試し・スタンダード・アドバンス"
        default: return "どの立場でも"
        }
    }

    /// 有料機能の行（段はサーバーの tier。開けているかは利用券）。
    public static let features: [(String, String, String, SubscriptionPlan)] = [
        ("rtk", "RTK（ネットワーク型の補正で cm 級）", "RTK", .standard),
        ("receiver", "外付け受信機（ViDoc 等）", "外付け受信機", .standard),
        ("cad", "図面の重ね合わせ・CAD 測設", "図面・CAD測設", .standard),
        ("sima", "SIMA の書き出し", "SIMA", .standard),
        ("server", "サーバーの現場（参加・共有）", "サーバーの現場", .standard),
        ("commander", "iPad 司令塔（班の割り振り）", "iPad司令塔", .advance),
    ]

    /// 一覧。有料機能は利用券の段、QR の行はサーバーの `can`。
    public static func list(ticket: ArtsTicket?, now: Date = Date()) -> [ArtsAbility] {
        let plan = ticket?.plan(at: now)
        var rows: [ArtsAbility] = features.map { id, label, short, need in
            let ok = (plan?.rank ?? 0) >= need.rank
            return ArtsAbility(id: id, label: label, short: short, ok: ok,
                               whereAvailable: ok ? nil : (need == .advance ? "アドバンスで使えます" : "スタンダード以上で使えます"))
        }
        let can = Set(ticket?.can ?? [])
        rows += actions.map { action, label, short in
            let ok = can.contains(action)
            return ArtsAbility(id: action, label: label, short: short, ok: ok, whereAvailable: ok ? nil : whereAction(action))
        }
        return rows
    }
}

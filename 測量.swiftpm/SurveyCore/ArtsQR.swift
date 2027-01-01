import Foundation

/// アーツX の QR の振り分け（「データ」画面の「QRを読む」1つで全部を読む。2026-12-20 captain）。
/// Android（core/ArtsQR.kt）と同じ規則・同じ試験の表（`ArtsQRVectors`）で動く。どちらかを変えたら両方を変える。
///
/// QR の役目は「つなぐ」だけ。有料機能を開ける QR は無い（Apple 3.1.1）。
///  - login    : PC の画面のログインをこの端末で承認する          `login:v1:<32桁>:<札>` ／ `/l/<32桁>#<札>`
///  - enroll   : 「端末を足す」QR・社員登録 QR                     `enroll:v1:<32桁>:<札>`
///  - recover  : なくした端末の代わりの復旧 QR                      `recover:v1:<32桁>:<札>`
///  - transfer : 機種変更。古い端末の引き継ぎ QR                     `transfer:v1:<32桁>:<札>`
///  - join     : 現場への参加（司令塔の iPad が出す）                `artsx-join:v1:<6桁>:<札>`
///  - storeLink: お試し・デモ QR（本番の自社 URL `/t/<ref>`）。アプリでは中身を扱わず、ストアへの案内を開くだけ
/// 前後の空白・改行だけは落とす。中の形は厳しく見る（正規表現の `$` は末尾の改行の前でも合うので使わない）。
public enum ArtsQR: Equatable, Sendable {
    case login(payload: String, isLink: Bool)
    case enroll(payload: String)
    case recover(payload: String)
    case transfer(payload: String)
    case join(payload: String, siteNo: String)
    case storeLink(url: URL)
    case unknown

    /// 種類の名前（Android の `kind` と同じ文字）。
    public var kind: String {
        switch self {
        case .login: return "login"
        case .enroll: return "enroll"
        case .recover: return "recover"
        case .transfer: return "transfer"
        case .join: return "join"
        case .storeLink: return "store_link"
        case .unknown: return "unknown"
        }
    }

    /// サーバーへそのまま送る文字。
    public var payload: String {
        switch self {
        case .login(let p, _), .enroll(let p), .recover(let p), .transfer(let p), .join(let p, _): return p
        case .storeLink(let url): return url.absoluteString
        case .unknown: return ""
        }
    }

    public static let maxLength = 512

    public static func classify(_ raw: String?, server: String = ArtsServer.production) -> ArtsQR {
        guard let raw, raw.utf8.count <= maxLength else { return .unknown }
        let s = trimSpaces(raw)
        guard !s.isEmpty, s.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7e }) else { return .unknown }
        if isLogin(s) { return .login(payload: s, isLink: s.hasPrefix("/l/")) }
        if matchesHexToken(s, prefix: "enroll:v1:") { return .enroll(payload: s) }
        if matchesHexToken(s, prefix: "recover:v1:") { return .recover(payload: s) }
        if matchesHexToken(s, prefix: "transfer:v1:") { return .transfer(payload: s) }
        if let site = joinSite(s) { return .join(payload: s, siteNo: site) }
        if let url = storeLink(s, server: server) { return .storeLink(url: url) }
        return .unknown
    }

    // MARK: - 形の検査

    static func trimSpaces(_ s: String) -> String {
        let spaces: Set<Character> = [" ", "\t", "\n", "\r", "\r\n"]
        var sub = Substring(s)
        while let f = sub.first, spaces.contains(f) { sub = sub.dropFirst() }
        while let l = sub.last, spaces.contains(l) { sub = sub.dropLast() }
        return String(sub)
    }

    static func isHex32(_ s: Substring) -> Bool {
        s.utf8.count == 32 && s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    static func isToken(_ s: Substring, _ range: ClosedRange<Int>) -> Bool {
        range.contains(s.utf8.count) && s.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x2d || $0 == 0x5f
        }
    }

    /// `<prefix><32桁>:<札 20〜40>`。
    static func matchesHexToken(_ s: String, prefix: String, separator: Character = ":") -> Bool {
        guard s.hasPrefix(prefix) else { return false }
        let rest = s.dropFirst(prefix.count)
        let parts = rest.split(separator: separator, maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return isHex32(parts[0]) && isToken(parts[1], 20...40)
    }

    public static func isLogin(_ s: String) -> Bool {
        matchesHexToken(s, prefix: "login:v1:") || matchesHexToken(s, prefix: "/l/", separator: "#")
    }

    /// 参加 QR。札は業務口（adv.py）と同じ 20〜64 字。
    static func joinSite(_ s: String) -> String? {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "artsx-join", parts[1] == "v1",
              parts[2].utf8.count == 6, parts[2].utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
              isToken(parts[3], 20...64) else { return nil }
        return String(parts[2])
    }

    /// お試し・デモの自社 URL（本番の宛先の `/t/<ref>` だけ）。他所の URL は開かない。
    static func storeLink(_ s: String, server: String) -> URL? {
        let base = server.hasSuffix("/") ? String(server.dropLast()) : server
        guard s.hasPrefix(base + "/t/") else { return nil }
        let ref = s.dropFirst(base.count + 3)
        guard isToken(ref, 8...32) else { return nil }
        return URL(string: s)
    }
}

/// Kotlin と Swift で同じ答えになることを確かめる表（Android core/ArtsQR.kt の ArtsQRVectors と同じ）。
public enum ArtsQRVectors {
    static let h = "0123456789abcdef0123456789abcdef"
    static let t = "AbCdEfGhIjKlMnOpQrSt_-12"
    public static let table: [(String, String)] = [
        ("login:v1:\(h):\(t)", "login"),
        ("/l/\(h)#\(t)", "login"),
        ("  login:v1:\(h):\(t)\n", "login"),
        ("enroll:v1:\(h):\(t)", "enroll"),
        ("recover:v1:\(h):\(t)", "recover"),
        ("transfer:v1:\(h):\(t)", "transfer"),
        ("artsx-join:v1:123456:\(t)", "join"),
        ("artsx-join:v1:12345:\(t)", "unknown"),
        ("login:v1:\(h.uppercased()):\(t)", "unknown"),
        ("login:v1:\(h):short", "unknown"),
        ("login:v2:\(h):\(t)", "unknown"),
        ("enroll:v1:\(h):\(t):extra", "unknown"),
        ("transfer:v1:\(h):\(t)あ", "unknown"),
        ("https://example.com/l/\(h)#\(t)", "unknown"),
        ("ARTSX-abcdef-ghijkl-mnopqr", "unknown"),
        ("", "unknown"),
        ("login:v1:\(h):\(t)\u{0000}", "unknown"),
    ]
}

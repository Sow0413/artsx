import Foundation

/// `/v1/me` の、司令塔が現場を開くのに使う欄だけ。
public struct CommandTowerMe: Equatable, Sendable {
    public var mode: String?
    public var siteID: String?
    public var siteNo: String?

    public init(mode: String? = nil, siteID: String? = nil, siteNo: String? = nil) {
        self.mode = mode
        self.siteID = siteID
        self.siteNo = siteNo
    }

    public var isCommander: Bool { mode == "commander" }

    public static func parse(_ json: [String: Any]) -> CommandTowerMe {
        CommandTowerMe(
            mode: json["mode"] as? String,
            siteID: nonempty(json["site_id"]),
            siteNo: nonempty(json["site_no"])
        )
    }

    private static func nonempty(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// 司令塔の接続先。業務口はサーバー URL の後ろに `/field` を付ける。
public enum CommandTowerConnect {
    public static func fieldBaseURL(_ server: String) -> URL? {
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base), url.scheme?.hasPrefix("http") == true else { return nil }
        if base.hasSuffix("/field") { return url }
        return URL(string: base + "/field")
    }

    public static func config(baseURL: URL, deviceID: String, token: @escaping @Sendable () -> String) -> GatewayConfig {
        GatewayConfig(baseURL: baseURL, deviceID: deviceID, token: token)
    }

    /// 通信の失敗では測量士の印を残す。鍵やセッションが無効と分かったときだけ消す。
    public static func isAuthInvalid(_ error: Error) -> Bool {
        guard let gateway = error as? GatewayError else { return false }
        switch gateway {
        case .unauthorized:
            return true
        case .forbidden(let why):
            return why == "commander_only" || why == "not_surveyor" || why == "session_expired" || why == "surveyor_required"
        default:
            return false
        }
    }

    public static func isTransport(_ error: Error) -> Bool {
        guard let gateway = error as? GatewayError else { return true }
        switch gateway {
        case .transport, .upstreamDown, .rateLimited:
            return true
        default:
            return false
        }
    }
}

public enum CommandTowerResume: Equatable, Sendable {
    /// 測量士ログインの QR を出す。
    case needLogin
    /// この iPad がリーダーの開いている現場が無い。
    case noSite
    /// この現場を開く。
    case open(siteID: String)
    /// 通信できなかった。測量士の印は残す。
    case retry(String)
}

/// ログインのあと、または Keychain に残った測量士の印で、現場を探す。
public enum CommandTowerResumeCheck {
    public static func decide(hadToken: Bool, me: CommandTowerMe) -> CommandTowerResume {
        if me.isCommander {
            if let site = me.siteID { return .open(siteID: site) }
            return .noSite
        }
        if hadToken { return .needLogin }
        return .needLogin
    }

    public static func decide(hadToken: Bool, error: Error) -> CommandTowerResume {
        if CommandTowerConnect.isAuthInvalid(error) { return .needLogin }
        return .retry(advanceMessage(error))
    }
}

extension Commander {
    /// 端末の鍵だけで呼べる。測量士セッションが付いていれば mode は commander。
    public func me() async throws -> [String: Any] {
        try await client.call("GET", "/v1/me")
    }
}

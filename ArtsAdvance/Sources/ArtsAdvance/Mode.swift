import Foundation

/// 端末の形。司令塔の画面は iPad だけ。
public enum DeviceIdiom: String, Sendable { case pad, phone }

/// 画面のモード。決めるのはサーバの `/v1/me`（端末の自己申告では開かない）。
public enum AppMode: Equatable, Sendable {
    case standalone
    case commander(siteID: String?, siteNo: String?, surveyor: String)
    case child(siteID: String, siteNo: String, roverNo: String)
    /// 鍵が止められた・席が無い。単独の画面も業務口は使えない（ローカルの観測だけ）
    case locked(String)
}

/// 子機の画面は3つだけ（点へ行く／観測／確定）。司令塔は8つ。単独は今の artsx 全部。
public enum Screen: String, CaseIterable, Sendable {
    case goToPoint, observe, confirm                 // 子機
    case surveyorLogin, createSite, joinQR, requests, assign, board, review, closeSite   // 司令塔
    case settings, export, otherSites               // 単独の残り（子機中は出さない）
}

public enum ModePolicy {
    /// サーバの返事と端末の形から、出すモードを決める。iPhone は司令塔と言われても司令塔にしない。
    public static func decide(me: [String: Any]?, error: GatewayError?, idiom: DeviceIdiom) -> AppMode {
        if let error {
            switch error {
            case .unauthorized: return .locked("鍵が無いか止められている")
            case .forbidden(let why): return .locked(why == "no_seat" ? "端末の契約（スタンダード）が無い" : "使えない")
            default: return .standalone             // 圏外・艦につながらない → 単独で測り続ける
            }
        }
        guard let me else { return .standalone }
        switch me["mode"] as? String {
        case "child":
            if let s = me["site_id"] as? String, let n = me["site_no"] as? String, let r = me["rover_no"] as? String { return .child(siteID: s, siteNo: n, roverNo: r) }
            return .standalone
        case "commander":
            guard idiom == .pad, let sv = me["surveyor"] as? String else { return .standalone }
            return .commander(siteID: me["site_id"] as? String, siteNo: me["site_no"] as? String, surveyor: sv)
        default: return .standalone
        }
    }
    public static func screens(for mode: AppMode) -> [Screen] {
        switch mode {
        case .child: return [.goToPoint, .observe, .confirm]
        case .commander: return [.surveyorLogin, .createSite, .joinQR, .requests, .assign, .board, .review, .closeSite, .goToPoint, .observe, .confirm, .settings, .export]
        case .standalone: return [.surveyorLogin, .goToPoint, .observe, .confirm, .settings, .export, .otherSites]
        case .locked: return [.observe]
        }
    }
}

/// 参加 QR。中身は「artsx-join:v1:<6桁の現場番号>:<札>」だけ。他の欄があれば読まない。
public struct JoinQR: Equatable, Sendable {
    public let siteNo: String, ticket: String
    public static func parse(_ s: String) -> JoinQR? {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "artsx-join", parts[1] == "v1",
              parts[2].count == 6, parts[2].allSatisfy({ $0.isASCII && $0.isNumber }),
              (20...64).contains(parts[3].count),
              parts[3].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return JoinQR(siteNo: parts[2], ticket: parts[3])
    }
    public var payload: String { "artsx-join:v1:\(siteNo):\(ticket)" }
}

/// ログインの QR（login:v1:<id>:<札>）とリンク（/l/<id>#<札>）。本人端末のアプリが読む。
public enum LoginPayload {
    public static func isValid(_ s: String) -> Bool {
        let hex = "[0-9a-f]{32}", tok = "[A-Za-z0-9_-]{20,40}"
        return s.range(of: "^login:v1:\(hex):\(tok)$", options: .regularExpression) != nil
            || s.range(of: "^/l/\(hex)#\(tok)$", options: .regularExpression) != nil
    }
}

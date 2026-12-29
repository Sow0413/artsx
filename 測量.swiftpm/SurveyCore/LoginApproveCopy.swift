import Foundation

/// iPhone のログイン QR 承認画面の文言。測量士ログインのときだけ iPad 司令塔向けにし、PC ログインは従来のまま。
public enum LoginApproveCopy {
    public static func isSurveyor(mode: String?, target: String?) -> Bool {
        if mode == "surveyor" { return true }
        if let target, target.hasPrefix("ipad:") { return true }
        return false
    }

    public static func title(surveyor: Bool) -> String {
        surveyor ? "iPad 司令塔のログインの承認" : "PC のログインの承認"
    }

    public static func explain(surveyor: Bool) -> String {
        surveyor
            ? "iPad の画面に出た QR です。自分が今その iPad の司令塔に入ろうとしている時だけ承認してください。"
            : "PC の画面に出た QR です。自分が今ログインしようとしている時だけ承認してください。"
    }

    public static func approved(surveyor: Bool) -> String {
        surveyor ? "承認しました。iPad の画面が進みます。" : "承認しました。PC の画面が進みます。"
    }

    public static func denied() -> String { "断りました。" }

    public static func locationMismatch(surveyor: Bool) -> String {
        surveyor
            ? "この iPad とこの端末の場所が違います。同じ場所で出した QR だけ承認できます。"
            : "PC とこの端末の場所が違います。同じ端末で開いたリンクだけ承認できます。"
    }

    public static func targetLine(_ target: String) -> String {
        if target == "admin" { return "入る先: 管理コンソール" }
        if target == "portal" { return "入る先: 会員ポータル" }
        if target.hasPrefix("ipad:") { return "入る先: iPad 司令塔" }
        return "入る先: \(target)"
    }

    public static func deviceLine(surveyor: Bool, ua: String) -> String {
        let clipped = String(ua.prefix(80))
        return surveyor ? "端末: \(clipped)" : "ブラウザ: \(clipped)"
    }
}

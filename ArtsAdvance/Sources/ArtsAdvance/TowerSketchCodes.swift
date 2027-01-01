import Foundation

/// 司令塔の作図で使う固定コード。画面の記号名や SF Symbols 名は保存しない。
/// 知らないコードは標準の見た目にし、保存した値は消さない。
public enum TowerSketchCodes {
    /// 点の記号。対応表はここだけ。
    public static let symbolCodes = [
        "circle", "triangle", "square", "square_x", "double_circle", "diamond", "cross", "plus",
    ]

    public static let symbolLabels: [String: String] = [
        "circle": "丸",
        "triangle": "三角",
        "square": "四角",
        "square_x": "四角に×",
        "double_circle": "二重丸",
        "diamond": "ひし形",
        "cross": "×",
        "plus": "十字",
    ]

    /// 線と囲みの色。
    public static let colorCodes = ["red", "blue", "green", "orange", "purple", "black"]

    public static let colorLabels: [String: String] = [
        "red": "赤",
        "blue": "青",
        "green": "緑",
        "orange": "橙",
        "purple": "紫",
        "black": "黒",
    ]

    /// 線種。
    public static let lineStyleCodes = ["solid", "dashed", "dotted", "dash_dot", "dash_dot_dot"]

    public static let lineStyleLabels: [String: String] = [
        "solid": "実線",
        "dashed": "破線",
        "dotted": "点線",
        "dash_dot": "一点鎖線",
        "dash_dot_dot": "二点鎖線",
    ]

    public static let defaultColor = "orange"
    public static let defaultLineStyle = "solid"

    /// 画面に出す記号。知らないコードと空は標準（nil）。
    public static func displaySymbol(_ code: String?) -> String? {
        guard let code, symbolCodes.contains(code) else { return nil }
        return code
    }

    public static func displayColor(_ code: String?) -> String {
        guard let code, colorCodes.contains(code) else { return defaultColor }
        return code
    }

    public static func displayLineStyle(_ code: String?) -> String {
        guard let code, lineStyleCodes.contains(code) else { return defaultLineStyle }
        return code
    }

    public static func symbolLabel(_ code: String) -> String {
        symbolLabels[code] ?? "標準"
    }

    public static func colorLabel(_ code: String) -> String {
        colorLabels[displayColor(code)] ?? colorLabels[defaultColor]!
    }

    public static func lineStyleLabel(_ code: String) -> String {
        lineStyleLabels[displayLineStyle(code)] ?? lineStyleLabels[defaultLineStyle]!
    }
}

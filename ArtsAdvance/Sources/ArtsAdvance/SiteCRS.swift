import Foundation
import SurveyCore

/// 現場の `crs` 文字から、平面直角座標系の系を決める。
/// 決められないときは nil（変換しない）。合成の `LOCAL-GRID` も決められない側。
public enum SiteCRS {
    /// 例: `JGD2011/6`、`EPSG:6674`、`6系`、`第VI系`。
    public static func planeZone(_ crs: String?) -> Int? {
        guard let raw = crs?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if WorldSiteCRS.isWorld(raw) { return WorldSiteCRS.zone(raw) }
        let compact = raw
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .uppercased()

        if let zone = zoneFromEPSG(compact) { return zone }
        if let zone = zoneFromSlash(compact) { return zone }
        if let zone = zoneFromJapanese(raw) { return zone }
        if let zone = Int(compact), PlaneRectangular.zone(zone) != nil { return zone }
        return nil
    }

    /// 画面用。例「6系」。決められなければ元の文字、それも無ければ nil。
    public static func zoneLabel(_ crs: String?) -> String? {
        if let name = WorldSiteCRS.name(crs) { return name }
        if let zone = planeZone(crs), let info = PlaneRectangular.zone(zone) {
            return info.label
        }
        let trimmed = crs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// JGD2011 平面直角の EPSG。6669 が 1 系、6687 が 19 系（`SiteDXF.zone(forEPSG:)` と同じ）。
    public static func epsg(forZone zone: Int) -> Int? {
        guard PlaneRectangular.zone(zone) != nil else { return nil }
        return 6668 + zone
    }

    private static func zoneFromEPSG(_ compact: String) -> Int? {
        var digits = compact
        if digits.hasPrefix("EPSG:") { digits = String(digits.dropFirst(5)) }
        else if digits.hasPrefix("EPSG") { digits = String(digits.dropFirst(4)) }
        guard let code = Int(digits), digits.count >= 4 else { return nil }
        return SiteDXF.zone(forEPSG: code)
    }

    /// `JGD2011/6`・`JGD2011/VI`・`CRS/9`。
    private static func zoneFromSlash(_ compact: String) -> Int? {
        guard let slash = compact.lastIndex(of: "/") else { return nil }
        let tail = String(compact[compact.index(after: slash)...])
        if let zone = Int(tail), PlaneRectangular.zone(zone) != nil { return zone }
        return romanZone(tail)
    }

    private static func zoneFromJapanese(_ raw: String) -> Int? {
        let text = raw.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "　", with: "")
        // 「第6系」「6系」「第VI系」「VI系」
        let patterns = [
            #"第?\s*([0-9]{1,2})\s*系"#,
            #"第?\s*([IVXivx]{1,4})\s*系"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges >= 2,
                  let tokenRange = Range(match.range(at: 1), in: text) else { continue }
            let token = String(text[tokenRange])
            if let zone = Int(token), PlaneRectangular.zone(zone) != nil { return zone }
            if let zone = romanZone(token.uppercased()) { return zone }
        }
        return nil
    }

    private static func romanZone(_ token: String) -> Int? {
        let roman = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X",
                     "XI", "XII", "XIII", "XIV", "XV", "XVI", "XVII", "XVIII", "XIX"]
        guard let index = roman.firstIndex(of: token.uppercased()) else { return nil }
        return index + 1
    }
}

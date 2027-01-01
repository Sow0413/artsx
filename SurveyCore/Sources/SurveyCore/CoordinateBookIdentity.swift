import Foundation

/// 座標簿の1行を、点名ではなく記録として扱う。同じ名前でも日時が違えば別の行。
public enum CoordinateBookIdentity {
    /// 緯度経度の同一判定。平面直角との往復でも同じ点とみなす幅。
    public static let coordinateToleranceDegrees = 1e-7
    /// 高さの同一判定。書き出しのミリメートル丸めを吸収する。
    public static let heightToleranceMeters = 0.0015

    public static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    public static func newRecordID() -> String {
        UUID().uuidString
    }

    /// 古い JSON に識別子が無いとき、同じ行を何度読んでも同じ値になる。
    public static func legacyRecordID(
        name: String,
        recordedAt: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> String {
        let stamp = String(format: "%.3f", recordedAt.timeIntervalSince1970)
        let latitude = String(format: "%.8f", latitudeDegrees)
        let longitude = String(format: "%.8f", longitudeDegrees)
        return "legacy:\(nameKey(name)):\(stamp):\(latitude):\(longitude)"
    }

    public static func resolvedRecordID(_ entry: CoordinateBookEntry) -> String {
        let trimmed = entry.recordID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return legacyRecordID(
            name: entry.name,
            recordedAt: entry.recordedAt,
            latitudeDegrees: entry.latitudeDegrees,
            longitudeDegrees: entry.longitudeDegrees
        )
    }

    public static func ensuringRecordID(_ entry: CoordinateBookEntry) -> CoordinateBookEntry {
        var copy = entry
        copy.recordID = resolvedRecordID(entry)
        return copy
    }

    /// 同じ名前で、緯度経度と持っている高さが同じなら同一の点。
    public static func isIdentical(_ left: CoordinateBookEntry, _ right: CoordinateBookEntry) -> Bool {
        guard nameKey(left.name) == nameKey(right.name) else { return false }
        guard abs(left.latitudeDegrees - right.latitudeDegrees) <= coordinateToleranceDegrees else { return false }
        guard abs(left.longitudeDegrees - right.longitudeDegrees) <= coordinateToleranceDegrees else { return false }
        guard heightsMatch(left.ellipsoidalHeightMeters, right.ellipsoidalHeightMeters) else { return false }
        guard heightsMatch(left.orthometricHeightMeters, right.orthometricHeightMeters) else { return false }
        return true
    }

    public static func containsIdentical(_ entry: CoordinateBookEntry, in existing: [CoordinateBookEntry]) -> Bool {
        existing.contains { isIdentical($0, entry) }
    }

    public static func ordered(_ entries: [CoordinateBookEntry]) -> [CoordinateBookEntry] {
        entries.sorted { left, right in
            if left.name != right.name { return left.name < right.name }
            if left.recordedAt != right.recordedAt { return left.recordedAt < right.recordedAt }
            return resolvedRecordID(left) < resolvedRecordID(right)
        }
    }

    public static func sharesName(_ entry: CoordinateBookEntry, among entries: [CoordinateBookEntry]) -> Bool {
        let key = nameKey(entry.name)
        return entries.filter { nameKey($0.name) == key }.count > 1
    }

    /// 同じ名前が複数あるときだけ、日時と名前2を足して見分ける。
    public static func displayLabel(_ entry: CoordinateBookEntry, among entries: [CoordinateBookEntry]) -> String {
        guard sharesName(entry, among: entries) else { return entry.name }
        var parts = [entry.name, ObservationCondition.stamp.string(from: entry.recordedAt)]
        if let name2 = entry.name2?.trimmingCharacters(in: .whitespacesAndNewlines), !name2.isEmpty {
            parts.append(name2)
        }
        return parts.joined(separator: "  ")
    }

    /// 画面に出す出典。内部の符丁はそのまま出さない。
    public static func visibleSource(_ source: String?) -> String {
        let trimmed = source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed == "zumen" { return "図面" }
        return trimmed
    }

    private static func heightsMatch(_ left: Double?, _ right: Double?) -> Bool {
        switch (left, right) {
        case (nil, nil):
            return true
        case let (left?, right?) where left.isFinite && right.isFinite:
            return abs(left - right) <= heightToleranceMeters
        default:
            return false
        }
    }
}

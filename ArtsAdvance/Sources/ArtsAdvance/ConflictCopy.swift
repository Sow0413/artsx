import Foundation

/// 差異の画面に出す言葉。種類・時刻・端末を、現場で読める形にする。
public enum ConflictCopy {
    public static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "adopt", "adopt_vs_adopt": return "採用の食い違い"
        case "tombstone", "tombstone_vs_adopt": return "取り消しの食い違い"
        case "restore": return "復元の食い違い"
        case "manual": return "手入力の食い違い"
        case "measure", "observation": return "観測の食い違い"
        default:
            if kind.isEmpty { return "差異" }
            if kind.contains("adopt") { return "採用の食い違い" }
            if kind.contains("tombstone") { return "取り消しの食い違い" }
            return "差異"
        }
    }

    /// 例「12/29 10:00」。読めない文字はそのまま返す。
    public static func timeLabel(_ raw: String, timeZone: TimeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current) -> String {
        guard let date = parse(raw) else { return raw }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.timeZone = timeZone
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: date)
    }

    public static func deviceLabel(_ raw: String, rovers: [(roverNo: String, deviceID: String?)]) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "—" { return "—" }
        if let hit = rovers.first(where: { $0.deviceID == trimmed || $0.roverNo == trimmed }) {
            return hit.roverNo
        }
        if trimmed.hasPrefix("dev-") {
            let tail = String(trimmed.dropFirst(4)).uppercased()
            if tail.hasPrefix("R") { return tail }
        }
        return trimmed
    }

    private static func parse(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }
}

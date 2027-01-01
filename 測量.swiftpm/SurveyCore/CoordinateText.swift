import Foundation

public enum CoordinateText {
    /// モックと同じ注記。表示は下見であり、保存した JGD2024 の成果ではない。
    public static let previewNote = "JGD2024・下見／概略用"

    /// 世界の座標系で決めた現場では、その座標系の名前を出す。
    public static func previewNote(zone: Int) -> String {
        zone < SiteCrsDefinition.firstID ? previewNote : "\(WorldCrsRegistry.label(zone))・下見／概略用"
    }

    /// 海外で座標系がまだ決まっていないときは、日本の JGD2024 とは出さない。
    public static func previewNote(zone: Int, coordinateSystemDecided: Bool, overseas: Bool) -> String {
        if zone >= SiteCrsDefinition.firstID { return previewNote(zone: zone) }
        if overseas && !coordinateSystemDecided { return "座標系はまだ決まっていません・下見／概略用" }
        return previewNote(zone: zone)
    }
    public static let storageNote = "保持は WGS84/ITRF。変換は出口で一回"

    public static func latitude(_ degrees: Double) -> String {
        FixedNumber.string(degrees, fractionDigits: 5)
    }

    public static func longitude(_ degrees: Double) -> String {
        FixedNumber.string(degrees, fractionDigits: 5)
    }

    public static func ellipsoidalHeight(_ meters: Double?) -> String {
        guard let meters, meters.isFinite else { return "楕円体高 —" }
        return "楕円体高 \(FixedNumber.string(meters, fractionDigits: 1))m"
    }

    /// ジオイド格子が無いときは標高を未計算のままにする。数値は作らない。
    public static func orthometricHeight(_ meters: Double?) -> String {
        guard let meters, meters.isFinite else { return "標高 未計算" }
        return "標高 \(FixedNumber.string(meters, fractionDigits: 3)) m"
    }

    /// いま測っている位置の標高。現場でジオイドか現場合わせを決めてあれば、その高さ。無ければ未計算。
    public static func siteHeight(_ position: GeodeticPosition, zone: Int?) -> String {
        guard let zone, let height = WorldCrsRegistry.siteHeight(
            zone: zone, latitude: position.latitudeDegrees, longitude: position.longitudeDegrees, ellipsoidal: position.ellipsoidalHeightMeters
        ) else { return orthometricHeight(nil) }
        if height.kind == .site { return "現場の高さ \(FixedNumber.string(height.meters, fractionDigits: 3)) m" }
        return orthometricHeight(height.meters)
    }

    /// 切り盛りは、地上高がそろったときだけ。両方に楕円体高があれば楕円体高どうし。
    /// 標高どうしは、算出元が同じときだけ。KBM とジオイドは混ぜない。
    public static func stakeoutDifference(
        currentEllipsoidal: Double?,
        currentOrthometric: Double?,
        designEllipsoidal: Double?,
        designOrthometric: Double?,
        currentOrthometricSource: String? = nil,
        designOrthometricSource: String? = nil,
        currentGroundReady: Bool = false,
        designGroundApplied: Bool? = nil
    ) -> Double? {
        guard currentGroundReady, designGroundApplied == true else { return nil }
        if let currentEllipsoidal, let designEllipsoidal,
           currentEllipsoidal.isFinite, designEllipsoidal.isFinite {
            return currentEllipsoidal - designEllipsoidal
        }
        guard let currentOrthometric, let designOrthometric,
              currentOrthometric.isFinite, designOrthometric.isFinite,
              let currentOrthometricSource, let designOrthometricSource,
              currentOrthometricSource == designOrthometricSource else { return nil }
        return currentOrthometric - designOrthometric
    }

    /// 差は設計高から今の地面を引く。＋は上げる、−は下げる。同じ高さの種類どうしだけ。
    public static func cutFill(current: Double?, design: Double?) -> String? {
        guard let current, let design, current.isFinite, design.isFinite else { return nil }
        let difference = design - current
        if abs(difference) < 0.005 { return "±0.00 m" }
        let sign = difference > 0 ? "＋" : "−"
        return String(format: "%@%.2f m", locale: Locale(identifier: "en_US_POSIX"), sign, abs(difference))
    }

    /// 読み上げ。画面の符号と同じ向きで、プラスとマイナスを言葉にする。
    public static func cutFillSpeech(current: Double?, design: Double?) -> String? {
        guard let shown = cutFill(current: current, design: design) else { return nil }
        if shown.hasPrefix("±") { return "プラスマイナス0.00 m" }
        if shown.hasPrefix("＋") { return "プラス" + shown.dropFirst() }
        if shown.hasPrefix("−") { return "マイナス" + shown.dropFirst() }
        return shown
    }

    public static func currentLocationLine(_ position: GeodeticPosition) -> String {
        "\(latitude(position.latitudeDegrees)), \(longitude(position.longitudeDegrees))　\(ellipsoidalHeight(position.ellipsoidalHeightMeters))"
    }

    /// 現在地の大きな数字の横に出す精度。1m 以上は小数1桁。
    public static func accuracyMeters(_ meters: Double) -> String {
        guard meters.isFinite, meters >= 0 else { return "精度不明" }
        if meters >= 1 {
            return "±\(FixedNumber.string(meters, fractionDigits: 1))m"
        }
        var centimeters = Int((meters * 100).rounded(.toNearestOrAwayFromZero))
        if centimeters == 0, meters > 0 {
            centimeters = 1
        }
        return "±\(centimeters)cm"
    }
}

public enum FixedNumber {
    public static func string(_ value: Double, fractionDigits: Int) -> String {
        let digits = max(fractionDigits, 0)
        return String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

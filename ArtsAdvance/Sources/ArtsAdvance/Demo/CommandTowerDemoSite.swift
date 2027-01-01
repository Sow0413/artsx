import Foundation
import SurveyCore

/// 架空のデモ現場。場所は公開の公園の芝生で、名前と点は架空。実在の工事現場ではない。
public enum CommandTowerDemoSite {
    public static let host = "demo.invalid"
    public static let siteID = "DEMO"
    /// 参加 QR 用の6桁。画面の見出しには使わない。
    public static let siteNo = "100001"
    public static let siteName = "みどり野公園"
    public static let crs = "JGD2011/9"
    public static let zone = 9
    /// 都立大島小松川公園の大きな芝生。航空写真でも標準地図でも、点が道や建物に乗らない。
    public static let originLatitude = 35.6930382
    public static let originLongitude = 139.8511734
    /// 元の配置のままでは芝生からはみ出すので、同じ形のまま縮める。
    public static let layoutScale = 0.48

    public struct Spot: Equatable, Sendable {
        public var name: String
        public var northing: Double
        public var easting: Double
        public var latitude: Double
        public var longitude: Double
    }

    /// 芝生の上の計画点。建物や池をまたがない範囲。
    public static let plan: [PlannedPoint] = spots.map {
        PlannedPoint(name: $0.name, northing: $0.northing, easting: $0.easting)
    }

    public static let spots: [Spot] = offsets.map { item in
        let plane = plane(north: item.n * layoutScale, east: item.e * layoutScale)
        return Spot(name: item.name, northing: plane.northing, easting: plane.easting, latitude: plane.latitude, longitude: plane.longitude)
    }

    public static let controlPoints: [ControlPoint] = [
        control("CP1", name: "基準点A", kind: "三角点", grade: "四等", north: -150 * layoutScale, east: -40 * layoutScale),
        control("CP2", name: "基準点B", kind: "水準点", grade: "二等", north: 145 * layoutScale, east: 55 * layoutScale),
    ]

    public static func spot(named name: String) -> Spot? {
        spots.first { PointName.key($0.name) == PointName.key(name) }
    }

    public static func geo(northing: Double, easting: Double) -> (latitude: Double, longitude: Double) {
        if let geo = SitePlane.inverse(northing: northing, easting: easting, crs: crs) {
            return geo
        }
        return (originLatitude, originLongitude)
    }

    private static let offsets: [(name: String, n: Double, e: Double)] = [
        ("P1", -110, -70), ("P2", -110, 0), ("P3", -110, 70),
        ("P4", -35, -85), ("P5", -35, 0), ("P6", -35, 85),
        ("P7", 40, -75), ("P8", 40, 5), ("P9", 40, 80),
        ("P10", 115, -65), ("P11", 115, 15), ("P12", 115, 85),
    ]

    private static func plane(north: Double, east: Double) -> (northing: Double, easting: Double, latitude: Double, longitude: Double) {
        let origin = SitePlane.project(latitude: originLatitude, longitude: originLongitude, zone: zone)
        let northing = (origin?.northing ?? 0) + north
        let easting = (origin?.easting ?? 0) + east
        let geo = geo(northing: northing, easting: easting)
        return (northing, easting, geo.latitude, geo.longitude)
    }

    private static func control(_ id: String, name: String, kind: String, grade: String, north: Double, east: Double) -> ControlPoint {
        let plane = plane(north: north, east: east)
        return ControlPoint(
            id: id, name: name, kind: kind, grade: grade,
            latitudeDegrees: plane.latitude, longitudeDegrees: plane.longitude,
            heightMeters: 90, ellipsoidalHeightMeters: 126.4, heightKind: .ellipsoidal,
            sourceNote: "デモ用の架空の基準点。実在の基準点ではない。"
        )
    }
}

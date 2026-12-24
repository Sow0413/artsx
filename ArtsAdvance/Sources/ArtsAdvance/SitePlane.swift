import Foundation
import SurveyCore

/// 現場の平面直角座標（北が X、東が Y。偽東距は足さない）。
public struct SitePlanePoint: Equatable, Sendable {
    public var northing: Double
    public var easting: Double
    public init(northing: Double, easting: Double) {
        self.northing = northing
        self.easting = easting
    }
}

/// 緯度経度を現場の平面に直す。中で `PlaneRectangular.forward` を使う。
public enum SitePlane {
    /// `crs` から系が決まらない、または投影できないときは nil。
    public static func project(latitude: Double, longitude: Double, crs: String?) -> SitePlanePoint? {
        guard let zone = SiteCRS.planeZone(crs) else { return nil }
        return project(latitude: latitude, longitude: longitude, zone: zone)
    }

    public static func project(latitude: Double, longitude: Double, zone: Int) -> SitePlanePoint? {
        guard let plane = PlaneRectangular.forward(
            latitudeDegrees: latitude, longitudeDegrees: longitude, zone: zone
        ) else { return nil }
        return SitePlanePoint(northing: plane.northingMeters, easting: plane.eastingMeters)
    }

    public static func inverse(northing: Double, easting: Double, crs: String?) -> (latitude: Double, longitude: Double)? {
        guard let zone = SiteCRS.planeZone(crs) else { return nil }
        guard let geo = PlaneRectangular.inverse(northingMeters: northing, eastingMeters: easting, zone: zone) else { return nil }
        return (geo.latitudeDegrees, geo.longitudeDegrees)
    }
}

import Foundation

/// 観測点の表示だけを、選んだ系の平面直角座標にする。保存している緯度経度は変えない。
public enum SitePlaneText {
    public static func line(latitudeDegrees: Double, longitudeDegrees: Double, zone: Int) -> String {
        guard let plane = PlaneRectangular.forward(
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            zone: zone
        ) else {
            return "\(zone)系"
        }
        return String(format: "%d系　北 %.3f　東 %.3f", zone, plane.northingMeters, plane.eastingMeters)
    }
}

import Foundation

/// 現場の平面直角座標の1点。X は北、Y は東。単位はメートル。
public struct PlanePoint: Equatable, Sendable {
    public var northing: Double
    public var easting: Double

    public init(northing: Double, easting: Double) {
        self.northing = northing
        self.easting = easting
    }
}

/// 平面直角座標での辺長と、座標法の面積。緯度経度は使わない。
public enum PlanePolygon {
    /// 2点の水平距離（m）。座標が数値でなければ nil。
    public static func edgeLengthMeters(from: PlanePoint, to: PlanePoint) -> Double? {
        guard from.northing.isFinite, from.easting.isFinite, to.northing.isFinite, to.easting.isFinite else { return nil }
        let dn = to.northing - from.northing
        let de = to.easting - from.easting
        return (dn * dn + de * de).squareRoot()
    }

    /// 座標法（鞋帯公式）。3点未満、または面積が定まらないときは nil。戻りは平方メートルの絶対値。
    public static func areaSquareMeters(_ points: [PlanePoint]) -> Double? {
        let ring = closedRing(points)
        guard ring.count >= 4 else { return nil }
        var sum = 0.0
        for i in 0..<(ring.count - 1) {
            let a = ring[i], b = ring[i + 1]
            guard a.northing.isFinite, a.easting.isFinite, b.northing.isFinite, b.easting.isFinite else { return nil }
            sum += a.easting * b.northing - b.easting * a.northing
        }
        let area = abs(sum) / 2
        return area.isFinite ? area : nil
    }

    /// 閉じた囲みで、隣り合わない辺どうしが交わるか。
    public static func edgesCross(_ points: [PlanePoint]) -> Bool {
        let ring = closedRing(points)
        guard ring.count >= 4 else { return false }
        let edgeCount = ring.count - 1
        guard edgeCount >= 4 else { return false }
        for i in 0..<edgeCount {
            for j in (i + 1)..<edgeCount {
                if adjacent(i, j, edgeCount: edgeCount) { continue }
                if segmentsCross(ring[i], ring[i + 1], ring[j], ring[j + 1]) { return true }
            }
        }
        return false
    }

    private static func closedRing(_ points: [PlanePoint]) -> [PlanePoint] {
        guard let first = points.first else { return [] }
        if points.count >= 2, points.last == first { return points }
        return points + [first]
    }

    private static func adjacent(_ i: Int, _ j: Int, edgeCount: Int) -> Bool {
        if j == i + 1 { return true }
        if i == 0 && j == edgeCount - 1 { return true }
        return false
    }

    private static func segmentsCross(_ a: PlanePoint, _ b: PlanePoint, _ c: PlanePoint, _ d: PlanePoint) -> Bool {
        let o1 = orient(a, b, c)
        let o2 = orient(a, b, d)
        let o3 = orient(c, d, a)
        let o4 = orient(c, d, b)
        if o1 == 0 && onSegment(a, b, c) { return true }
        if o2 == 0 && onSegment(a, b, d) { return true }
        if o3 == 0 && onSegment(c, d, a) { return true }
        if o4 == 0 && onSegment(c, d, b) { return true }
        return (o1 > 0) != (o2 > 0) && (o3 > 0) != (o4 > 0)
    }

    private static func orient(_ a: PlanePoint, _ b: PlanePoint, _ c: PlanePoint) -> Int {
        let v = (b.easting - a.easting) * (c.northing - a.northing) - (b.northing - a.northing) * (c.easting - a.easting)
        if abs(v) < 1e-9 { return 0 }
        return v > 0 ? 1 : -1
    }

    private static func onSegment(_ a: PlanePoint, _ b: PlanePoint, _ p: PlanePoint) -> Bool {
        min(a.easting, b.easting) - 1e-9 <= p.easting && p.easting <= max(a.easting, b.easting) + 1e-9
            && min(a.northing, b.northing) - 1e-9 <= p.northing && p.northing <= max(a.northing, b.northing) + 1e-9
    }
}

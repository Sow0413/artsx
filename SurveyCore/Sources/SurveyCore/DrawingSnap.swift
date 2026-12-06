import Foundation

public enum SnapKind: String, Sendable, Equatable {
    case endpoint
    case point
    case intersection
    case center
    case onLine

    public var label: String {
        switch self {
        case .endpoint: return "端点"
        case .point: return "点"
        case .intersection: return "交点"
        case .center: return "中心"
        case .onLine: return "線上"
        }
    }
}

/// 画面 30 pt 分の地上距離。寄るほど小さくし、0.02 m よりは細かくしない。
public enum SnapTolerance {
    public static let screenPoints = 30.0
    public static let minimumGroundMeters = 0.02

    public static func groundMeters(longitudeDelta: Double, latitudeDegrees: Double, screenWidthPoints: Double) -> Double {
        let width = max(screenWidthPoints, 1)
        let metersPerPoint = longitudeDelta * 111_320 * max(0.2, abs(cos(latitudeDegrees * .pi / 180))) / width
        return max(metersPerPoint * screenPoints, minimumGroundMeters)
    }

    /// 地上メートルを図面の1単位へ。未合わせのミリ図面は 1000 倍、合わせ済みはその縮尺。
    public static func drawingUnits(groundMeters: Double, metersPerFileUnit: Double) -> Double {
        let scale = abs(metersPerFileUnit)
        guard scale > 1e-15, scale.isFinite else { return groundMeters }
        return groundMeters / scale
    }
}

public struct DrawingSnapHit: Sendable, Equatable {
    public var kind: SnapKind
    public var point: PlanarPoint
    public var distance: Double

    public init(kind: SnapKind, point: PlanarPoint, distance: Double) {
        self.kind = kind
        self.point = point
        self.distance = distance
    }
}

public enum DrawingSnap {
    /// タップ位置から、見えている図形の端点・点・交点・中心・線上。上位が半径内にあれば線上は出さない。
    public static func nearest(in document: DrawingDocument, to point: PlanarPoint, tolerance: Double) -> DrawingSnapHit? {
        guard tolerance > 0, tolerance.isFinite else { return nil }
        let visible = Set(document.layers.filter(\.isVisible).map(\.name))
        let query = DrawingBounds(minX: point.x, minY: point.y, maxX: point.x, maxY: point.y).padded(tolerance)
        let ids = document.index.entityIDs(in: query)
        var candidates: [DrawingSnapHit] = []
        var near: [(entity: Int, feature: Curve)] = []
        for id in ids {
            guard document.entities.indices.contains(id), visible.contains(document.entities[id].layer) else { continue }
            let entity = document.entities[id]
            switch entity.primitive {
            case let .point(vertex):
                consider(vertex, as: .point, near: point, tolerance: tolerance, into: &candidates)
            case let .line(start, end):
                consider(start, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                consider(end, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                let segment = Segment2D(start: start, end: end)
                if let foot = foot(on: segment, from: point) {
                    consider(foot, as: .onLine, near: point, tolerance: tolerance, into: &candidates)
                }
                if distance(to: segment, from: point) <= tolerance {
                    near.append((id, .segment(segment)))
                }
            case let .polyline(vertices, closed, _):
                for vertex in vertices {
                    consider(vertex, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                }
                for segment in edges(vertices, closed: closed) {
                    if let foot = foot(on: segment, from: point) {
                        consider(foot, as: .onLine, near: point, tolerance: tolerance, into: &candidates)
                    }
                    if distance(to: segment, from: point) <= tolerance {
                        near.append((id, .segment(segment)))
                    }
                }
            case let .arc(center, radius, start, end, _):
                consider(center, as: .center, near: point, tolerance: tolerance, into: &candidates)
                let startPoint = polar(center: center, radius: radius, degrees: start)
                let endPoint = polar(center: center, radius: radius, degrees: end)
                consider(startPoint, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                consider(endPoint, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                if let onArc = nearest(onArcCenter: center, radius: radius, start: start, end: end, to: point) {
                    consider(onArc, as: .onLine, near: point, tolerance: tolerance, into: &candidates)
                }
                if distance(toArcCenter: center, radius: radius, start: start, end: end, from: point) <= tolerance {
                    near.append((id, .arc(center: center, radius: radius, start: start, end: end)))
                }
            case let .circle(center, radius):
                consider(center, as: .center, near: point, tolerance: tolerance, into: &candidates)
                if let onCircle = nearest(onCircleCenter: center, radius: radius, to: point) {
                    consider(onCircle, as: .onLine, near: point, tolerance: tolerance, into: &candidates)
                }
                if distance(toCircleCenter: center, radius: radius, from: point) <= tolerance {
                    near.append((id, .circle(center: center, radius: radius)))
                }
            case .text:
                break
            }
        }
        let limit = near.count
        if limit > 1 {
            for left in 0..<limit {
                for right in (left + 1)..<limit where near[left].entity != near[right].entity {
                    for hit in intersections(near[left].feature, near[right].feature) {
                        consider(hit, as: .intersection, near: point, tolerance: tolerance, into: &candidates)
                    }
                }
            }
        }
        let precise = candidates.filter { $0.kind != .onLine }
        let pool = precise.isEmpty ? candidates : precise
        return pool.min { lhs, rhs in
            if abs(lhs.distance - rhs.distance) <= 1e-3 {
                return rank(lhs.kind) < rank(rhs.kind)
            }
            return lhs.distance < rhs.distance
        }
    }

    private enum Curve {
        case segment(Segment2D)
        case circle(center: PlanarPoint, radius: Double)
        case arc(center: PlanarPoint, radius: Double, start: Double, end: Double)
    }

    private static func rank(_ kind: SnapKind) -> Int {
        switch kind {
        case .endpoint: return 0
        case .point: return 1
        case .intersection: return 2
        case .center: return 3
        case .onLine: return 4
        }
    }

    private static func consider(
        _ vertex: PlanarPoint,
        as kind: SnapKind,
        near point: PlanarPoint,
        tolerance: Double,
        into candidates: inout [DrawingSnapHit]
    ) {
        let distance = vertex.distance(to: point)
        if distance <= tolerance {
            candidates.append(DrawingSnapHit(kind: kind, point: vertex, distance: distance))
        }
    }

    private static func edges(_ vertices: [PlanarPoint], closed: Bool) -> [Segment2D] {
        guard vertices.count >= 2 else { return [] }
        var segments: [Segment2D] = []
        for index in 1..<vertices.count {
            segments.append(Segment2D(start: vertices[index - 1], end: vertices[index]))
        }
        if closed, let first = vertices.first, let last = vertices.last, first.distance(to: last) > 1e-9 {
            segments.append(Segment2D(start: last, end: first))
        }
        return segments
    }

    /// 端点そのものは端点候補に任せる。線の途中だけを返す。
    private static func foot(on segment: Segment2D, from point: PlanarPoint) -> PlanarPoint? {
        let vx = segment.end.x - segment.start.x
        let vy = segment.end.y - segment.start.y
        let lengthSquared = vx * vx + vy * vy
        guard lengthSquared > 1e-18 else { return nil }
        let t = ((point.x - segment.start.x) * vx + (point.y - segment.start.y) * vy) / lengthSquared
        guard t > 1e-6, t < 1 - 1e-6 else { return nil }
        return PlanarPoint(x: segment.start.x + t * vx, y: segment.start.y + t * vy)
    }

    private static func distance(to segment: Segment2D, from point: PlanarPoint) -> Double {
        let vx = segment.end.x - segment.start.x
        let vy = segment.end.y - segment.start.y
        let lengthSquared = vx * vx + vy * vy
        if lengthSquared <= 1e-18 { return point.distance(to: segment.start) }
        var t = ((point.x - segment.start.x) * vx + (point.y - segment.start.y) * vy) / lengthSquared
        t = min(1, max(0, t))
        return point.distance(to: PlanarPoint(x: segment.start.x + t * vx, y: segment.start.y + t * vy))
    }

    private static func polar(center: PlanarPoint, radius: Double, degrees: Double) -> PlanarPoint {
        let radians = degrees * .pi / 180
        return PlanarPoint(x: center.x + radius * cos(radians), y: center.y + radius * sin(radians))
    }

    private static func degrees(of point: PlanarPoint, from center: PlanarPoint) -> Double {
        var degrees = atan2(point.y - center.y, point.x - center.x) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    private static func sweep(start: Double, end: Double) -> Double {
        var sweep = end - start
        while sweep <= 0 { sweep += 360 }
        if sweep > 360 { sweep = 360 }
        return sweep
    }

    private static func contains(degrees: Double, start: Double, end: Double) -> Bool {
        var delta = degrees - start
        while delta < 0 { delta += 360 }
        while delta >= 360 { delta -= 360 }
        return delta <= sweep(start: start, end: end) + 1e-6
    }

    private static func nearest(onCircleCenter center: PlanarPoint, radius: Double, to point: PlanarPoint) -> PlanarPoint? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 1e-9, radius > 0 else { return nil }
        return PlanarPoint(x: center.x + radius * dx / length, y: center.y + radius * dy / length)
    }

    private static func nearest(onArcCenter center: PlanarPoint, radius: Double, start: Double, end: Double, to point: PlanarPoint) -> PlanarPoint? {
        guard let onCircle = nearest(onCircleCenter: center, radius: radius, to: point) else { return nil }
        guard contains(degrees: degrees(of: onCircle, from: center), start: start, end: end) else { return nil }
        return onCircle
    }

    private static func distance(toCircleCenter center: PlanarPoint, radius: Double, from point: PlanarPoint) -> Double {
        nearest(onCircleCenter: center, radius: radius, to: point)?.distance(to: point) ?? .infinity
    }

    private static func distance(toArcCenter center: PlanarPoint, radius: Double, start: Double, end: Double, from point: PlanarPoint) -> Double {
        if let onArc = nearest(onArcCenter: center, radius: radius, start: start, end: end, to: point) {
            return onArc.distance(to: point)
        }
        let ends = [
            polar(center: center, radius: radius, degrees: start),
            polar(center: center, radius: radius, degrees: end)
        ]
        return ends.map { $0.distance(to: point) }.min() ?? .infinity
    }

    private static func intersections(_ left: Curve, _ right: Curve) -> [PlanarPoint] {
        switch (left, right) {
        case let (.segment(a), .segment(b)):
            return segmentIntersection(a, b).map { [$0] } ?? []
        case let (.segment(segment), .circle(center, radius)),
             let (.circle(center, radius), .segment(segment)):
            return segmentCircle(segment, center: center, radius: radius)
        case let (.segment(segment), .arc(center, radius, start, end)),
             let (.arc(center, radius, start, end), .segment(segment)):
            return segmentCircle(segment, center: center, radius: radius).filter {
                contains(degrees: degrees(of: $0, from: center), start: start, end: end)
            }
        case let (.circle(c1, r1), .circle(c2, r2)):
            return circleCircle(c1, r1, c2, r2)
        case let (.circle(center, radius), .arc(arcCenter, arcRadius, start, end)),
             let (.arc(arcCenter, arcRadius, start, end), .circle(center, radius)):
            return circleCircle(center, radius, arcCenter, arcRadius).filter {
                contains(degrees: degrees(of: $0, from: arcCenter), start: start, end: end)
            }
        case let (.arc(c1, r1, s1, e1), .arc(c2, r2, s2, e2)):
            return circleCircle(c1, r1, c2, r2).filter {
                contains(degrees: degrees(of: $0, from: c1), start: s1, end: e1)
                    && contains(degrees: degrees(of: $0, from: c2), start: s2, end: e2)
            }
        }
    }

    private static func segmentIntersection(_ a: Segment2D, _ b: Segment2D) -> PlanarPoint? {
        if sharesEnd(a, b) { return nil }
        let rx = a.end.x - a.start.x
        let ry = a.end.y - a.start.y
        let sx = b.end.x - b.start.x
        let sy = b.end.y - b.start.y
        let denominator = rx * sy - ry * sx
        if abs(denominator) < 1e-12 { return nil }
        let qpx = b.start.x - a.start.x
        let qpy = b.start.y - a.start.y
        let t = (qpx * sy - qpy * sx) / denominator
        let u = (qpx * ry - qpy * rx) / denominator
        guard t >= -1e-9, t <= 1 + 1e-9, u >= -1e-9, u <= 1 + 1e-9 else { return nil }
        return PlanarPoint(x: a.start.x + t * rx, y: a.start.y + t * ry)
    }

    private static func sharesEnd(_ a: Segment2D, _ b: Segment2D) -> Bool {
        let points = [a.start, a.end]
        return points.contains { point in
            point.distance(to: b.start) < 1e-6 || point.distance(to: b.end) < 1e-6
        }
    }

    private static func segmentCircle(_ segment: Segment2D, center: PlanarPoint, radius: Double) -> [PlanarPoint] {
        let dx = segment.end.x - segment.start.x
        let dy = segment.end.y - segment.start.y
        let fx = segment.start.x - center.x
        let fy = segment.start.y - center.y
        let a = dx * dx + dy * dy
        guard a > 1e-18 else { return [] }
        let b = 2 * (fx * dx + fy * dy)
        let c = fx * fx + fy * fy - radius * radius
        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else { return [] }
        let root = discriminant.squareRoot()
        return [(-b - root) / (2 * a), (-b + root) / (2 * a)].compactMap { t in
            guard t >= -1e-9, t <= 1 + 1e-9 else { return nil }
            let point = PlanarPoint(x: segment.start.x + t * dx, y: segment.start.y + t * dy)
            if point.distance(to: segment.start) < 1e-6 || point.distance(to: segment.end) < 1e-6 { return nil }
            return point
        }
    }

    private static func circleCircle(_ c1: PlanarPoint, _ r1: Double, _ c2: PlanarPoint, _ r2: Double) -> [PlanarPoint] {
        let dx = c2.x - c1.x
        let dy = c2.y - c1.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > 1e-9 else { return [] }
        guard distance <= r1 + r2 + 1e-8, distance >= abs(r1 - r2) - 1e-8 else { return [] }
        let along = (r1 * r1 - r2 * r2 + distance * distance) / (2 * distance)
        let heightSquared = max(0, r1 * r1 - along * along)
        let height = heightSquared.squareRoot()
        let base = PlanarPoint(x: c1.x + along * dx / distance, y: c1.y + along * dy / distance)
        let offsetX = height * -dy / distance
        let offsetY = height * dx / distance
        if height < 1e-8 { return [base] }
        return [
            PlanarPoint(x: base.x + offsetX, y: base.y + offsetY),
            PlanarPoint(x: base.x - offsetX, y: base.y - offsetY)
        ]
    }
}

/// 測設の目標にしてよい名前。標高のような数字だけの文字は名前にしない。
public enum StakeTargetNames {
    public static func isName(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let plain = trimmed.replacingOccurrences(of: ",", with: "")
        return Double(plain) == nil
    }
}

public enum StakeoutPrecision: Sendable, Equatable {
    case centimeters
    case meters

    /// cm は、座標簿の点だけで合わせた図面のときだけ。地図並みや、そのまま載せた SFC はメートル。
    public static func decide(_ accuracy: AlignmentAccuracy?) -> StakeoutPrecision {
        accuracy == .coordinateBook ? .centimeters : .meters
    }
}

public enum StakeoutText {
    public static func meters(_ meters: Double, precision: StakeoutPrecision) -> String {
        let magnitude = abs(meters)
        if magnitude >= 1000 {
            switch precision {
            case .centimeters: return String(format: "%.2f km", meters / 1000)
            case .meters: return String(format: "%.1f km", meters / 1000)
            }
        }
        switch precision {
        case .centimeters: return String(format: "%.2f m", meters)
        case .meters: return String(format: "%.0f m", meters)
        }
    }
}

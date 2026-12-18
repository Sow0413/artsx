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
    /// 交点の総当たりは、タップとの距離が近い曲線だけ、この本数まで。
    /// 索引の並びで先に切ると、後から入る長い線の交点が落ちる。
    private static let crossingCandidateCap = 64

    /// タップ位置から、見えている図形の端点・点・交点・中心・線上。上位が半径内にあれば線上は出さない。
    public static func nearest(in document: DrawingDocument, to point: PlanarPoint, tolerance: Double) -> DrawingSnapHit? {
        guard tolerance > 0, tolerance.isFinite else { return nil }
        let visible = Set(document.layers.filter(\.isVisible).map(\.name))
        let query = DrawingBounds(minX: point.x, minY: point.y, maxX: point.x, maxY: point.y).padded(tolerance)
        let ids = document.index.entityIDs(in: query)
        var candidates: [DrawingSnapHit] = []
        var near: [NearCurve] = []
        for id in ids {
            if Task.isCancelled { return nil }
            guard document.entities.indices.contains(id), visible.contains(document.entities[id].layer) else { continue }
            let entity = document.entities[id]
            switch entity.primitive {
            case let .point(vertex):
                consider(vertex, as: .point, near: point, tolerance: tolerance, into: &candidates)
            case let .line(start, end):
                if query.contains(start) {
                    consider(start, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                }
                if query.contains(end) {
                    consider(end, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                }
                considerSegment(
                    Segment2D(start: start, end: end),
                    entity: id,
                    near: point,
                    tolerance: tolerance,
                    search: query,
                    candidates: &candidates,
                    curves: &near
                )
            case let .polyline(vertices, closed, _):
                var step = 0
                for vertex in vertices {
                    step += 1
                    if step.isMultiple(of: 48), Task.isCancelled { return nil }
                    if query.contains(vertex) {
                        consider(vertex, as: .endpoint, near: point, tolerance: tolerance, into: &candidates)
                    }
                }
                if vertices.count >= 2 {
                    for index in 1..<vertices.count {
                        step += 1
                        if step.isMultiple(of: 48), Task.isCancelled { return nil }
                        considerSegment(
                            Segment2D(start: vertices[index - 1], end: vertices[index]),
                            entity: id,
                            near: point,
                            tolerance: tolerance,
                            search: query,
                            candidates: &candidates,
                            curves: &near
                        )
                    }
                    if closed, let first = vertices.first, let last = vertices.last, first.distance(to: last) > 1e-9 {
                        considerSegment(
                            Segment2D(start: last, end: first),
                            entity: id,
                            near: point,
                            tolerance: tolerance,
                            search: query,
                            candidates: &candidates,
                            curves: &near
                        )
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
                let gap = distance(toArcCenter: center, radius: radius, start: start, end: end, from: point)
                if gap <= tolerance {
                    near.append(NearCurve(
                        entity: id,
                        feature: .arc(center: center, radius: radius, start: start, end: end),
                        distance: gap
                    ))
                }
            case let .circle(center, radius):
                consider(center, as: .center, near: point, tolerance: tolerance, into: &candidates)
                if let onCircle = nearest(onCircleCenter: center, radius: radius, to: point) {
                    consider(onCircle, as: .onLine, near: point, tolerance: tolerance, into: &candidates)
                }
                let gap = distance(toCircleCenter: center, radius: radius, from: point)
                if gap <= tolerance {
                    near.append(NearCurve(entity: id, feature: .circle(center: center, radius: radius), distance: gap))
                }
            case .text:
                break
            }
        }
        let chosen = cappedForCrossing(near)
        if chosen.count > 1 {
            for left in 0..<chosen.count {
                if Task.isCancelled { return nil }
                for right in (left + 1)..<chosen.count where chosen[left].entity != chosen[right].entity {
                    for hit in intersections(chosen[left].feature, chosen[right].feature) {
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

    /// 交点を計算せず、見える端点・点・中心のうちいちばん近いもの。索引の範囲を広げて探す。
    public static func nearestVertex(in document: DrawingDocument, to point: PlanarPoint) -> DrawingSnapHit? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let visible = Set(document.layers.filter(\.isVisible).map(\.name))
        let span = max(document.bounds.width, document.bounds.height)
        guard span.isFinite, span > 0 else {
            return closestVertex(in: document, to: point, radius: .infinity, visible: visible)
        }
        var radius = max(span / 512, 1e-6)
        let limit = max(span * 2, radius)
        while radius <= limit {
            if Task.isCancelled { return nil }
            if let hit = closestVertex(in: document, to: point, radius: radius, visible: visible) {
                return hit
            }
            let next = radius * 2
            if next <= radius { break }
            radius = next
        }
        return closestVertex(in: document, to: point, radius: .infinity, visible: visible)
    }

    private struct NearCurve {
        var entity: Int
        var feature: Curve
        var distance: Double
    }

    private enum Curve {
        case segment(Segment2D)
        case circle(center: PlanarPoint, radius: Double)
        case arc(center: PlanarPoint, radius: Double, start: Double, end: Double)
    }

    private static func cappedForCrossing(_ near: [NearCurve]) -> [NearCurve] {
        guard near.count > crossingCandidateCap else { return near }
        return Array(near.sorted { $0.distance < $1.distance }.prefix(crossingCandidateCap))
    }

    private static func considerSegment(
        _ segment: Segment2D,
        entity: Int,
        near point: PlanarPoint,
        tolerance: Double,
        search: DrawingBounds,
        candidates: inout [DrawingSnapHit],
        curves: inout [NearCurve]
    ) {
        if segmentMisses(segment, search: search) { return }
        let gap = distance(to: segment, from: point)
        guard gap <= tolerance else { return }
        if let foot = foot(on: segment, from: point) {
            consider(foot, as: .onLine, near: point, tolerance: tolerance, into: &candidates)
        }
        curves.append(NearCurve(entity: entity, feature: .segment(segment), distance: gap))
    }

    private static func segmentMisses(_ segment: Segment2D, search: DrawingBounds) -> Bool {
        let minX = min(segment.start.x, segment.end.x)
        let maxX = max(segment.start.x, segment.end.x)
        let minY = min(segment.start.y, segment.end.y)
        let maxY = max(segment.start.y, segment.end.y)
        return minX > search.maxX || maxX < search.minX || minY > search.maxY || maxY < search.minY
    }

    private static func closestVertex(
        in document: DrawingDocument,
        to point: PlanarPoint,
        radius: Double,
        visible: Set<String>
    ) -> DrawingSnapHit? {
        let unbounded = !radius.isFinite
        let query: DrawingBounds
        if unbounded {
            query = document.bounds.isEmpty
                ? DrawingBounds(minX: point.x - 1, minY: point.y - 1, maxX: point.x + 1, maxY: point.y + 1)
                : document.bounds.padded(max(document.bounds.width, document.bounds.height, 1))
        } else {
            query = DrawingBounds(minX: point.x, minY: point.y, maxX: point.x, maxY: point.y).padded(radius)
        }
        var best: DrawingSnapHit?
        for id in document.index.entityIDs(in: query) {
            if Task.isCancelled { return nil }
            guard document.entities.indices.contains(id), visible.contains(document.entities[id].layer) else { continue }
            switch document.entities[id].primitive {
            case let .point(vertex):
                offer(vertex, as: .point, near: point, radius: radius, best: &best)
            case let .line(start, end):
                offer(start, as: .endpoint, near: point, radius: radius, best: &best)
                offer(end, as: .endpoint, near: point, radius: radius, best: &best)
            case let .polyline(vertices, _, _):
                for vertex in vertices {
                    offer(vertex, as: .endpoint, near: point, radius: radius, best: &best)
                }
            case let .arc(center, arcRadius, start, end, _):
                offer(center, as: .center, near: point, radius: radius, best: &best)
                offer(polar(center: center, radius: arcRadius, degrees: start), as: .endpoint, near: point, radius: radius, best: &best)
                offer(polar(center: center, radius: arcRadius, degrees: end), as: .endpoint, near: point, radius: radius, best: &best)
            case let .circle(center, _):
                offer(center, as: .center, near: point, radius: radius, best: &best)
            case .text:
                break
            }
        }
        return best
    }

    private static func offer(
        _ vertex: PlanarPoint,
        as kind: SnapKind,
        near point: PlanarPoint,
        radius: Double,
        best: inout DrawingSnapHit?
    ) {
        if radius.isFinite {
            if abs(vertex.x - point.x) > radius || abs(vertex.y - point.y) > radius { return }
        }
        let distance = vertex.distance(to: point)
        guard !radius.isFinite || distance <= radius else { return }
        guard let current = best else {
            best = DrawingSnapHit(kind: kind, point: vertex, distance: distance)
            return
        }
        if abs(distance - current.distance) <= 1e-3 {
            if rank(kind) < rank(current.kind) {
                best = DrawingSnapHit(kind: kind, point: vertex, distance: distance)
            }
        } else if distance < current.distance {
            best = DrawingSnapHit(kind: kind, point: vertex, distance: distance)
        }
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

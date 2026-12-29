import Foundation
import SurveyCore

/// 保存の置き場。デモと画面確認は本番と混ぜない。
public enum TowerSketchBucket: String, Sendable {
    case live
    case demo
    case preview
}

/// 点の ID を順に結んだ線。座標は持たない。
public struct TowerSketchLine: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var pointIDs: [String]
    public var colorCode: String
    public var lineStyleCode: String
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: UUID = UUID(), pointIDs: [String], colorCode: String, lineStyleCode: String, updatedAt: Date, deleted: Bool = false) {
        self.id = id
        self.pointIDs = pointIDs
        self.colorCode = colorCode
        self.lineStyleCode = lineStyleCode
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

/// 点の ID で囲んだ面。座標は持たない。
public struct TowerSketchArea: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var pointIDs: [String]
    public var colorCode: String
    public var lineStyleCode: String
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: UUID = UUID(), pointIDs: [String], colorCode: String, lineStyleCode: String, updatedAt: Date, deleted: Bool = false) {
        self.id = id
        self.pointIDs = pointIDs
        self.colorCode = colorCode
        self.lineStyleCode = lineStyleCode
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

/// 点ごとの記号。`symbolCode` は固定コード。標準に戻したときは削除の印。
public struct TowerPointSymbol: Equatable, Sendable {
    public var pointID: String
    public var symbolCode: String
    public var updatedAt: Date
    public var deleted: Bool

    public init(pointID: String, symbolCode: String, updatedAt: Date, deleted: Bool = false) {
        self.pointID = pointID
        self.symbolCode = symbolCode
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

/// 今の点の位置。観測があれば実測、無ければ計画。
public struct TowerPointFix: Equatable, Sendable {
    public var id: String
    public var name: String
    public var northing: Double
    public var easting: Double
    public var measured: Bool
}

public struct TowerSketchEdge: Equatable, Sendable {
    public var fromID: String
    public var toID: String
    public var lengthMeters: Double
    public var midNorthing: Double
    public var midEasting: Double
}

public struct TowerResolvedPath: Equatable, Sendable {
    public var id: UUID
    public var vertices: [TowerPointFix]
    public var edges: [TowerSketchEdge]
    public var colorCode: String
    public var lineStyleCode: String
    public var closed: Bool
    public var areaSquareMeters: Double?
    public var crosses: Bool
}

/// 線と囲みを、今の点の位置へ載せる。欠けた点は飛ばし、落ちない。
public enum TowerSketchGeometry {
    public static func fixes(plan: [PlannedPoint], observations: [ObservedMark]) -> [String: TowerPointFix] {
        var latest: [String: ObservedMark] = [:]
        for obs in observations where !obs.needsResurvey {
            guard let n = obs.northing, let e = obs.easting, n.isFinite, e.isFinite else { continue }
            let key = PointName.key(obs.name)
            if let prev = latest[key], prev.recordedAt > obs.recordedAt { continue }
            latest[key] = obs
        }
        var out: [String: TowerPointFix] = [:]
        for point in plan {
            let key = point.id
            guard !key.isEmpty else { continue }
            if let obs = latest[key], let n = obs.northing, let e = obs.easting {
                out[key] = TowerPointFix(id: key, name: point.name, northing: n, easting: e, measured: true)
            } else if let n = point.northing, let e = point.easting, n.isFinite, e.isFinite {
                out[key] = TowerPointFix(id: key, name: point.name, northing: n, easting: e, measured: false)
            }
        }
        return out
    }

    public static func resolve(
        id: UUID,
        pointIDs: [String],
        colorCode: String,
        lineStyleCode: String,
        closed: Bool,
        fixes: [String: TowerPointFix]
    ) -> TowerResolvedPath {
        var vertices: [TowerPointFix] = []
        for raw in pointIDs {
            let key = PointName.key(raw)
            guard let fix = fixes[key] else { continue }
            vertices.append(fix)
        }
        var edges: [TowerSketchEdge] = []
        if vertices.count >= 2 {
            for i in 0..<(vertices.count - 1) {
                if let edge = edge(from: vertices[i], to: vertices[i + 1]) { edges.append(edge) }
            }
            if closed, vertices.count >= 3, let edge = edge(from: vertices[vertices.count - 1], to: vertices[0]) {
                edges.append(edge)
            }
        }
        let plane = vertices.map { PlanePoint(northing: $0.northing, easting: $0.easting) }
        let area = closed ? PlanePolygon.areaSquareMeters(plane) : nil
        let crosses = closed && PlanePolygon.edgesCross(plane)
        return TowerResolvedPath(
            id: id,
            vertices: vertices,
            edges: edges,
            colorCode: colorCode,
            lineStyleCode: lineStyleCode,
            closed: closed,
            areaSquareMeters: area,
            crosses: crosses
        )
    }

    public static func edgeLengthText(_ meters: Double) -> String {
        String(format: "%.2f", meters)
    }

    public static func areaText(_ squareMeters: Double) -> String {
        String(format: "%.2f", squareMeters)
    }

    private static func edge(from: TowerPointFix, to: TowerPointFix) -> TowerSketchEdge? {
        let a = PlanePoint(northing: from.northing, easting: from.easting)
        let b = PlanePoint(northing: to.northing, easting: to.easting)
        guard let length = PlanePolygon.edgeLengthMeters(from: a, to: b) else { return nil }
        return TowerSketchEdge(
            fromID: from.id,
            toID: to.id,
            lengthMeters: length,
            midNorthing: (from.northing + to.northing) / 2,
            midEasting: (from.easting + to.easting) / 2
        )
    }
}

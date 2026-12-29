import Foundation

/// 図面の点と、測ってある点の1組。図面の座標は m。
public struct StakePair: Equatable, Sendable {
    public var drawing: PlanarPoint
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var height: Double?

    public init(drawing: PlanarPoint, name: String, latitude: Double, longitude: Double, height: Double? = nil) {
        self.drawing = drawing
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.height = height
    }
}

public enum StakeBasis: String, Equatable, Sendable {
    case ground
    case plane
}

public struct StakeEdge: Equatable, Sendable {
    public var from: Int
    public var to: Int
    public var drawing: Double
    public var measured: Double
    public var gap: Double { measured - drawing }

    public init(from: Int, to: Int, drawing: Double, measured: Double) {
        self.from = from
        self.to = to
        self.drawing = drawing
        self.measured = measured
    }

    public func has(_ point: Int) -> Bool { from == point || to == point }
}

public struct StakeComparison: Equatable, Sendable {
    public var edges: [StakeEdge]
    public var ratio: Double
    public var fit: SimilarityFit
    public var remarks: [String]
    public var missingHeight: Bool

    public init(edges: [StakeEdge], ratio: Double, fit: SimilarityFit, remarks: [String], missingHeight: Bool) {
        self.edges = edges
        self.ratio = ratio
        self.fit = fit
        self.remarks = remarks
        self.missingHeight = missingHeight
    }
}

/// 測ってある杭に図面を合わせる。縮尺は 1:1。計算は端末だけ。
public enum StakeFit {
    public static let needed = 3
    private static let earth = 6_371_000.0

    public static func order(_ count: Int) -> [(Int, Int)] {
        if count < 2 { return [] }
        if count == 2 { return [(0, 1)] }
        let ring = (0..<count).map { ($0, ($0 + 1) % count) }
        let rest = (0..<count).flatMap { a -> [(Int, Int)] in
            guard a + 2 < count else { return [] }
            return ((a + 2)..<count).map { (a, $0) }
        }.filter { !($0.0 == 0 && $0.1 == count - 1) }
        return ring + rest
    }

    public static func ground(_ a: StakePair, _ b: StakePair) -> Double? {
        guard let flat = GRS80Geodesic.inverse(
            latitude1: a.latitude,
            longitude1: a.longitude,
            latitude2: b.latitude,
            longitude2: b.longitude
        )?.distanceMeters else { return nil }
        let heights = [a.height, b.height].compactMap { $0 }
        let lift = heights.isEmpty ? 0.0 : heights.reduce(0, +) / Double(heights.count)
        return flat * (1 + lift / earth)
    }

    public static func compare(pairs: [StakePair], zone: Int, basis: StakeBasis) -> StakeComparison? {
        let order = order(pairs.count)
        if order.isEmpty { return nil }
        var edges: [StakeEdge] = []
        for (a, b) in order {
            let drawing = pairs[a].drawing.distance(to: pairs[b].drawing)
            guard let measured = meters(pairs[a], pairs[b], zone: zone, basis: basis) else { return nil }
            edges.append(StakeEdge(from: a, to: b, drawing: drawing, measured: measured))
        }
        if edges.contains(where: { !($0.drawing > 1e-6) || !($0.measured > 1e-6) }) { return nil }
        let mapped: [(source: PlanarPoint, target: PlanarPoint)] = pairs.compactMap { pair in
            guard let at = PlaneRectangular.forward(latitudeDegrees: pair.latitude, longitudeDegrees: pair.longitude, zone: zone) else { return nil }
            return (pair.drawing, PlanarPoint(x: at.eastingMeters, y: at.northingMeters))
        }
        guard mapped.count == pairs.count, let fit = SimilaritySolver.fit(mapped, lockScale: true) else { return nil }
        let ratio = edges.reduce(0) { $0 + $1.measured } / edges.reduce(0) { $0 + $1.drawing }
        return StakeComparison(
            edges: edges,
            ratio: ratio,
            fit: fit,
            remarks: remarks(pairs: pairs, edges: edges, ratio: ratio, fit: fit),
            missingHeight: basis == .ground && pairs.contains { $0.height == nil }
        )
    }

    public static func line(_ edge: StakeEdge) -> String {
        let more = abs(edge.gap) < 0.0005 ? "" : (edge.gap > 0 ? "（現地が長い）" : "（図面が長い）")
        let gap = abs(edge.gap) < 1 ? String(format: "%.1fcm", abs(edge.gap) * 100) : String(format: "%.2fm", abs(edge.gap))
        return String(format: "%d-%d　図面 %.3fm / 現地 %.3fm / 差 %@%@", edge.from + 1, edge.to + 1, edge.drawing, edge.measured, gap, more)
    }

    public static func pointSheet(_ points: [(name: String, north: Double, east: Double)]) -> DrawingDocument {
        var entities: [DrawingEntity] = []
        var id = 0
        let color = ZumenAlignDraw.canvasInk
        for point in points {
            let at = PlanarPoint(x: point.east, y: point.north)
            entities.append(DrawingEntity(id: id, layer: "点", color: color, primitive: .point(at), bounds: DrawingBounds(enclosing: [at])))
            id += 1
            entities.append(DrawingEntity(id: id, layer: "点名", color: color, primitive: .text(origin: at, string: point.name, height: 1, rotationDegrees: 0), bounds: DrawingBounds(enclosing: [at])))
            id += 1
        }
        let bounds = entities.reduce(DrawingBounds.empty) { $0.union($1.bounds) }
        return DrawingDocument(
            layers: [
                DrawingLayer(name: "点", color: color, isVisible: true),
                DrawingLayer(name: "点名", color: color, isVisible: true),
            ],
            entities: entities,
            bounds: bounds.isEmpty ? DrawingBounds(minX: 0, minY: 0, maxX: 1, maxY: 1) : bounds,
            unsupportedCounts: [:],
            codePage: "utf-8",
            unitWarning: nil,
            index: DrawingSpatialIndex(entities: entities)
        )
    }

    public static func overlayPaths(document: DrawingDocument, transform: Similarity2D, zone: Int) -> [GeographicPath] {
        let color = DrawingColor(red: 0.12, green: 0.12, blue: 0.12)
        var paths: [GeographicPath] = []
        for entity in document.entities {
            if case let .point(point) = entity.primitive {
                paths.append(contentsOf: pointCross(point, transform: transform, zone: zone, color: color))
                continue
            }
            let stroke = entity.stroke
            guard stroke.count >= 2 else { continue }
            let coords = geoCoords(stroke, transform: transform, zone: zone)
            guard coords.count >= 2 else { continue }
            paths.append(GeographicPath(coordinates: coords, color: color))
        }
        return paths
    }

    private static func pointCross(_ point: PlanarPoint, transform: Similarity2D, zone: Int, color: DrawingColor) -> [GeographicPath] {
        let placed = transform.apply(point)
        let arm = 0.4
        let horizontal = [
            PlanarPoint(x: placed.x - arm, y: placed.y),
            PlanarPoint(x: placed.x + arm, y: placed.y),
        ]
        let vertical = [
            PlanarPoint(x: placed.x, y: placed.y - arm),
            PlanarPoint(x: placed.x, y: placed.y + arm),
        ]
        return [horizontal, vertical].compactMap { stroke in
            let coords = stroke.compactMap { item -> GeoCoord? in
                guard let geo = PlaneRectangular.inverse(northingMeters: item.y, eastingMeters: item.x, zone: zone) else { return nil }
                return GeoCoord(latitudeDegrees: geo.latitudeDegrees, longitudeDegrees: geo.longitudeDegrees)
            }
            guard coords.count >= 2 else { return nil }
            return GeographicPath(coordinates: coords, color: color)
        }
    }

    private static func geoCoords(_ stroke: [PlanarPoint], transform: Similarity2D, zone: Int) -> [GeoCoord] {
        stroke.compactMap { point in
            let placed = transform.apply(point)
            guard let geo = PlaneRectangular.inverse(northingMeters: placed.y, eastingMeters: placed.x, zone: zone) else { return nil }
            return GeoCoord(latitudeDegrees: geo.latitudeDegrees, longitudeDegrees: geo.longitudeDegrees)
        }
    }

    private static func meters(_ a: StakePair, _ b: StakePair, zone: Int, basis: StakeBasis) -> Double? {
        switch basis {
        case .ground: return ground(a, b)
        case .plane:
            guard let from = PlaneRectangular.forward(latitudeDegrees: a.latitude, longitudeDegrees: a.longitude, zone: zone),
                  let to = PlaneRectangular.forward(latitudeDegrees: b.latitude, longitudeDegrees: b.longitude, zone: zone) else { return nil }
            return GeoMath.hypotenuse(from.eastingMeters - to.eastingMeters, from.northingMeters - to.northingMeters)
        }
    }

    private static func remarks(pairs: [StakePair], edges: [StakeEdge], ratio: Double, fit: SimilarityFit) -> [String] {
        var lines: [String] = []
        if pairs.count < needed {
            lines.append("2点だけなので、点の取り違えに気付けません。今は仮に重ねて見るだけです。合わせるには、もう1点足してください。")
            if abs(ratio - 1) > 0.02 {
                lines.append(unit(ratio))
            }
            return lines
        }
        let worst = edges.map { abs($0.gap) }.max() ?? 0
        if worst > 0.05, abs(ratio - 1) > 0.005, edges.allSatisfy({ abs($0.measured - $0.drawing * ratio) < max(0.01, worst * 0.2) }) {
            lines.append(unit(ratio))
        } else if worst > 0.01 {
            let edge = edges.max { abs($0.gap) < abs($1.gap) }!
            lines.append("距離の差がいちばん大きいのは、\(edge.from + 1)-\(edge.to + 1) です。")
        }
        if pairs.count >= 3, fit.residualsMeters.max() ?? 0 > max(0.05, worst * 3) {
            lines.append("距離は合っていますが、点の並ぶ向きが図面と逆です。点の組か、図面が裏返しでないかを見てください。")
        }
        return lines
    }

    private static func unit(_ ratio: Double) -> String {
        "どの距離も、同じ割合で違います。現地は図面の\(String(format: "%.4f", ratio))倍です。図面の単位か縮尺を確かめてください。"
    }
}

public enum ZumenChildStore {
    public static let folderName = "現場グループの図面"

    public static func root(at siteDirectory: URL) -> URL {
        siteDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    public static func keepOnly(site: String?, at siteDirectory: URL) {
        let root = root(at: siteDirectory)
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent != site {
            try? FileManager.default.removeItem(at: file)
        }
        if let site {
            try? FileManager.default.createDirectory(at: root.appendingPathComponent(site, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    public static func savePack(_ data: Data, site: String, at siteDirectory: URL) throws {
        keepOnly(site: site, at: siteDirectory)
        try data.write(to: root(at: siteDirectory).appendingPathComponent(site).appendingPathComponent("pack.json"), options: .atomic)
    }

    public static func saveLines(_ data: Data, site: String, ichi: Int, at siteDirectory: URL) throws {
        try data.write(to: root(at: siteDirectory).appendingPathComponent(site).appendingPathComponent("sen-\(ichi).json"), options: .atomic)
    }

    public static func overlayPaths(site: String, at siteDirectory: URL) -> [GeographicPath] {
        let folder = root(at: siteDirectory).appendingPathComponent(site, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("pack.json")),
              let pack = ZumenAlignParse.pack(data) else { return [] }
        return pack.zumen.flatMap { place -> [GeographicPath] in
            guard let linesData = try? Data(contentsOf: folder.appendingPathComponent("sen-\(place.ichi).json")),
                  let lines = ZumenAlignParse.lines(linesData) else { return [] }
            return ZumenAlignDraw.mapPaths(lines)
        }
    }
}

public enum ZumenSentStore {
    public static func save(_ names: [String], projectName: String, at root: URL) throws {
        let url = try ZumenAlignStore.folder(projectName: projectName, at: root).appendingPathComponent("sent.json")
        try JSONEncoder().encode(names).write(to: url, options: .atomic)
    }

    public static func load(projectName: String, at root: URL) -> [String] {
        guard let url = try? ZumenAlignStore.folder(projectName: projectName, at: root).appendingPathComponent("sent.json"),
              let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return names
    }

    /// 図面を端末専用へ送った時の共有現場。位置合わせは同じ共有現場のあいだだけ使う。
    public static func saveDeviceOnly(sharedSiteID: String, projectName: String, at root: URL) throws {
        let url = try ZumenAlignStore.folder(projectName: projectName, at: root).appendingPathComponent("device-only.json")
        try JSONEncoder().encode(sharedSiteID).write(to: url, options: .atomic)
    }

    public static func clearDeviceOnly(projectName: String, at root: URL) throws {
        let url = try ZumenAlignStore.folder(projectName: projectName, at: root).appendingPathComponent("device-only.json")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public static func loadDeviceOnlySharedSite(projectName: String, at root: URL) -> String? {
        guard let url = try? ZumenAlignStore.folder(projectName: projectName, at: root).appendingPathComponent("device-only.json"),
              let data = try? Data(contentsOf: url),
              let site = try? JSONDecoder().decode(String.self, from: data) else { return nil }
        let trimmed = site.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

import Foundation
import SurveyCore

@MainActor
final class KuiSession: ObservableObject {
    enum Page { case idle, pick, choose, compare, done }

    @Published var page: Page = .idle
    @Published var document: DrawingDocument? {
        didSet { rebuildNamedPoints() }
    }
    @Published var title = ""
    @Published var camera = DrawingCamera()
    @Published var spot: PlanarPoint?
    @Published var pairs: [(at: PlanarPoint, label: String?, entry: CoordinateBookEntry)] = []
    @Published var comparison: StakeComparison?
    @Published var message = ""
    @Published var files: [ZumenFile] = []
    @Published var needsUnit = false
    @Published private(set) var namedPoints: [String] = []
    private var namedMarks: [String: PlanarPoint] = [:]
    private var rawDocument: DrawingDocument?

    private weak var field: FieldModel?

    var isOpen: Bool { page != .idle }

    func attach(field: FieldModel) {
        self.field = field
        reloadFiles()
    }

    func reloadFiles() {
        guard let field, let project = field.drawing.project else {
            files = []
            return
        }
        if ZumenLaunch.arguments.contains("-kuiFixture") {
            seed(field: field, project: project)
        }
        files = ZumenSiteFiles.collect(projectName: project.name, at: field.drawing.projectsRoot).filter {
            let ext = ($0.name as NSString).pathExtension.lowercased()
            return ["dxf", "sfc", "csv"].contains(ext)
        }
    }

    private func seed(field: FieldModel, project: SurveyProject) {
        guard let directory = try? ProjectStore.projectDirectory(project.name, at: field.drawing.projectsRoot) else { return }
        let dxf = directory.appendingPathComponent("設計/杭図面.dxf")
        do {
            let body = """
            0
            SECTION
            2
            ENTITIES
            0
            POINT
            8
            点
            10
            0
            20
            0
            0
            TEXT
            8
            点名
            10
            0
            20
            0
            40
            1
            1
            K1
            0
            POINT
            8
            点
            10
            10
            20
            0
            0
            TEXT
            8
            点名
            10
            10
            20
            0
            40
            1
            1
            K2
            0
            POINT
            8
            点
            10
            10
            20
            8
            0
            TEXT
            8
            点名
            10
            10
            20
            8
            40
            1
            1
            K3
            0
            LINE
            8
            0
            10
            0
            20
            0
            11
            10
            21
            0
            0
            LINE
            8
            0
            10
            10
            20
            0
            11
            10
            21
            8
            0
            ENDSEC
            0
            EOF

            """
            try? Data(body.utf8).write(to: dxf)
        }
        let csv = directory.appendingPathComponent("座標簿/杭.csv")
        if !FileManager.default.fileExists(atPath: csv.path) {
            try? Data("点名,北,東\nK1,0,0\nK2,0,10\nK3,8,10\n".utf8).write(to: csv)
        }
        if field.basicPoints().isEmpty {
            let zone = field.drawing.zone
            let rows: [(String, Double, Double)] = [("K1", 0, 0), ("K2", 0, 10), ("K3", 8, 10)]
            let entries = rows.compactMap { name, north, east -> CoordinateBookEntry? in
                guard let geo = PlaneRectangular.inverse(northingMeters: north, eastingMeters: east, zone: zone) else { return nil }
                return CoordinateBookEntry(
                    name: name,
                    latitudeDegrees: geo.latitudeDegrees,
                    longitudeDegrees: geo.longitudeDegrees,
                    ellipsoidalHeightMeters: 40,
                    horizontalAccuracyMeters: 0.02,
                    verticalAccuracyMeters: nil,
                    satelliteCount: nil,
                    fixDurationSeconds: 0,
                    recordedAt: Date()
                )
            }
            try? ProjectStore.saveCoordinates(entries, projectName: project.name, at: field.drawing.projectsRoot)
        }
    }

    func open() {
        reloadFiles()
        page = .pick
        document = nil
        rawDocument = nil
        needsUnit = false
        pairs = []
        comparison = nil
        message = ""
        spot = nil
        camera = DrawingCamera()
        if files.count == 1 { load(files[0]) }
    }

    func close() {
        page = .idle
        document = nil
        pairs = []
        comparison = nil
    }

    func back() {
        switch page {
        case .choose, .compare: page = .pick
        case .done, .pick: close()
        case .idle: break
        }
    }

    func load(_ file: ZumenFile) {
        guard let url = file.url, let data = try? Data(contentsOf: url) else {
            message = "ファイルを開けませんでした。"
            return
        }
        title = file.name
        let ext = (file.name as NSString).pathExtension.lowercased()
        do {
            if ext == "dxf" {
                let parsed = try DXFParser.parse(data)
                if let meters = declaredMeters(parsed.unitCode) {
                    document = parsed.scaled(by: meters)
                    needsUnit = false
                } else {
                    rawDocument = parsed
                    document = nil
                    needsUnit = true
                }
            } else if ext == "sfc" {
                document = try SFCParser.parse(data)
                needsUnit = false
            } else {
                let zone = field?.drawing.zone ?? 7
                let entries = CoordinateExchange.parse(data: data, filename: file.name, zone: zone)
                let points = entries.compactMap { entry -> (String, Double, Double)? in
                    guard let plane = PlaneRectangular.forward(latitudeDegrees: entry.latitudeDegrees, longitudeDegrees: entry.longitudeDegrees, zone: zone) else { return nil }
                    return (entry.name, plane.northingMeters, plane.eastingMeters)
                }
                document = StakeFit.pointSheet(points)
                needsUnit = false
            }
            page = .pick
        } catch {
            message = "この図面は端末で読めません。"
        }
    }

    func chooseUnit(_ metersPerUnit: Double) {
        guard let rawDocument else { return }
        document = rawDocument.scaled(by: metersPerUnit)
        self.rawDocument = nil
        needsUnit = false
        page = .pick
    }

    func unitChoiceTitle(_ label: String, metersPerUnit: Double) -> String {
        guard let rawDocument else { return label }
        let width = rawDocument.bounds.width * metersPerUnit
        let height = rawDocument.bounds.height * metersPerUnit
        return String(format: "%@（%.1fm × %.1fm）", label, width, height)
    }

    var snapTolerance: Double {
        guard let document else { return 1 }
        return max(0.05, max(document.bounds.width, document.bounds.height) * 0.02)
    }

    func point(named name: String) -> PlanarPoint? {
        namedMarks[name]
    }

    func selectNamed(_ name: String) {
        guard let point = namedMarks[name] else { return }
        spot = point
        message = ""
    }

    private func rebuildNamedPoints() {
        guard let document else {
            namedMarks = [:]
            namedPoints = []
            return
        }
        let marks = document.entities.compactMap { entity -> PlanarPoint? in
            switch entity.primitive {
            case let .point(point): return point
            case let .circle(center, _): return center
            default: return nil
            }
        }
        var seen = Set<String>()
        var names: [String] = []
        var resolved: [String: PlanarPoint] = [:]
        let tolerance = max(0.05, max(document.bounds.width, document.bounds.height) * 0.02)
        for entity in document.entities {
            guard case let .text(origin, string, _, _) = entity.primitive else { continue }
            let name = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 16, seen.insert(name).inserted else { continue }
            guard let nearest = marks.min(by: { $0.distance(to: origin) < $1.distance(to: origin) }),
                  nearest.distance(to: origin) <= tolerance else { continue }
            names.append(name)
            resolved[name] = nearest
        }
        namedMarks = resolved
        namedPoints = names
    }

    private func declaredMeters(_ unitCode: Int) -> Double? {
        switch unitCode {
        case 1: return 0.0254
        case 2: return 0.3048
        case 4: return 0.001
        case 5: return 0.01
        case 6: return 1
        default: return nil
        }
    }

    func touch(_ point: PlanarPoint, tolerance: Double) {
        guard let document else { return }
        if let hit = ZumenAlignSnap.hit(in: document, at: point, tolerance: tolerance) {
            spot = hit
            message = ""
        } else {
            message = ZumenAlignSnap.miss
        }
    }

    func chooseStake() {
        guard spot != nil else { return }
        page = .choose
    }

    func pair(_ entry: CoordinateBookEntry) {
        guard let spot else { return }
        pairs.removeAll { $0.entry.name == entry.name || $0.at.distance(to: spot) < 1e-9 }
        pairs.append((spot, name(at: spot), entry))
        self.spot = nil
        page = .pick
    }

    func compare() {
        guard let field else { return }
        let zone = field.drawing.zone
        let stakes = pairs.map {
            StakePair(
                drawing: $0.at,
                name: $0.entry.name,
                latitude: $0.entry.latitudeDegrees,
                longitude: $0.entry.longitudeDegrees,
                height: $0.entry.ellipsoidalHeightMeters ?? $0.entry.orthometricHeightMeters
            )
        }
        guard let found = StakeFit.compare(pairs: stakes, zone: zone, basis: .ground) else {
            message = "同じ場所の点があるので、比べられません。離れた点を2つ以上選んでください。"
            return
        }
        comparison = found
        page = .compare
    }

    func fit() {
        guard let comparison, pairs.count >= StakeFit.needed, let document, let field else { return }
        field.applyKuiOverlay(StakeFit.overlayPaths(document: document, transform: comparison.fit.transform, zone: field.drawing.zone))
        page = .done
    }

    func preview() {
        guard let comparison, let document, let field else { return }
        field.applyKuiOverlay(StakeFit.overlayPaths(document: document, transform: comparison.fit.transform, zone: field.drawing.zone))
        field.tab = .map
        field.showDrawing = true
        close()
    }

    func seeMap() {
        field?.tab = .map
        field?.showDrawing = true
        close()
    }

    private func name(at point: PlanarPoint) -> String? {
        document?.entities.compactMap { entity -> String? in
            if case let .text(origin, string, _, _) = entity.primitive, origin.distance(to: point) <= snapTolerance {
                return string
            }
            return nil
        }.first
    }
}

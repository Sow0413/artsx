#if canImport(ArtsAdvance)
import Foundation
import ArtsAdvance
import SurveyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 画面確認用の合成現場。実在の現場・座標・接続先は入れない。
@MainActor
enum CommandTowerPreview {
    static let store: AdvanceStore = makeStore()
    private static var didBoot = false

    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerPreview")
    }

    static func bootstrap() async {
        guard !didBoot else { return }
        didBoot = true
        await store.open(siteID: CommandTowerPreviewGateway.siteID)
        if Task.isCancelled { didBoot = false; return }
        CommandTowerPreviewGateway.clock.advance(42)
        await store.tick()
        seedReviews()
        store.show(.reviewQueue)
    }

    private static func makeStore() -> AdvanceStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommandTowerPreviewGateway.self]
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration)
        let client = GatewayClient(
            config: GatewayConfig(baseURL: URL(string: "https://preview.invalid")!, deviceID: "preview-pad", token: { "preview-token" }),
            session: session)
        let store = AdvanceStore(commander: Commander(client: client), surveyor: "preview-surveyor", clock: CommandTowerPreviewGateway.clock,
                            plan: plan, observations: observations, controlPoints: controlPoints, sketchBucket: .preview)
        seedControlRecords(store)
        return store
    }

    /// 合成の現場の平面（メートル）。9系の原点付近。緯度経度は PlaneRectangular.inverse で戻す。
    private static let plan: [PlannedPoint] = [
        PlannedPoint(name: "P1", northing: 20, easting: 24),
        PlannedPoint(name: "P2", northing: 48, easting: 36),
        PlannedPoint(name: "P3", northing: 70, easting: 50),
        PlannedPoint(name: "P4", northing: 28, easting: 90),
        PlannedPoint(name: "P5", northing: 96, easting: 70),
        PlannedPoint(name: "P6", northing: 120, easting: 40),
        PlannedPoint(name: "P7", northing: 150, easting: 78),
        PlannedPoint(name: "P8", northing: 30, easting: 140),
        PlannedPoint(name: "P9", northing: 80, easting: 160),
        PlannedPoint(name: "P10", northing: 140, easting: 150),
        PlannedPoint(name: "P11", northing: 176, easting: 30),
        PlannedPoint(name: "P12", northing: 168, easting: 188),
    ]

    private static let observations: [ObservedMark] = [
        ObservedMark(name: "P1", workID: "preview", solution: .fix, northing: 20.01, easting: 24.02),
        ObservedMark(name: "P3", workID: "preview", solution: .fix, northing: 70.02, easting: 49.99),
        ObservedMark(name: "P6", workID: "preview", solution: .float, northing: 120.04, easting: 40.03),
        ObservedMark(name: "P9", workID: "preview", solution: .fix, northing: 80.01, easting: 160.02),
    ]

    private static func seedReviews() {
        _ = store.review.receive(ReviewCandidate(obsID: "obs-preview-1", pointUUID: "pt-p3", pointName: "P3", roverNo: "R01",
                                                 solution: .fix, horizontalAccuracyMeters: 0.012, northing: 70.02, easting: 49.99, deltaMeters: 0.022))
        _ = store.review.receive(ReviewCandidate(obsID: "obs-preview-2", pointUUID: "pt-p6", pointName: "P6", roverNo: "R02",
                                                 solution: .float, horizontalAccuracyMeters: 0.18, northing: 120.04, easting: 40.03, deltaMeters: 0.05))
        _ = store.review.receive(ReviewCandidate(obsID: "obs-preview-3", pointUUID: "pt-p11", pointName: "P11", roverNo: "R03",
                                                 solution: .standalone, horizontalAccuracyMeters: 1.4, northing: 176.2, easting: 30.4, deltaMeters: 0.45))
    }

    private static let controlPoints: [ControlPoint] = [
        control("CP1", name: "基準点A", kind: "三角点", grade: "四等", northing: 40, easting: 60),
        control("CP2", name: "基準点B", kind: "水準点", grade: "二等", northing: 110, easting: 100),
    ]

    private static func control(_ id: String, name: String, kind: String, grade: String, northing: Double, easting: Double) -> ControlPoint {
        let geo = PlaneRectangular.inverse(northingMeters: northing, eastingMeters: easting, zone: 9)
        return ControlPoint(id: id, name: name, kind: kind, grade: grade,
                            latitudeDegrees: geo?.latitudeDegrees ?? 36, longitudeDegrees: geo?.longitudeDegrees ?? 139.833333,
                            heightMeters: 20, ellipsoidalHeightMeters: 56.4, heightKind: .ellipsoidal,
                            sourceNote: "合成の現場の見本。実在の基準点ではない。")
    }

    private static func seedControlRecords(_ store: AdvanceStore) {
        let now = CommandTowerPreviewGateway.clock.now()
        if let point = store.controls.points.first {
            let sample = GeodeticPosition(
                latitudeDegrees: point.latitudeDegrees, longitudeDegrees: point.longitudeDegrees,
                ellipsoidalHeightMeters: 56.41, horizontalAccuracyMeters: 0.015, verticalAccuracyMeters: 0.03,
                timestamp: now, stage: .rtk, fixQuality: .rtkFix, receiver: .rtk)
            store.controls.setSamples([BenchmarkSample(loggedAt: now, position: sample)], for: point.id)
        }
        let correction = ControlCorrection(
            pointID: "CP1", pointName: "基準点A",
            instrument: InstrumentState(receiver: .rtk, stage: .rtk, fixQuality: .rtkFix),
            acquiredAt: now.addingTimeInterval(-600),
            eastMeters: 0.04, northMeters: -0.02, verticalMeters: 0.01,
            horizontalScatterMeters: 0.01, verticalScatterMeters: 0.01, roundCount: 3, active: true)
        store.controls.setCorrectionStore(CorrectionStore(corrections: [correction]))
    }
}

/// プレビュー用の時計。灰色の「受信なし」を、実時間を 42 秒待たずに出す。
final class CommandTowerPreviewClock: AdvanceClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) { current = date }

    func now() -> Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock()
    }

    func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        advance(seconds)
    }
}

/// 合成の業務口。`preview.invalid` 以外には出さない。鍵も座標も仮。
final class CommandTowerPreviewGateway: URLProtocol {
    static let siteID = "PREVIEW"
    static var clock = CommandTowerPreviewClock(Date(timeIntervalSince1970: 1_767_000_000))

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "preview.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let (code, body) = Self.reply(method: method, path: path)
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        let response = HTTPURLResponse(url: request.url ?? URL(string: "https://preview.invalid/")!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func reply(method: String, path: String) -> (Int, [String: Any]) {
        switch (method, path) {
        case ("GET", "/v1/sites/\(siteID)/board"):
            return (200, board())
        case ("GET", "/v1/sites/\(siteID)/points"):
            return (200, points())
        case ("GET", "/v1/sites/\(siteID)/requests"):
            return (200, requests())
        case (_, "/v1/sites/\(siteID)/manifest"):
            return (404, ["error": "no_manifest"])
        default:
            return (200, ["ok": true])
        }
    }

    private static func board() -> [String: Any] {
        let live = iso(clock.now())
        return [
            "site_id": siteID,
            "site_no": "000000",
            "site_name": "画面確認用の現場",
            "crs": "JGD2011/9",
            "assign_version": 3,
            "rovers": [
                rover("R01", device: "dev-r01", fix: "FIX", planeN: 70, planeE: 50, heading: 28, hacc: 0.012, battery: 86,
                      source: "NTRIP", age: 1.2, ok: true, at: live, stale: false, assigned: 3, done: 2, adopted: 1),
                rover("R02", device: "dev-r02", fix: "FLOAT", planeN: 120, planeE: 40, heading: 160, hacc: 0.18, battery: 54,
                      source: "NTRIP", age: 14.0, ok: false, at: live, stale: false, assigned: 3, done: 1, adopted: 0),
                rover("R03", device: "dev-r03", fix: "単独", planeN: 30, planeE: 140, heading: 300, hacc: 1.4, battery: 41,
                      source: nil, age: nil, ok: false, at: live, stale: false, assigned: 2, done: 0, adopted: 0),
                rover("R04", device: "dev-r04", fix: "FIX", planeN: 80, planeE: 160, heading: 90, hacc: 0.02, battery: 22,
                      source: "BASE", age: 4.0, ok: true, at: "2026-01-01T00:00:00Z", stale: true, assigned: 1, done: 1, adopted: 0),
            ],
        ]
    }

    private static func rover(_ no: String, device: String, fix: String, planeN: Double, planeE: Double, heading: Double, hacc: Double, battery: Int, source: String?, age: Double?, ok: Bool, at: String, stale: Bool, assigned: Int, done: Int, adopted: Int) -> [String: Any] {
        let geo = PlaneRectangular.inverse(northingMeters: planeN, eastingMeters: planeE, zone: 9)
        let lat = geo?.latitudeDegrees ?? 36
        let lon = geo?.longitudeDegrees ?? 139.833333
        var status: [String: Any] = ["fix": fix, "lat": lat, "lon": lon, "heading": heading, "hacc": hacc, "battery": battery]
        var correction: [String: Any] = ["ok": ok]
        if let source { correction["source"] = source }
        if let age { correction["age_s"] = age }
        status["correction"] = correction
        return ["rover_no": no, "device_id": device, "stale": stale, "at": at, "assigned": assigned, "done": done, "adopted": adopted, "status": status]
    }

    private static func points() -> [String: Any] {
        let rows: [(String, String)] = [
            ("P1", "R01"), ("P2", "R01"), ("P3", "R01"),
            ("P4", "R02"), ("P5", "R02"), ("P6", "R02"),
            ("P7", "R03"), ("P8", "R03"),
            ("P9", "R04"),
        ]
        return [
            "assign_version": 3,
            "points": rows.map { row -> [String: Any] in
                var point: [String: Any] = ["pid": row.0, "name": row.0, "rover_no": row.1]
                if row.0 == "P1" {
                    point["last_label"] = ["name": "K6", "name2": "2号機"]
                } else if row.0 == "P2" {
                    point["last_label"] = NSNull()
                }
                return point
            },
        ]
    }

    private static func requests() -> [String: Any] {
        [
            "children": 4,
            "cap": 10,
            "requests": [
                ["rid": "req-a", "device_id": "dev-a", "name": "子機A", "at": "08:10"],
                ["rid": "req-b", "device_id": "dev-b", "name": "子機B", "at": "08:16"],
            ],
        ]
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
#endif

import Foundation
import SurveyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// デモの司令塔。仮サーバーだけを使い、本番の保存領域には書かない。
@MainActor
public final class CommandTowerDemoSession {
    public let server: CommandTowerDemoServer
    public private(set) var store: AdvanceStore
    private var seenObs: Set<String> = []

    public init(now: Date = Date()) {
        let server = CommandTowerDemoServer(now: now)
        self.server = server
        CommandTowerDemoGateway.server = server
        self.store = Self.makeStore()
        seedControls(store, now: now)
    }

    public func bootstrap() async {
        seenObs = []
        await store.open(siteID: CommandTowerDemoSite.siteID)
        await store.requests.refresh()
        ingest()
        store.show(.reviewQueue)
    }

    /// 届いた観測を採否と点の列へ入れる。画面の時計から呼ぶ。
    public func ingest() {
        for item in server.pendingObservations() {
            if seenObs.contains(item.candidate.obsID) { continue }
            seenObs.insert(item.candidate.obsID)
            server.markDelivered(item.candidate.obsID)
            var candidate = item.candidate
            if let pack = store.commander.pack {
                candidate.packVersion = pack.version
                candidate.packSHA256 = pack.sha256
            }
            _ = store.review.receive(candidate)
            store.points.add(ObservedMark(
                name: item.markName, workID: "demo", solution: item.solution,
                northing: item.northing, easting: item.easting, recordedAt: item.recordedAt
            ))
        }
    }

    public func reset() async {
        server.reset()
        CommandTowerDemoGateway.server = server
        store = Self.makeStore()
        seedControls(store, now: Date())
        await bootstrap()
    }

    private static func makeStore() -> AdvanceStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommandTowerDemoGateway.self]
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration)
        let client = GatewayClient(
            config: GatewayConfig(baseURL: URL(string: "https://\(CommandTowerDemoSite.host)")!, deviceID: "demo-pad", token: { "demo-token" }),
            session: session
        )
        client.surveyorToken = "demo-surveyor-session"
        let uiTest = ProcessInfo.processInfo.arguments.contains("-surveyUITest")
        let root = uiTest
            ? FileManager.default.temporaryDirectory.appendingPathComponent("artsx-demo-sketches-\(UUID().uuidString)", isDirectory: true)
            : nil
        let store = AdvanceStore(
            commander: Commander(client: client),
            surveyor: "demo-surveyor",
            plan: CommandTowerDemoSite.plan,
            observations: [
                ObservedMark(name: "P1", workID: "demo", solution: .fix,
                             northing: CommandTowerDemoSite.spot(named: "P1")?.northing,
                             easting: CommandTowerDemoSite.spot(named: "P1")?.easting),
            ],
            controlPoints: CommandTowerDemoSite.controlPoints,
            sketchBucket: .demo,
            sketchRoot: root
        )
        store.newPointObservationEnabled = true
        return store
    }

    private func seedControls(_ store: AdvanceStore, now: Date) {
        guard let point = store.controls.points.first else { return }
        let sample = GeodeticPosition(
            latitudeDegrees: point.latitudeDegrees, longitudeDegrees: point.longitudeDegrees,
            ellipsoidalHeightMeters: 126.41, horizontalAccuracyMeters: 0.015, verticalAccuracyMeters: 0.03,
            timestamp: now, stage: .rtk, fixQuality: .rtkFix, receiver: .rtk
        )
        store.controls.setSamples([BenchmarkSample(loggedAt: now, position: sample)], for: point.id)
        let correction = ControlCorrection(
            pointID: "CP1", pointName: "基準点A",
            instrument: InstrumentState(receiver: .rtk, stage: .rtk, fixQuality: .rtkFix),
            acquiredAt: now.addingTimeInterval(-600),
            eastMeters: 0.04, northMeters: -0.02, verticalMeters: 0.01,
            horizontalScatterMeters: 0.01, verticalScatterMeters: 0.01, roundCount: 3, active: true
        )
        store.controls.setCorrectionStore(CorrectionStore(corrections: [correction]))
    }
}

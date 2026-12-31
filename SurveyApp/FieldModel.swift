import Combine
import Foundation
import SurveyCore
#if canImport(UIKit)
import UIKit
#endif

struct CadPick: Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    /// 端点、点、交点、中心、線上。自由点は nil。
    var snapKind: String?
    var eastingMeters: Double?
    var northingMeters: Double?
    var zone: Int?
    /// 図面から拾った点。座標簿の点や自由点は false。
    var fromSheet = false
    var inBook = false

    init(
        name: String,
        latitude: Double,
        longitude: Double,
        snapKind: String? = nil,
        eastingMeters: Double? = nil,
        northingMeters: Double? = nil,
        zone: Int? = nil,
        fromSheet: Bool = false,
        inBook: Bool = false
    ) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.snapKind = snapKind
        self.eastingMeters = eastingMeters
        self.northingMeters = northingMeters
        self.zone = zone
        self.fromSheet = fromSheet
        self.inBook = inBook
    }
}

/// 図面の点を座標簿へ足すときの出どころ。測った点とは分ける。
enum DrawingBookOrigin {
    static let label = "図面から出した位置"
}

struct StakePlane: Equatable {
    var easting: Double
    var northing: Double
    var zone: Int
}

struct NamedStakePoint: Identifiable, Equatable {
    var id: String
    var name: String
    var latitude: Double
    var longitude: Double
    var distance: String
    var meters: Double = .greatestFiniteMagnitude
}

struct StakeoutLines: Equatable {
    var zone: String
    var name: String
    var distance: String
    var north: String
    var east: String
    var height: String
}

struct PrecisionReadout: Equatable {
    var close: CloseStakeout.Readout
    var xText: String
    var yText: String
    var zText: String
}

struct SealedIncidentRow: Identifiable, Equatable {
    var id: UUID
    var title: String
}

enum FieldTab: String, CaseIterable, Identifiable {
    case map
    case drawing
    case measure
    case export
    case seat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .map: return "地図"
        case .drawing: return "図面"
        case .measure: return "データ"
        case .export: return "出す"
        case .seat: return "オペ"
        }
    }

    var symbol: String {
        switch self {
        case .map: return "map"
        case .drawing: return "ruler"
        case .measure: return "tray.full"
        case .export: return "square.and.arrow.up"
        case .seat: return "steeringwheel"
        }
    }

    /// ベーシックのタブバー。図面とオペは出さない。
    static var bar: [FieldTab] {
        SurveyBuild.basicMode ? [.map, .measure, .export] : Array(allCases)
    }
}

/// 画面の状態。位置の更新はメインスレッドで Published に書く。
final class FieldModel: ObservableObject {
    @Published private(set) var reading: PositionReading
    @Published private(set) var viewport: MapViewport
    @Published var followUser: Bool
    /// 測設中は、現在地と目標が両方入る範囲に地図を固定する。
    @Published var stakeoutCamera = false
    @Published var tab: FieldTab
    @Published private(set) var isDownloading = false
    @Published private(set) var downloadMessage = "表示中の範囲を、圏外用に保存します。"
    @Published private(set) var savedAreaCount = 0
    @Published private(set) var offlineRevision = 0
    @Published private(set) var visibleControlPoints: [ControlPoint] = []
    @Published var selectedControlPointID: String?
    @Published var benchmarkDurationSeconds: TimeInterval = BenchmarkPlan.defaultDurationSeconds
    @Published private(set) var benchmark: BenchmarkRecorder?
    @Published private(set) var benchmarkStatistics: BenchmarkStatistics?
    @Published private(set) var benchmarkExportURL: URL?
    @Published private(set) var benchmarkMessage: String?
    @Published private(set) var controlPointNotice: String?
    @Published private(set) var workCatalog: WorkCatalog
    @Published private(set) var instrumentTrust: InstrumentTrust
    @Published private(set) var observations: FieldObservationLog
    @Published var showsWorkSettings = false
    @Published private(set) var captureMessage: String?
    /// 標高のデータを取っている間は true。
    @Published private(set) var fetchingHeights = false
    private var heightsAskedAt: Date?
    /// 測設を仮置きしたときの設計差。画面に残す。
    @Published private(set) var stakeResult: String?
    @Published var plannedRounds = 3
    @Published private(set) var rounds: [BenchmarkRound] = []
    @Published private(set) var comparison: CampaignComparison?
    @Published private(set) var campaignClosed = false
    @Published private(set) var correctionStore: CorrectionStore
    @Published var pointPrefix: String
    @Published private(set) var controlFix = ControlFixSession()
    @Published private(set) var stageTransition = StageTransition.ground
    @Published var bookQuery = CoordinateBookQuery()
    @Published var enclosingBook = false
    @Published private(set) var exportMessage: String?
    @Published private(set) var exportURL: URL?
    /// 出すの1段目。現場の下敷きに置いた図面。
    @Published private(set) var projectSheet: ProjectSheet?
    @Published private(set) var sheetMessage: String?
    @Published private(set) var sheetZoneChoices: [Int] = []
    @Published private(set) var bookNote: String?
    @Published private(set) var bookZoneChoices: [Int] = []
    @Published private(set) var canPlaceOnSite = false
    /// meta の EPSG か、選んだ系で地図に置ける図面。縮尺設定には進まない。
    @Published private(set) var sheetUsesCoordinates = false
    @Published private(set) var coordinateZoneChoices: [Int] = []
    @Published var coordinateMessage: String?
    @Published var showDrawing = true
    @Published var showMapTiles = true
    /// 人が「この位置で使う」と決めた図面だけ。決める前の線は載せない。
    @Published var zumenMapPaths: [GeographicPath] = []
    @Published var zumenMapRevision = 0
    @Published var childMapPaths: [GeographicPath] = []
    @Published var kuiMapPaths: [GeographicPath] = []
    @Published var cadPick: CadPick?
    /// スナップした目標の平面直角。測設はこのメートルを使い、経緯度へは戻さない。
    private var stakePlane: StakePlane?
    @Published var cadStaking = false
    /// 目標まで 1.0 m 未満で精密画面。1.5 m を超えるまで戻さない。
    @Published private(set) var precisionStakeout = false
    private var zoneIsExplicit = false
    /// 図面フィクスチャを地図へ重ねた結果。`-surveyUITestDrawings` のときだけ書く。
    @Published var uiTestDrawingStatus: String?
    private var uiTestDrawingStep = 0
    private var heldSidecarData: Data?
    private var trustedZone: Int?
    private var trustedZoneSource: ZoneSource?
    /// 最初の位置から仮に当てた国。日本のときは nil。
    @Published private(set) var crsSuggestion: CrsCountryHit?
    private var crsSuggestedProject: String?
    private var sheetZoneCandidate: Int?
    private var sheetZoneSource: ZoneSource?
    var sheetZonePending: Bool { pendingSheet?.declaredZone != nil && drawing.zoneConflict != nil }
    private var pendingSheet: PendingDrawingSheet?
    private var pendingBook: (data: Data, filename: String)?

    private struct PendingDrawingSheet {
        var data: Data
        var fileName: String
        var document: DrawingDocument
        var kind: String
        var axis: DrawingAxis
        var books: [(Data, String)]
        var declaredZone: Int?
        var declaredSource: ZoneSource?
    }
    @Published var scaleMessage: String?
    @Published var localizeMessage: String?
    @Published var cadMessage: String?
    struct LocalizeDraft: Identifiable, Equatable {
        var id = UUID()
        var name: String
        var designEast: Double
        var designNorth: Double
        var measuredEast: Double
        var measuredNorth: Double
    }
    @Published var localizeDrafts: [LocalizeDraft] = []
    @Published var siteLocalization: Similarity2D?
    @Published var instrument = SiteInstrument()
    @Published var instrumentMessage: String?
    @Published var tiltDegrees: Double?
    @Published var tiltMeanDegrees: Double?
    @Published var tiltMaxDegrees: Double?
    @Published var deviceTiltLive = false
    @Published var receiverPitchDegrees: Double?
    @Published var receiverRollDegrees: Double?
    private var receiverTiltSamples: [BubbleLevel.Sample] = []
    private var measureStartedAt: TimeInterval?
    @Published var laserReadingMeters: Double?
    @Published var laserLamp: ViDocCommandPlan.Lamp = .off
    @Published var rawCaptureEnabled = true
    @Published var rawCaptureStatus = "停止"
    private var rawObservationID: UUID?
    private let rawCaptureKey = "arts.raw-capture"
    @Published var ppkStatus = "停止"
    @Published var ppkShare: URL?
    private var ppkBase: URL?
    private var tiltWindow: [(TimeInterval, Double)] = []
    @Published var receiverFirmware: String?
    @Published var operation = OperationDesk.load()
    @Published var showsToolOrder = false
    @Published var stature = StatureProfile.load()
    @Published var showsStature = false
    @Published var asksStature = false
    @Published var showsCrosshair = false
    @Published var showsBatter = false
    @Published var showsPace = false
    @Published var showsARStakeout = false
    @Published var basicTarget: CoordinateBookEntry?
    @Published private(set) var basicRevision = 0
    @Published var pace = PaceProfile.load()
    @Published var stakeoutUnit = StakeoutPacePreference.load()
    @Published var stakeoutSpeechStyle = StakeoutSpeechPreference.load()
    @Published var stakeoutSpeechMode = ARGuidanceMode.augmented
    @Published var arHandoff = ARHandoffPreference.load()
    @Published private(set) var walkMode: WalkMode = .gnss
    @Published private(set) var bridgeFix: WalkFix?
    @Published private(set) var bridgeNotice: String?
    @Published private(set) var calibrating = false
    @Published private(set) var calibrationSteps = 0
    @Published private(set) var pacing = false
    @Published private(set) var measureSteps = 0
    @Published private(set) var paceFix: WalkFix?
    @Published var batter = BatterSettings.load()
    @Published var poleHeight = PoleHeight.load()
    @Published var tiltZero = TiltZero.load()
    @Published private(set) var crosshairTilt: Double?
    @Published private(set) var sightTiltRadians: Double?
    @Published private(set) var measuredEyeDistance: Double?
    let deviceMachine = DeviceIdentity.machine
    private var sightInForeground = false
    private let tiltUI = UIThrottle()
    private let distanceUI = UIThrottle()
    private let crosshairUI = UIThrottle()
    private let readingUI = UIThrottle()
    private var pendingReading: PositionReading?
    private var announcedEyeLevel = false
    private var epochWatch = EpochWatch()
    /// 準拠モードで FIX が必要な秒数に満ちるまでの拍子（ピッ…ポーン）。
    private var observationBeat = ObservationBeat(requiredSeconds: PrecisionGate.minimumFixSeconds)

    let tiles: TileStore
    let packDirectory: URL
    let siteDirectory: URL
    let drawing: DrawingSession
    let nearby: NearbyLink
    let radio: RadioController
    let crew: CrewController
    let incidents = IncidentSession()
    let fall = FallMonitor()
    let fallRelay = FallRelay(reachable: false)
    let sosRelay = SOSRelay(reachable: false)
    let aidRelay = AidRelay(reachable: false)
    let disasterRelay = DisasterRelay(reachable: false)
    var bucketDesk = BucketDesk(selfID: "")
    var disasterPeersDesk = DisasterPeers()
    var lastDisasterShare: Date?
    var lastDisasterRelay: Date?
    var lastPassageSample: PassageSample?
    var disasterPeersNearby = 0
    var disasterUplink = DisasterUplink()
    var disasterLoadedProject: String?
    #if canImport(Network)
    var disasterPath: DisasterPathMonitor?
    #endif
    @Published var disasterMode = false
    @Published var batterySaver = false
    @Published var disasterSites: [DisasterSite] = []
    @Published var disasterSegments: [PassageSegment] = []
    @Published var disasterPeers: [DisasterPosition] = []
    @Published var disasterTexts: [DisasterText] = []
    @Published var disasterPending = 0
    @Published var disasterMessage: String?
    @Published var showsDisaster = false
    @Published var meshBattery: Int?
    @Published var meshCharging = false
    @Published var meshPresence: MeshDuty.Presence = .active
    @Published private(set) var firstEpisode: FirstEpisode?
    @Published private(set) var firstView: FirstView?
    @Published private(set) var aidArrows: [AidArrow] = []
    @Published var showsReadout119 = false
    @Published private(set) var sosActive = false
    @Published private(set) var sosPointer: SOSPointer?
    @Published private(set) var sosHelpers = ""
    @Published var showsEmergencySOS = false
    @Published private(set) var incidentOpen = false
    @Published private(set) var incidentNote: String?
    @Published private(set) var incidentRecordingMemo = false
    @Published var showsIncidentStats = false
    @Published var showIncidentHeat = false
    @Published var anonymizeStats = IncidentStats.anonymizeByDefault
    /// 休憩の一時停止。この画面だけ。project.json には残さない。
    @Published var sharePaused = false
    @Published private(set) var locationShare: ShareState = .unset
    @Published private(set) var shareViewers: [ShareViewer] = []
    @Published var showsPrivacy = false
    @Published private(set) var privacyMessage: String?
    @Published var extras: ExtraSwitches
    @Published var showsExtras = false
    #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
    @Published var showsRTK = false
    #endif
    @Published private(set) var gnssState: GNSSLinkState = .idle
    @Published private(set) var gnssChoices: [GNSSChoice] = []
    @Published private(set) var observationCount = 0
    @Published private(set) var incidentStatRows: [IncidentStatRow] = []
    @Published private(set) var sealedIncidents: [SealedIncidentRow] = []
    @Published private(set) var incidentHeat: [IncidentHeatCell] = []
    @Published private(set) var statMessage: String?
    private let statsRelay = IncidentStatsRelayStub(reachable: false)
    private var incidentTimer: Timer?
    private var restoredIncidentProject: String?
    private(set) var controlPoints: [ControlPoint]
    /// 起動時の公式基準点。現場を選んでいないときだけ地図に出す。
    private var catalogPoints: [ControlPoint] = []
    /// 起動時に読んだ共有の基準点。現場を外したときに戻す。
    private var launchCatalogPoints: [ControlPoint] = []
    /// この現場の座標簿。距離では落とさず、再起動後も地図に戻す。
    @Published private(set) var projectMarks: [ControlPoint] = []
    private var stagedOwner: [UUID: String] = [:]
    private var sceneFrame: (latitude: Double, longitude: Double)?
    let journal: FieldJournal
    let gnss: GNSSLink
    let gnssAvailable: Bool
    private var prefixStore: PointPrefixStore
    private var sequenceStore: PointSequenceStore
    @Published var deviceName: String
    private var lastFixSave = Date.distantPast
    private let source: any PositionSource
    #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
    var rtkSession: RTKPositionSession? { source as? RTKPositionSession }
    #endif
    var receiverModel: ReceiverModel {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        return rtkSession?.receiverModel ?? ReceiverCatalog.viDoc
        #else
        return ReceiverCatalog.viDoc
        #endif
    }
    /// 「R10の傾き補正を使っていますか」の板。
    @Published var showsR10Tilt = false
    /// 答えた時の見立てと、使っているか。つなぎ直すか見立てが変わると使わない。端末には残さない。
    private var tiltAnswer: (R10Tilt, Bool)?
    private var lastR10Tilt: R10Tilt?
    private var tiltBroke = false
    private var r10Waiting: (() -> Void)?

    /// 今の位置に添えてある見立て。R10 でなければ nil。
    var r10Tilt: R10Tilt? {
        guard reading.position?.receiver == .rtk else { return nil }
        return reading.r10Tilt
    }
    /// 傾き補正を使っているか。効いていないと読める時は聞かずに false。まだ答えていなければ nil。
    var r10TiltUsed: Bool? {
        guard let now = r10Tilt else { return nil }
        if now.state == .off { return false }
        guard let answer = tiltAnswer, answer.0 == now else { return nil }
        return answer.1
    }
    private var r10TiltOpen: Bool { r10Tilt != nil && r10TiltUsed == nil }
    var r10TiltLine: String? { R10Height.line(tilt: r10Tilt, used: r10TiltUsed) }
    private var camera: MapCameraFollow
    private var readTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private var benchmarkTask: Task<Void, Never>?
    /// 地図タップのスナップ。新しいタップが来たら、古い結果は捨てる。
    private var mapSnapTask: Task<Void, Never>?
    private var mapSnapGeneration = 0
    private var visibleBounds: GeoBounds?
    private var visibleZoom: Int?
    private var campaignPoint: ControlPoint?
    private var sosDesk = SOSDesk()
    private var sosIncoming: SOSBeacon?
    private var firstDesk = FirstDesk()
    private var firstIncidentID: UUID?
    private var lastIncidentID: UUID?
    private var spokenFirst = ""
    private var cancellables: Set<AnyCancellable> = []
    private let paceSession = PaceSession()
    private var measureBridge: WalkBridge?
    private var deadReckon: WalkBridge?
    private var bridgeSteps = 0
    private let paceVision = UUID()
    private var paceVisionOn = false
    private var measureSeenX: Double?
    private var measureSeenZ: Double?
    private var bridgeSeenX: Double?
    private var bridgeSeenZ: Double?
    private var paceYaw: Double?

    init(
        source: any PositionSource,
        tiles: TileStore,
        packDirectory: URL,
        controlPoints: [ControlPoint] = [],
        controlPointNotice: String? = nil,
        siteDirectory: URL
    ) {
        self.source = source
        self.tiles = tiles
        self.packDirectory = packDirectory
        self.siteDirectory = siteDirectory
        self.controlPoints = controlPoints
        self.catalogPoints = controlPoints
        self.launchCatalogPoints = controlPoints
        self.controlPointNotice = controlPointNotice
        self.workCatalog = WorkCatalog.load(from: siteDirectory)
        self.instrumentTrust = InstrumentTrust.load(from: siteDirectory)
        let journal = FieldJournal(directory: siteDirectory)
        journal.importLegacyIfNeeded()
        self.journal = journal
        self.observations = FieldObservationLog(observations: journal.recent())
        self.observationCount = journal.count()
        let gnssBox = GNSSRadioBox.make()
        self.gnss = gnssBox.link
        self.gnssAvailable = gnssBox.available
        self.correctionStore = CorrectionStore.load(from: siteDirectory)
        let prefixes = PointPrefixStore.load(from: siteDirectory)
        self.prefixStore = prefixes
        self.sequenceStore = PointSequenceStore.load(from: siteDirectory)
        self.deviceName = DeviceNameStore.resolved(stored: DeviceNameStore.load(from: siteDirectory), machine: DeviceIdentity.machine)
        self.pointPrefix = prefixes.prefix(for: prefixes.activeKey)
        self.drawing = DrawingSession(projectsRoot: siteDirectory.appendingPathComponent("プロジェクト", isDirectory: true))
        self.extras = ExtraSwitchStore.load(from: siteDirectory)
        let nearby = NearbyLink()
        self.nearby = nearby
        self.radio = RadioController(nearby: nearby)
        self.crew = CrewController(nearby: nearby)
        self.reading = .waiting
        self.camera = MapCameraFollow()
        self.viewport = MapViewportPolicy.japanOverview
        self.followUser = true
        self.tab = .map
        drawing.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        drawing.$project
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reloadZumenOverlay()
            }
            .store(in: &cancellables)
        radio.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        crew.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        crew.onAlarm = { [weak self] _ in
            self?.recordIncident(trigger: .alarm) ?? false
        }
        crew.onHiyari = { [weak self] in
            self?.recordIncident(trigger: .manual)
        }
        crew.onWatchFall = { [weak self] kind, date, immediate in
            self?.fall.noteExternal(kind: kind, detectedAt: date, now: Date(), immediate: immediate)
        }
        crew.onWatchFallCancel = { [weak self] in
            self?.fall.cancel()
        }
        crew.onSOS = { [weak self] in
            self?.startSOS()
        }
        crew.onSOSStop = { [weak self] in
            self?.stopSOS()
        }
        fall.onAwaiting = { [weak self] kind, date in
            self?.crew.askWatchFall(kind: kind, at: date)
        }
        fall.onConfirmed = { [weak self] kind in
            self?.broadcastFall(kind)
        }
        fall.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        radio.spacePoint = { [weak self] in
            guard let pointer = self?.talkPointer, pointer.known, let degrees = pointer.relativeDegrees else { return nil }
            return TalkDirection.space(relativeDegrees: degrees, distanceMeters: pointer.distanceMeters ?? 0)
        }
        HiyariHook.fire = { [weak self] in
            self?.recordIncident(trigger: .manual)
        }
        drawing.onProjectCommitted = { [weak self] in
            self?.rememberSession()
            self?.adoptSavedZone()
            self?.refreshInstrument()
            self?.reloadProjectMarks()
            self?.reloadSiteCatalog()
            self?.adoptSiteNaming()
            self?.selectedControlPointID = nil
            self?.basicTarget = nil
        }
        $tab.dropFirst().sink { [weak self] _ in
            self?.rememberSession()
        }.store(in: &cancellables)
        let saved = journal.session()
        if let tab = FieldTab(rawValue: saved.tab) {
            self.tab = tab
        }
        if SurveyBuild.basicMode, !FieldTab.bar.contains(self.tab) {
            self.tab = .map
        }
        if SurveyBuild.basicMode, pointPrefix.isEmpty {
            pointPrefix = "T"
        }
        if let workID = saved.workID, workCatalog.works.contains(where: { $0.id == workID }) {
            workCatalog = workCatalog.selecting(workID)
        }
        controlFix = saved.controlFix
        if let name = saved.projectName, let project = drawing.projects.first(where: { $0.name == name }) {
            drawing.select(project)
            reloadZumenOverlay()
        }
        adoptSiteNaming()
        gnss.onState = { [weak self] state in
            self?.gnssState = state
        }
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        rtkSession?.onDeviceTilt = { [weak self] degrees in
            self?.noteTilt(degrees, fromDevice: true)
        }
        rtkSession?.onDeviceAttitude = { [weak self] pitch, roll in
            self?.receiverPitchDegrees = pitch
            self?.receiverRollDegrees = roll
        }
        rtkSession?.onReceiverChange = { [weak self] in
            self?.receiverFirmware = nil
            self?.dropLaserHeightIfUnsupported()
            self?.applyReceiverAntennaHeight()
            self?.objectWillChange.send()
        }
        rtkSession?.onLaserDistance = { [weak self] meters in
            self?.instrument.laserMeters = meters
            self?.instrument.antennaMethod = "laser"
            self?.laserReadingMeters = meters
            self?.instrumentMessage = String(format: "下レーザー %.3f m", meters)
        }
        rtkSession?.onLaserFailed = { [weak self] in
            self?.instrumentMessage = "測れず"
        }
        rtkSession?.onLaserLamp = { [weak self] lamp in
            self?.laserLamp = lamp
        }
        rtkSession?.onLaserNeedAim = { [weak self] in
            self?.instrumentMessage = "先に点灯してください。"
        }
        if UserDefaults.standard.object(forKey: rawCaptureKey) == nil {
            rawCaptureEnabled = true
        } else {
            rawCaptureEnabled = UserDefaults.standard.bool(forKey: rawCaptureKey)
        }
        rtkSession?.onRawStatus = { [weak self] text in
            self?.rawCaptureStatus = text
        }
        rtkSession?.onRawFinished = { [weak self] unverified in
            self?.noteRawRestore(unverified: unverified)
        }
        #endif
        gnss.onDiscover = { [weak self] choice in
            DispatchQueue.main.async {
                guard let self else { return }
                if !self.gnssChoices.contains(where: { $0.id == choice.id }) {
                    self.gnssChoices.append(choice)
                }
            }
        }
        paceSession.onSteps = { [weak self] slot, count in
            self?.ingestSteps(slot, count)
        }
        loadStagedOwners()
    }

    func cancelFall() {
        if fall.cancel() {
            crew.clearWatchFall()
        }
    }

    func toggleSOS() {
        if sosDesk.session.active {
            stopSOS()
        } else {
            startSOS()
        }
    }

    func startSOS() {
        guard extras.sos else { return }
        guard drawing.project != nil else {
            incidentNote = "先にプロジェクトを作ってください。"
            return
        }
        guard !sosDesk.session.active else { return }
        guard sosDesk.begin(at: Date()) != nil else { return }
        sosActive = true
        SOSSound.arm()
        crew.tellWatchSOS(live: true)
        let previousIncident = lastIncidentID
        refreshSOS(now: Date())
        beginFirst(trigger: .sos, incidentID: lastIncidentID != previousIncident ? lastIncidentID : nil)
    }

    func stopSOS() {
        guard sosDesk.session.active, let project = drawing.project else { return }
        let position = navigationReading.position
        let plottable = position?.isPlottable == true
        guard let beacon = sosDesk.end(
            deviceID: crew.deviceID,
            name: crew.displayName,
            channelID: project.id,
            latitude: plottable ? position?.latitudeDegrees : nil,
            longitude: plottable ? position?.longitudeDegrees : nil,
            at: Date()
        ) else { return }
        sendSOS(SOSPacket(beacon: beacon))
        sosActive = false
        crew.tellWatchSOS(live: false)
        incidentNote = "SOSを止めました"
    }

    func refreshSOS(now: Date = Date()) {
        sosRelay.isReachable = radio.relayReachable
        sosRelay.flush()
        guard sosDesk.session.active, let project = drawing.project else { return }
        let position = navigationReading.position
        let plottable = position?.isPlottable == true
        guard let beacon = sosDesk.beacon(
            deviceID: crew.deviceID,
            name: crew.displayName,
            channelID: project.id,
            latitude: plottable ? position?.latitudeDegrees : nil,
            longitude: plottable ? position?.longitudeDegrees : nil,
            at: now
        ) else { return }
        sendSOS(SOSPacket(beacon: beacon))
        if !sosDesk.session.incidentOpened {
            if recordIncident(trigger: .sos, workKind: "SOS", workName: "SOS") {
                sosDesk.markIncidentOpened()
            }
        }
    }

    func respondSOS() {
        guard let beacon = sosIncoming else { return }
        let reply = sosDesk.reply(
            to: beacon,
            fromDeviceID: crew.deviceID,
            fromName: crew.displayName,
            at: Date()
        )
        sendSOS(SOSPacket(reply: reply))
        incidentNote = "向かう、と返しました"
    }

    func ingestSOS(_ packet: SOSPacket, arrived: SOSPath) {
        guard extras.sos else { return }
        if let beacon = packet.beacon {
            guard beacon.channelID == drawing.project?.id, beacon.deviceID != crew.deviceID else { return }
            let position = navigationReading.position
            let plottable = position?.isPlottable == true
            let heard = sosDesk.hear(
                beacon,
                selfLatitude: plottable ? position?.latitudeDegrees : nil,
                selfLongitude: plottable ? position?.longitudeDegrees : nil,
                courseDegrees: position?.courseDegrees,
                headingDegrees: position?.headingDegrees,
                facing: tab == .seat ? .machine : .own,
                now: Date()
            )
            if heard.beacon.active {
                sosPointer = heard.pointer
                sosIncoming = heard.beacon
            } else if sosIncoming?.id == heard.beacon.id {
                sosPointer = nil
                sosIncoming = nil
            }
            if heard.speak {
                crew.rememberFallSpeech(heard.pointer.text, at: Date())
                CrewVoice.say(heard.pointer.text)
                SOSSound.ring(heard.pointer.text)
                crew.alertSOS(heard.pointer.text)
            }
            if sosDesk.shouldForward(beacon, arrived: arrived, relayReachable: radio.relayReachable) {
                sosRelay.isReachable = true
                sosRelay.submit(SOSPacket(beacon: beacon))
            }
        }
        if let reply = packet.reply,
           sosDesk.hearReply(reply, selfDeviceID: crew.deviceID, beaconID: sosDesk.session.beaconID) {
            sosHelpers = sosDesk.helperLine
            CrewVoice.say(sosDesk.helperLine)
        }
    }

    private func sendSOS(_ packet: SOSPacket) {
        switch SOSPath.choose(relayReachable: radio.relayReachable) {
        case .relay:
            sosRelay.isReachable = true
            sosRelay.submit(packet)
        case .nearby:
            nearby.send(packet)
        }
        relayDisasterSOS(packet)
    }

    func acceptNearestDuty() {
        guard let episode = firstDesk.acceptNearest(deviceID: crew.deviceID, at: Date()) else { return }
        commitFirst(episode)
    }

    func assignGreeter(id: String, name: String) {
        guard let episode = firstDesk.assignGreeter(id: id, name: name, at: Date()) else { return }
        commitFirst(episode)
    }

    func acceptGreeterDuty() {
        guard let episode = firstDesk.acceptGreeter(deviceID: crew.deviceID, at: Date()) else { return }
        commitFirst(episode)
    }

    func takeGreeterDuty() {
        assignGreeter(id: crew.deviceID, name: crew.displayName)
        acceptGreeterDuty()
    }

    func setAidCheck(_ item: AidCheck, answer: Bool) {
        guard let episode = firstDesk.setCheck(item, answer: answer, at: Date()) else { return }
        commitFirst(episode)
    }

    func openReadout119() {
        showsReadout119 = true
        if let episode = firstDesk.noteReadout(at: Date()) {
            commitFirst(episode)
        }
        CrewVoice.say(readoutSpeech())
    }

    func noteCall119() {
        if let episode = firstDesk.noteCall(at: Date()) {
            commitFirst(episode)
        }
    }

    func endFirst() {
        guard let episode = firstDesk.end(at: Date()) else { return }
        commitFirst(episode)
    }

    func saveSiteAid(_ aid: SiteAid) {
        drawing.setSiteAid(aid)
        refreshAidArrows()
    }

    func addAidPoint(_ kind: AidPointKind) {
        guard let position = workingReading.position, position.isPlottable else {
            incidentNote = "位置が無いので置けません。"
            return
        }
        var aid = drawing.project?.siteAid ?? .empty
        aid.points.append(AidPoint(
            kind: kind,
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees
        ))
        saveSiteAid(aid)
        incidentNote = "\(kind.label)をここに置きました"
    }

    func removeAidPoint(_ id: String) {
        var aid = drawing.project?.siteAid ?? .empty
        aid.points.removeAll { $0.id == id }
        saveSiteAid(aid)
    }

    func addAidContact(name: String, phone: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty || !trimmedPhone.isEmpty else { return }
        var aid = drawing.project?.siteAid ?? .empty
        aid.contacts.append(AidContact(name: trimmedName, phone: trimmedPhone))
        saveSiteAid(aid)
    }

    func removeAidContact(_ id: String) {
        var aid = drawing.project?.siteAid ?? .empty
        aid.contacts.removeAll { $0.id == id }
        saveSiteAid(aid)
    }

    private func beginFirst(trigger: IncidentTrigger, incidentID: UUID?) {
        guard extras.firstResponse else { return }
        guard let project = drawing.project else { return }
        guard let position = workingReading.position, position.isPlottable else { return }
        let peers = crew.peers.map {
            FirstPeer(
                id: $0.id,
                name: $0.name,
                latitudeDegrees: $0.latitudeDegrees,
                longitudeDegrees: $0.longitudeDegrees,
                sentAt: $0.sentAt,
                courseDegrees: $0.courseDegrees,
                headingDegrees: $0.headingDegrees
            )
        }
        guard let episode = firstDesk.begin(
            trigger: trigger,
            victimID: crew.deviceID,
            victimName: crew.displayName,
            latitude: position.latitudeDegrees,
            longitude: position.longitudeDegrees,
            channelID: project.id,
            peers: peers,
            at: Date()
        ) else { return }
        firstIncidentID = incidentID
        commitFirst(episode)
    }

    private func commitFirst(_ episode: FirstEpisode) {
        publishFirst(speak: true)
        sendAid(AidPacket(episode: episode))
        recordAidStamps(episode.stamps)
    }

    private func publishFirst(speak: Bool) {
        let episode = firstDesk.episode
        firstEpisode = episode
        refreshAidArrows()
        guard let episode, episode.active else {
            firstView = nil
            spokenFirst = ""
            return
        }
        let position = workingReading.position
        let plottable = position?.isPlottable == true
        let view = FirstCall.view(
            episode: episode,
            selfID: crew.deviceID,
            selfLatitude: plottable ? position?.latitudeDegrees : nil,
            selfLongitude: plottable ? position?.longitudeDegrees : nil,
            courseDegrees: position?.courseDegrees,
            headingDegrees: position?.headingDegrees,
            facing: tab == .seat ? .machine : .own
        )
        firstView = view
        let line = view.nearestOpen || view.greeterOpen ? view.headline : view.progress
        if speak, line != spokenFirst {
            spokenFirst = line
            CrewVoice.say(line)
        }
    }

    private func refreshAidArrows() {
        let position = workingReading.position
        let plottable = position?.isPlottable == true
        aidArrows = FirstCall.arrows(
            points: drawing.project?.siteAid?.points ?? [],
            selfLatitude: plottable ? position?.latitudeDegrees : nil,
            selfLongitude: plottable ? position?.longitudeDegrees : nil,
            courseDegrees: position?.courseDegrees,
            headingDegrees: position?.headingDegrees,
            facing: tab == .seat ? .machine : .own
        )
    }

    private func recordAidStamps(_ stamps: [AidStamp]) {
        guard firstDesk.originated, let id = firstIncidentID, let project = drawing.project else { return }
        for stamp in stamps {
            try? incidents.noteAid(stamp, incidentID: id, projectName: project.name, at: drawing.projectsRoot)
        }
    }

    private func readoutSpeech() -> String {
        let site = drawing.project?.siteAid ?? .empty
        let position = workingReading.position
        let plottable = position?.isPlottable == true
        return Readout119.speech(
            site: site,
            latitude: plottable ? position?.latitudeDegrees : nil,
            longitude: plottable ? position?.longitudeDegrees : nil
        )
    }

    func ingestAid(_ packet: AidPacket, arrived: SOSPath) {
        guard extras.firstResponse else { return }
        guard packet.episode.channelID == drawing.project?.id else { return }
        let before = firstDesk.episode?.stamps ?? []
        guard firstDesk.hear(packet.episode) else { return }
        if firstDesk.originated {
            let known = Set(before.map { "\($0.at.timeIntervalSince1970)|\($0.text)" })
            let fresh = packet.episode.stamps.filter { !known.contains("\($0.at.timeIntervalSince1970)|\($0.text)") }
            recordAidStamps(fresh)
        }
        publishFirst(speak: true)
        if firstDesk.shouldForward(packet.episode, arrived: arrived, relayReachable: radio.relayReachable) {
            aidRelay.isReachable = true
            aidRelay.submit(packet)
        }
    }

    private func sendAid(_ packet: AidPacket) {
        switch SOSPath.choose(relayReachable: radio.relayReachable) {
        case .relay:
            aidRelay.isReachable = true
            aidRelay.submit(packet)
        case .nearby:
            nearby.send(packet)
        }
    }

    private func sosNotice(_ trigger: IncidentTrigger) -> String {
        switch trigger {
        case .fall:
            return "\(SafetyNotice.text) \(FallCall.disclaimer)"
        case .sos:
            return SOSCall.disclaimer
        case .alarm, .manual:
            return SafetyNotice.text
        }
    }

    func beginRadio() {
        guard extras.pushToTalk else { return }
        let project = drawing.project
        let channel = RadioChannel.project(id: project?.id ?? "local", name: project?.name ?? "未選択")
        let position = workingReading.position
        let text = drawing.operatorGuide(at: position)?.line ?? ""
        let stamp = RadioStationStamp(
            text: text,
            latitudeDegrees: position?.latitudeDegrees,
            longitudeDegrees: position?.longitudeDegrees
        )
        radio.begin(channel: channel, station: stamp)
    }

    func endRadio() {
        radio.end(projectName: drawing.project?.name, root: drawing.projectsRoot)
    }

    func toggleHail() {
        if radio.phase == .transmitting {
            endRadio()
        } else {
            beginRadio()
        }
    }

    @discardableResult
    func setExtra(_ key: WritableKeyPath<ExtraSwitches, Bool>, _ on: Bool) {
        var next = extras
        next[keyPath: key] = on
        extras = next
        try? ExtraSwitchStore.save(next, to: siteDirectory)
        applyExtraSwitches()
    }

    func applyExtraSwitches() {
        fall.setEnabled(extras.fall)
        if !extras.disaster {
            disasterMode = false
            batterySaver = false
        }
        if !extras.sos, sosActive {
            stopSOS()
        }
        if !extras.pushToTalk, radio.phase == .transmitting {
            endRadio()
        }
        applyShareGate()
    }

    func recordIncident(trigger: IncidentTrigger, workKind: String? = nil, workName: String? = nil) -> Bool {
        switch trigger {
        case .alarm, .manual:
            guard extras.proximity else { return false }
        case .fall:
            guard extras.fall else { return false }
        case .sos:
            guard extras.sos else { return false }
        }
        guard let project = drawing.project else {
            incidentNote = "先にプロジェクトを作ってください。"
            return false
        }
        guard let position = workingReading.position, position.isPlottable else {
            incidentNote = "位置が無いので記録できません。"
            return false
        }
        let now = Date()
        let radius: Double
        if crew.role == .machine {
            radius = drawing.machineRadiusMeters
        } else {
            radius = crew.peers.first { $0.role == .machine }?.workRadiusMeters ?? drawing.machineRadiusMeters
        }
        let opening = IncidentOpening(
            projectID: project.id,
            projectName: project.name,
            occurredAt: now,
            trigger: trigger,
            parties: IncidentParties.assemble(
                selfID: crew.deviceID,
                selfName: crew.displayName,
                selfRole: crew.role,
                selfLatitude: position.latitudeDegrees,
                selfLongitude: position.longitudeDegrees,
                selfAccuracy: position.horizontalAccuracyMeters,
                selfCourse: position.courseDegrees,
                selfHeading: position.headingDegrees,
                selfRadius: drawing.machineRadiusMeters,
                others: crew.peers,
                distances: crew.distances(),
                stationLine: drawing.stationLine
            ),
            machineRadiusMeters: radius,
            work: IncidentWork(
                kind: workKind ?? drawing.activeRecordKind ?? workCatalog.selected.shortTitle,
                name: workName ?? drawing.activeRecordName ?? workCatalog.selected.title
            ),
            accuracyMeters: position.horizontalAccuracyMeters,
            stageLabel: "段階\(position.stage.rawValue)",
            solutionLabel: position.solutionLabel,
            speeches: crew.recentSpeeches().filter { abs($0.at.timeIntervalSince(now)) <= IncidentBook.beforeSeconds },
            radio: radioClips(around: now),
            strokes: incidentStrokes(around: position),
            notice: sosNotice(trigger),
            weather: drawing.weatherLabel.isEmpty ? nil : drawing.weatherLabel,
            address: siteAddress
        )
        do {
            let id = try incidents.open(opening, projectName: project.name, at: drawing.projectsRoot)
            incidentOpen = incidents.latestID != nil
            if id == opening.id {
                lastIncidentID = id
                switch trigger {
                case .alarm:
                    incidentNote = "接近警報を記録しています"
                case .manual:
                    incidentNote = "ヒヤリを記録しています"
                case .fall:
                    incidentNote = "\(opening.work.kind)を記録しています"
                case .sos:
                    incidentNote = "SOSを記録しています"
                }
            }
            return true
        } catch {
            incidentNote = "記録を作れませんでした。"
            return false
        }
    }

    func broadcastFall(_ kind: FallKind) {
        let now = Date()
        guard let project = drawing.project else {
            incidentNote = "プロジェクトが無いので、\(kind.label)は知らせていません。"
            return
        }
        guard let position = workingReading.position, position.isPlottable else {
            incidentNote = "位置が無いので、\(kind.label)は知らせていません。"
            return
        }
        let notice = FallNotice(
            at: now,
            deviceID: crew.deviceID,
            name: crew.displayName,
            kind: kind,
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            channelID: project.id
        )
        nearby.send(notice)
        fallRelay.isReachable = radio.relayReachable
        let delivery = fallRelay.submit(notice)
        crew.rememberFallSpeech("\(kind.label)を知らせました", at: now)
        crew.noteWatchFallSent("\(kind.label)を近くに知らせました")
        let previousIncident = lastIncidentID
        let recorded = recordIncident(trigger: .fall, workKind: kind.label, workName: "転倒検知")
        beginFirst(trigger: .fall, incidentID: lastIncidentID != previousIncident ? lastIncidentID : nil)
        if recorded {
            incidentNote = delivery == .sent
                ? "\(kind.label)を記録し、P510へ渡しました"
                : "\(kind.label)を記録しました。P510にはまだ渡していません"
        }
    }

    func attachIncidentPhoto(_ data: Data) {
        guard let project = drawing.project else { return }
        do {
            try incidents.attachPhoto(data, projectName: project.name, at: drawing.projectsRoot)
            incidentNote = "写真を添えました"
        } catch {
            incidentNote = "写真は確定した記録には足せません。"
        }
    }

    func toggleIncidentMemo() {
        if let data = IncidentVoiceMemo.toggle() {
            incidentRecordingMemo = false
            attachIncidentVoice(data)
            return
        }
        incidentRecordingMemo = IncidentVoiceMemo.isRecording
        if incidentRecordingMemo {
            incidentNote = "音声メモを録音しています"
        }
    }

    private func attachIncidentVoice(_ data: Data) {
        guard let project = drawing.project else { return }
        do {
            try incidents.attachVoice(data, projectName: project.name, at: drawing.projectsRoot)
            incidentNote = "音声メモを添えました"
        } catch {
            incidentNote = "音声メモは確定した記録には足せません。"
        }
    }

    func beginDrawingMapPick() {
        guard drawing.beginMapPick() else { return }
        followUser = false
        tab = .map
    }

    func cancelDrawingMapPick() {
        drawing.cancelPick()
        tab = .drawing
    }

    func completeDrawingMapPick(latitude: Double, longitude: Double) {
        drawing.addTarget(kind: .map, latitude: latitude, longitude: longitude, label: "地図")
        tab = .drawing
    }

    var badge: AccuracyBadgeModel {
        AccuracyPolicy.badge(
            for: reading,
            work: workCatalog.selected,
            trust: instrumentTrust,
            safetyFactor: workCatalog.optimisticSafetyFactor,
            correction: correctionStore.active,
            now: Date(),
            operatingStage: stageTransition.stage,
            stageNotice: stageTransition.notice,
            demoteForStageDrop: stageTransition.steppedDown,
            builtinGNSSName: BuiltinGNSSCopy.deviceName
        )
    }

    /// 受信中だけ。オペ画面は重機の向き、それ以外は自分の進行か方位。
    var talkPointer: TalkPointer? {
        guard let speaker = radio.hearingSpeaker else { return nil }
        let position = navigationReading.position
        let plottable = position?.isPlottable == true
        return TalkDirection.pointer(
            speaker: speaker,
            fixes: crew.peers,
            selfLatitude: plottable ? position?.latitudeDegrees : nil,
            selfLongitude: plottable ? position?.longitudeDegrees : nil,
            courseDegrees: position?.courseDegrees,
            headingDegrees: position?.headingDegrees,
            facing: tab == .seat ? .machine : .own,
            now: Date()
        )
    }

    var workingReading: PositionReading {
        guard let position = reading.position,
              let shifted = correctionStore.active?.workingPosition(from: position, now: Date()) else {
            return reading
        }
        return PositionReading(position: shifted, availability: reading.availability)
    }

    /// 地図と共有に出す位置。GNSS が弱いあいだは歩行推測。観測の記録は workingReading のまま。
    var navigationReading: PositionReading {
        if let uiTestPin { return uiTestPin }
        let base = workingReading
        guard walkMode == .bridge, let bridge = deadReckon else { return base }
        let fix = bridgeFix
        let sigma = fix?.sigmaMeters ?? PaceMath.bridgeSigma(pathMeters: 0, disagreementMeters: 0)
        let latitude = fix?.latitudeDegrees ?? bridge.originLatitude
        let longitude = fix?.longitudeDegrees ?? bridge.originLongitude
        if var position = base.position {
            position.latitudeDegrees = latitude
            position.longitudeDegrees = longitude
            position.horizontalAccuracyMeters = sigma
            position.stage = .iphone
            position.fixQuality = .standalone
            position.receiver = .iphoneGPS
            position.correctionAgeSeconds = nil
            position.correctionSource = nil
            position.timestamp = Date()
            return PositionReading(position: position, availability: base.availability)
        }
        return PositionReading(
            position: IPhonePosition.make(
                latitudeDegrees: latitude,
                longitudeDegrees: longitude,
                ellipsoidalHeightMeters: nil,
                horizontalAccuracyMeters: sigma,
                verticalAccuracyMeters: nil,
                timestamp: Date()
            ),
            availability: .available
        )
    }

    var navigationNote: String? {
        var parts: [String] = []
        if showsCorrectedPosition { parts.append("三角点補正を引いた位置") }
        if walkMode == .bridge {
            let sigma = bridgeFix?.sigmaMeters ?? PaceMath.bridgeSigma(pathMeters: 0, disagreementMeters: 0)
            parts.append("歩行推測　\(PaceMath.estimateText(sigma))")
        } else if let bridgeNotice {
            parts.append(bridgeNotice)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "。")
    }

    var pacePathMeters: Double {
        paceFix?.pathMeters ?? measureBridge?.pathMeters ?? 0
    }

    var paceWaitsForHeading: Bool {
        pacing && paceFix == nil && measureSteps > 0 && pacePathMeters == 0
    }

    var paceBadge: PaceBadge {
        let walking = pacing || paceFix != nil
        let distance = walking ? pacePathMeters : nil
        let sigma = distance.map { PaceMath.paceSigma(distanceMeters: $0) }
        return PaceMath.badge(distanceMeters: distance, sigmaMeters: sigma)
    }

    func arTargets() -> [ARStakeoutTarget] {
        let zone = drawing.zone
        var targets: [ARStakeoutTarget] = []
        if let inspection = drawing.inspection,
           let east = inspection.eastingMeters,
           let north = inspection.northingMeters {
            let name = inspection.snapLabel ?? "タップした点"
            targets.append(ARStakeoutTarget(name: name, eastingMeters: east, northingMeters: north))
        }
        let booked = journal.bookEntries()
        for entry in booked {
            guard let plane = PlaneRectangular.forward(
                latitudeDegrees: entry.latitudeDegrees,
                longitudeDegrees: entry.longitudeDegrees,
                zone: zone
            ) else { continue }
            let label = CoordinateBookIdentity.displayLabel(entry, among: booked)
            targets.append(ARStakeoutTarget(name: label, eastingMeters: plane.eastingMeters, northingMeters: plane.northingMeters))
        }
        return targets
    }

    /// タップした測設点までの案内。オペ画面の測点には使わない。
    var stakeoutGuide: StakeoutPaceGuide? {
        guard let inspection = drawing.inspection,
              let targetLatitude = inspection.latitudeDegrees,
              let targetLongitude = inspection.longitudeDegrees,
              let here = navigationReading.position,
              here.isPlottable,
              let inverse = GRS80Geodesic.inverse(
                latitude1: here.latitudeDegrees,
                longitude1: here.longitudeDegrees,
                latitude2: targetLatitude,
                longitude2: targetLongitude
              ) else { return nil }
        let facing = StakeoutSpeech.screenForward(headingDegrees: here.headingDegrees)
        return StakeoutPace.guide(
            distanceMeters: inverse.distanceMeters,
            azimuthDegrees: inverse.azimuthDegrees,
            facingDegrees: facing,
            strideMeters: pace.strideMeters,
            unit: stakeoutUnit.unit,
            precision: StakeoutPrecision.decide(drawing.stakeoutAccuracy)
        )
    }

    /// 画面の上を前にした短い声。数字は、数値も読むときだけ足す。オペ画面では使わない。
    var stakeoutUtterance: StakeoutUtterance? {
        guard let inspection = drawing.inspection,
              let targetLatitude = inspection.latitudeDegrees,
              let targetLongitude = inspection.longitudeDegrees,
              let here = navigationReading.position,
              here.isPlottable,
              let inverse = GRS80Geodesic.inverse(
                latitude1: here.latitudeDegrees,
                longitude1: here.longitudeDegrees,
                latitude2: targetLatitude,
                longitude2: targetLongitude
              ) else { return nil }
        return StakeoutSpeech.utterance(
            distanceMeters: inverse.distanceMeters,
            azimuthDegrees: inverse.azimuthDegrees,
            headingDegrees: here.headingDegrees,
            style: stakeoutSpeechStyle.style,
            strideMeters: pace.strideMeters,
            unit: stakeoutUnit.unit,
            current: stakeoutSpeechMode,
            switchMeters: arHandoff.meters,
            precision: StakeoutPrecision.decide(drawing.stakeoutAccuracy)
        )
    }

    func setStakeoutUnit(_ unit: StakeoutUnit) {
        let preference = StakeoutPacePreference(unit: unit)
        stakeoutUnit = preference
        preference.save()
    }

    func setStakeoutSpeech(_ style: StakeoutSpeechStyle) {
        let preference = StakeoutSpeechPreference(style: style)
        stakeoutSpeechStyle = preference
        preference.save()
    }

    func setARHandoff(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), let meters = ARHandoffPreference.accepted(value) else {
            return "切替距離は 0.2m から 20m です。"
        }
        let preference = ARHandoffPreference(meters: meters)
        arHandoff = preference
        preference.save()
        return "\(String(format: "%g", meters))m 未満で数値、\(String(format: "%g", preference.resumeMeters))m でARに戻します。"
    }

    var paceFactorText: String {
        guard let factor = PaceMath.factor(slope: pace.slope, override: pace.factorOverride) else { return "—" }
        return String(format: "%.3f", locale: Self.posix, factor)
    }

    var showsCorrectedPosition: Bool {
        guard let position = reading.position else { return false }
        return correctionStore.active?.applies(to: position, now: Date()) == true
    }

    var returnCheck: ReturnCheck? {
        guard campaignClosed, let comparison, let start = correctionStore.active, let point = campaignPoint,
              start.pointID == point.id, rounds.last?.instrument == start.instrument else { return nil }
        return ReturnCheck.compare(start: start, end: comparison.overall)
    }

    func selectWork(_ id: String) {
        workCatalog = workCatalog.selecting(id)
        try? workCatalog.save(to: siteDirectory)
        rememberSession()
    }

    func applyWorkEdits(_ works: [WorkRequirement], safetyFactor: Double) {
        var catalog = workCatalog
        guard safetyFactor.isFinite, safetyFactor >= 1 else { return }
        catalog.optimisticSafetyFactor = safetyFactor
        for work in works where work.horizontalMeters > 0 && work.verticalMeters > 0 {
            catalog = catalog.replacing(work)
        }
        workCatalog = catalog
        try? workCatalog.save(to: siteDirectory)
    }

    var nextPointName: String? {
        let prefix = PointNamer.normalizePrefix(pointPrefix) ?? (pointPrefix.isEmpty ? PointNamer.defaultPrefix : nil)
        guard let prefix else { return nil }
        let project = drawing.project?.name ?? ""
        return PointNamer.nextName(
            prefix: prefix,
            existing: occupiedNames(),
            highWater: sequenceStore.maximum(project: project, prefix: prefix)
        )
    }

    var recordedDeviceName: String {
        DeviceNameStore.resolved(stored: deviceName, machine: deviceMachine)
    }

    func setDeviceName(_ raw: String) {
        deviceName = raw
        try? DeviceNameStore.save(DeviceNameStore.sanitize(raw), to: siteDirectory)
    }

    var canRecordControlPoint: Bool {
        controlFix.canRecord && StageGate.allowsRecording(workID: "boundary", stage: stageTransition.stage)
    }

    static let stageDroppedRecording = StageDropNotice.recordingStopped

    func setPointPrefix(_ raw: String) {
        pointPrefix = raw
        guard let prefix = PointNamer.normalizePrefix(raw) else { return }
        if let project = drawing.project?.name {
            prefixStore.setPrefix(prefix, project: project, record: drawing.activeRecordFolder)
        } else {
            let key = drawing.activeRecordFolder ?? prefixStore.activeKey
            prefixStore.activeKey = key
            prefixStore.prefixes[key] = prefix
        }
        try? prefixStore.save(to: siteDirectory)
        if let folder = drawing.activeRecordFolder, let project = drawing.project {
            try? ProjectStore.setRecordPrefix(
                folder: folder,
                prefix: prefix,
                projectName: project.name,
                at: drawing.projectsRoot
            )
        }
    }

    func addProjectRecord(date: String, kind: String, name: String) {
        let prefix = PointNamer.normalizePrefix(pointPrefix)
        guard let folder = drawing.addFieldRecord(date: date, kind: kind, name: name, pointPrefix: prefix) else { return }
        prefixStore.activeKey = folder
        if let prefix {
            prefixStore.prefixes[folder] = prefix
            pointPrefix = prefix
        }
        try? prefixStore.save(to: siteDirectory)
    }

    @discardableResult
    func captureObservation() -> Bool {
        if asksR10Tilt({ _ = self.captureObservation() }) { return false }
        guard basicProjectReady() else { return false }
        guard StageGate.allowsRecording(workID: workCatalog.selected.id, stage: stageTransition.stage) else {
            captureMessage = Self.stageDroppedRecording
            return false
        }
        guard let position = reading.position, position.isPlottable, position.hasValidHorizontalAccuracy else {
            captureMessage = "位置が無いので残せません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        let work = workCatalog.selected
        let correction = correctionStore.active
        let shifted = correction?.applies(to: position, now: Date()) == true ? correction?.subtracting(from: position) : nil
        var condition = ObservationCondition.snapshot(
            position: position,
            stage: stageTransition.stage,
            durationSeconds: epochWatch.duration(at: position.timestamp),
            epochCount: epochWatch.count,
            stature: stature,
            sight: liveSight
        )
        annotate(&condition, position: position)
        let observation = FieldObservation(
            name: name,
            workID: work.id,
            captured: position,
            corrected: shifted,
            appliedCorrectionID: shifted == nil ? nil : correction?.id,
            condition: condition
        )
        store(observation)
        remember(bookEntry(from: observation, kind: bookKind(for: work)))
        captureMessage = shifted == nil
            ? "\(observation.name)を残しました。下見の座標は捨てません。"
            : "\(observation.name)を残しました。補正を引いた座標も残し、取得時の位置は捨てません。"
        return true
    }

    /// 地図の記録。解の種類と精度を付けて仮置きし、座標簿には入れない。
    @discardableResult
    func stageMapObservation() -> Bool {
        stageCurrentPoint(asGCP: false)
    }

    /// FIX のときだけ仮置きの GCP。座標簿には入れない。
    @discardableResult
    func stageMapGCP() -> Bool {
        guard canStageGCP else { return false }
        return stageCurrentPoint(asGCP: true)
    }

    var canStageGCP: Bool {
        guard let position = reading.position, position.fixQuality == .rtkFix, position.receiver != .iphoneGPS else { return false }
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        if rtkSession?.holdGCPUntilFix == true { return false }
        #endif
        return true
    }

    private func stageCurrentPoint(asGCP: Bool) -> Bool {
        if asksR10Tilt({ _ = self.stageCurrentPoint(asGCP: asGCP) }) { return false }
        rtkSession?.setObserving(true)
        measureStartedAt = Date().timeIntervalSinceReferenceDate
        defer { rtkSession?.setObserving(false) }
        guard basicProjectReady() else { return false }
        guard let position = mapRecordPosition(), position.isPlottable, position.hasValidHorizontalAccuracy else {
            captureMessage = "位置が無いので残せません。"
            return false
        }
        guard !asGCP || position.fixQuality == .rtkFix else { return false }
        if instrument.complianceEnabled {
            let duration = epochWatch.duration(at: position.timestamp) ?? 0
            if !PrecisionGate.complianceAllowsStart(fix: position.fixQuality == .rtkFix, durationSeconds: duration) {
                captureMessage = "準拠モードは FIX が 10 秒以上のときだけ仮置きできます。"
                return false
            }
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        var condition = ObservationCondition.snapshot(
            position: position,
            stage: stageTransition.stage,
            durationSeconds: epochWatch.duration(at: position.timestamp),
            epochCount: epochWatch.count
        )
        annotate(&condition, position: position)
        let observation = FieldObservation(
            name: name,
            workID: asGCP ? "boundary" : workCatalog.selected.id,
            captured: position,
            condition: condition
        )
        store(observation)
        noteStaged(observation.id)
        followUser = true
        viewport = camera.update(for: position)
        if let base = ppkBase { PPKLog.noteObservation(observation.name, base: base) }
        if rawCaptureEnabled {
            startRawCapture(observation)
        }
        let accuracy = CoordinateText.accuracyMeters(position.horizontalAccuracyMeters)
        captureMessage = asGCP
            ? "\(name)を仮置きしました。GCP \(position.solutionLabel) \(accuracy)。"
            : "\(name)を仮置きしました。\(position.solutionLabel) \(accuracy)。"
        return true
    }

    /// 地図に出している位置。画面試験の固定位置は、受信を待たずに記録する。
    private func mapRecordPosition() -> GeodeticPosition? {
        if let pin = uiTestPin?.position { return pin }
        return reading.position
    }

    /// ベーシックは、今の位置を GCP として残す。RTK が無いときは、その解のまま書く。
    @discardableResult
    private func recordBasicGCP() -> Bool {
        if asksR10Tilt({ _ = self.recordBasicGCP() }) { return false }
        guard let position = reading.position, position.isPlottable, position.hasValidHorizontalAccuracy else {
            captureMessage = "位置が無いので残せません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        var condition = ObservationCondition.snapshot(
            position: position,
            stage: stageTransition.stage,
            durationSeconds: epochWatch.duration(at: position.timestamp),
            epochCount: epochWatch.count
        )
        annotate(&condition, position: position)
        let observation = FieldObservation(
            name: name,
            workID: "boundary",
            captured: position,
            condition: condition
        )
        store(observation)
        remember(bookEntry(from: observation, kind: "GCP"))
        let vertical = position.verticalAccuracyMeters.map { CoordinateText.accuracyMeters($0) } ?? "—"
        captureMessage = "\(name)を基準点にしました。\(condition.solutionLabel) 水平 \(CoordinateText.accuracyMeters(position.horizontalAccuracyMeters))、高さ \(vertical)。"
        return true
    }

    @discardableResult
    func recordControlPoint() -> Bool {
        if asksR10Tilt({ _ = self.recordControlPoint() }) { return false }
        guard basicProjectReady() else { return false }
        if SurveyBuild.basicMode {
            return recordBasicGCP()
        }
        guard StageGate.allowsRecording(workID: "boundary", stage: stageTransition.stage) else {
            captureMessage = Self.stageDroppedRecording
            return false
        }
        guard let position = reading.position else {
            captureMessage = "位置が無いので残せません。"
            return false
        }
        guard let fix = controlFix.record(at: position.timestamp) else {
            captureMessage = controlFix.restarted
                ? "FIX が切れたので、やり直してください。"
                : "RTK FIX のときだけ基準点を記録できます。FLOAT と単独は残せません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        var condition = ObservationCondition.snapshot(
            position: fix.position,
            stage: stageTransition.stage,
            durationSeconds: fix.fixDurationSeconds,
            epochCount: fix.epochCount
        )
        annotate(&condition, position: fix.position)
        let observation = FieldObservation(
            name: name,
            workID: "boundary",
            captured: fix.position,
            fixDurationSeconds: fix.fixDurationSeconds,
            condition: condition
        )
        store(observation)
        remember(bookEntry(from: observation, kind: SurveyBuild.basicMode ? "GCP" : "基準点"))
        let satellites = condition.satelliteNote
        let vertical = fix.verticalAccuracyMeters.map { CoordinateText.accuracyMeters($0) } ?? "—"
        captureMessage = "\(name)を基準点にしました。\(condition.solutionLabel) \(Int(fix.fixDurationSeconds.rounded()))秒、水平 \(CoordinateText.accuracyMeters(fix.horizontalAccuracyMeters))、高さ \(vertical)、衛星 \(satellites)。"
        return true
    }

    var liveSight: SightSample? {
        guard let sightTiltRadians else { return nil }
        return SightSample.resolved(
            tiltRadians: sightTiltRadians,
            measuredDistance: measuredEyeDistance,
            antennaAlongUpMeters: AntennaCatalog.alongUpMeters(model: deviceMachine)
        )
    }

    var statureNotice: String? {
        guard let position = reading.position else { return nil }
        return StatureMath.notice(profile: stature, stage: stageTransition.stage, receiver: position.receiver, sight: liveSight)
    }

    func setCrosshairSession(_ on: Bool) {
        #if !SURVEY_PLAYGROUND && canImport(CoreMotion)
        if on {
            SystemMotion.shared.onCrosshairPitch = { [weak self] pitch in
                let tilt = StatureMath.tiltFromVertical(pitchRadians: pitch)
                self?.crosshairUI.submit { [weak self] in
                    self?.crosshairTilt = tilt
                }
            }
            SystemMotion.shared.setCrosshairPitch(true)
        } else {
            SystemMotion.shared.setCrosshairPitch(false)
            SystemMotion.shared.onCrosshairPitch = nil
            crosshairTilt = nil
        }
        #else
        if !on { crosshairTilt = nil }
        #endif
    }

    func saveTiltZero(_ bias: Double) {
        tiltZero = TiltZero(biasRadians: bias, calibrated: true)
        tiltZero.save()
    }

    func saveBatter(_ settings: BatterSettings) {
        let clean = settings.sanitized()
        batter = clean
        clean.save()
    }

    func savePoleMeters(_ meters: Double?) {
        let height = PoleHeight(meters: meters)
        poleHeight = height
        height.save()
    }

    /// 決めた高さを種別「丁張」で残す。身長補正は掛けない。iPhone なら段階0。
    @discardableResult
    func registerBatter(measuredHeight: Double, note: String? = nil) -> Bool {
        if asksR10Tilt({ _ = self.registerBatter(measuredHeight: measuredHeight, note: note) }) { return false }
        guard var position = workingReading.position, position.isPlottable else {
            captureMessage = "位置が無いので、残せません。"
            return false
        }
        guard let record = BatterMath.record(measured: measuredHeight, stage: position.stage, receiver: position.receiver) else {
            captureMessage = "高さが無いので、残せません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        position.ellipsoidalHeightMeters = record.heightMeters
        let condition = ObservationCondition.snapshot(
            position: position,
            stage: record.stage,
            durationSeconds: nil,
            epochCount: nil
        )
        let observation = FieldObservation(
            name: name,
            workID: workCatalog.selected.id,
            captured: position,
            condition: condition
        )
        store(observation)
        remember(bookEntry(from: observation, kind: record.kind))
        let guide = record.guide ? "\(BatterMath.guideWord)。" : ""
        if let note {
            captureMessage = "\(name)を丁張にしました。\(note)"
        } else {
            captureMessage = "\(name)を丁張にしました。段階\(record.stage.rawValue)。\(guide)"
        }
        return true
    }

    func knownBookHeights(matching text: String) -> [KnownHeight] {
        journal.bookEntries(matching: text, limit: 20).compactMap(KnownHeightPick.book)
    }

    var crosshairElevation: Double? {
        guard let crosshairTilt else { return nil }
        return tiltZero.corrected(crosshairTilt)
    }

    /// 今の端末高から持ち高さを引いた地盤高。水準の器械高に使う。
    func crosshairGroundHeight() -> Double? {
        guard let device = reading.position?.ellipsoidalHeightMeters else { return nil }
        let sight = liveSight ?? crosshairTilt.flatMap { tilt in
            SightSample.resolved(
                tiltRadians: tilt,
                measuredDistance: measuredEyeDistance,
                antennaAlongUpMeters: AntennaCatalog.alongUpMeters(model: deviceMachine)
            )
        }
        guard let hold = StatureMath.holdMeters(profile: stature, sight: sight) else { return nil }
        return device - hold
    }

    @discardableResult
    func registerTarget(_ shot: TargetResult, rangeLabel: String) -> Bool {
        guard let latitude = shot.latitudeDegrees, let longitude = shot.longitudeDegrees else {
            captureMessage = "方位が無いので、座標は登録できません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        let origin = reading.position
        let accuracy = CrosshairMath.storedAccuracy(
            originHorizontal: origin?.horizontalAccuracyMeters ?? shot.horizontalSigmaMeters,
            originVertical: origin?.verticalAccuracyMeters,
            aimHorizontal: shot.horizontalSigmaMeters,
            aimVertical: shot.heightSigmaMeters
        )
        let position = CrosshairMath.position(
            latitude: latitude,
            longitude: longitude,
            height: shot.targetHeightMeters,
            horizontalAccuracy: accuracy.horizontal,
            verticalAccuracy: accuracy.vertical,
            at: Date()
        )
        let condition = ObservationCondition.snapshot(
            position: position,
            stage: .iphone,
            durationSeconds: nil,
            epochCount: nil
        )
        let observation = FieldObservation(
            name: name,
            workID: workCatalog.selected.id,
            captured: position,
            condition: condition
        )
        store(observation)
        remember(bookEntry(from: observation, kind: CrosshairMath.kind))
        captureMessage = "\(name)を簡易ターゲットにしました。\(rangeLabel)、段階0。"
        return true
    }

    func setSightForeground(_ active: Bool) {
        sightInForeground = active
        guard !SurveyBuild.basicMode else { return }
        syncSightSensors()
        if active {
            paceSession.resume()
        } else {
            paceSession.pause()
        }
    }

    func savePace(_ profile: PaceProfile) {
        let clean = profile.sanitized()
        pace = clean
        clean.save()
        if let stride = clean.strideMeters {
            measureBridge?.strideMeters = stride
            deadReckon?.strideMeters = stride
        }
        measureBridge?.slope = clean.slope
        measureBridge?.factorOverride = clean.factorOverride
        deadReckon?.slope = clean.slope
        deadReckon?.factorOverride = clean.factorOverride
        if clean.strideMeters == nil, walkMode == .bridge {
            finishBridge(restored: false)
        }
        refreshPace()
        refreshBridge()
    }

    func beginCalibration() {
        calibrating = true
        calibrationSteps = 0
        paceSession.watch(.calibration, from: Date())
    }

    func endCalibration(distanceMeters: Double) {
        paceSession.unwatch(.calibration)
        calibrating = false
        guard let stride = PaceMath.stride(distanceMeters: distanceMeters, steps: calibrationSteps) else {
            captureMessage = "歩幅にできません。平らな所で、5m以上を5歩以上歩いてください。"
            return
        }
        var next = pace
        next.strideMeters = stride
        next.calibratedDistanceMeters = distanceMeters
        next.calibratedSteps = calibrationSteps
        next.strideOrigin = .walked
        next.strideSetAt = Date()
        savePace(next)
        captureMessage = "歩幅を\(Self.meters(stride))にしました。"
    }

    func beginPace() {
        guard let stride = pace.strideMeters else {
            captureMessage = "先に自分の校正で身長を入れるか、歩幅を合わせてください。"
            return
        }
        guard let origin = workingReading.position, origin.isPlottable else {
            captureMessage = "開始の位置が無いので、歩けません。"
            return
        }
        pacing = true
        measureSteps = 0
        paceFix = nil
        measureSeenX = nil
        measureSeenZ = nil
        measureBridge = WalkBridge(
            originLatitude: origin.latitudeDegrees,
            originLongitude: origin.longitudeDegrees,
            strideMeters: stride,
            slope: pace.slope,
            factorOverride: pace.factorOverride
        )
        paceSession.watch(.measure, from: Date())
        holdPaceVision()
        refreshPace()
    }

    func endPace() {
        guard pacing else { return }
        pacing = false
        paceSession.unwatch(.measure)
        measureBridge?.add(totalSteps: measureSteps, headingDegrees: headingNow)
        refreshPace()
        releasePaceVisionIfIdle()
    }

    func noteManualSteps(_ slot: PaceSlot, _ count: Int) {
        guard count >= 0 else { return }
        ingestSteps(slot, count)
    }

    /// 歩いた終わりを種別「歩測」で残す。身長補正は掛けない。段階は 0。
    @discardableResult
    func recordPace() -> Bool {
        guard let fix = paceFix else {
            captureMessage = measureBridge == nil
                ? "先に歩測を始めてください。"
                : "方位が無いので、点は残せません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        let sigma = PaceMath.paceSigma(distanceMeters: fix.pathMeters)
        let position = IPhonePosition.make(
            latitudeDegrees: fix.latitudeDegrees,
            longitudeDegrees: fix.longitudeDegrees,
            ellipsoidalHeightMeters: reading.position?.ellipsoidalHeightMeters,
            horizontalAccuracyMeters: sigma,
            verticalAccuracyMeters: nil,
            timestamp: Date(),
            headingDegrees: headingNow
        )
        let condition = ObservationCondition.snapshot(
            position: position,
            stage: .iphone,
            durationSeconds: nil,
            epochCount: nil
        )
        let observation = FieldObservation(
            name: name,
            workID: workCatalog.selected.id,
            captured: position,
            condition: condition
        )
        store(observation)
        remember(bookEntry(from: observation, kind: PaceMath.kind))
        captureMessage = "\(name)を歩測で残しました。\(PaceMath.distanceText(fix.pathMeters))、段階0。\(PaceMath.estimateText(sigma))。"
        return true
    }

    func saveStature(_ profile: StatureProfile) {
        let stored: StatureProfile
        if let meters = profile.statureMeters,
           let adopted = PersonalProfile.adopt(statureMeters: meters, stature: profile, pace: pace, at: Date()) {
            stored = adopted.stature
            savePace(adopted.pace)
        } else {
            stored = profile
        }
        stature = stored
        stored.save()
        if stored.statureMeters != nil {
            asksStature = false
        }
        syncSightSensors()
    }

    func reapplyStature() {
        let profile = stature
        let catalog = workCatalog
        let journal = journal
        DispatchQueue.global(qos: .userInitiated).async {
            let updated = journal.allObservations().map { $0.applying(profile) }
            DispatchQueue.main.async {
                for item in updated where StatureMath.applies(stage: item.captured.stage, receiver: item.captured.receiver) || item.condition?.stature != nil {
                    try? self.journal.commit(item)
                    let kind = item.workID == "boundary" ? "基準点" : (catalog.works.first { $0.id == item.workID }?.shortTitle ?? item.workID)
                    self.remember(self.bookEntry(from: item, kind: kind))
                }
                self.observations = FieldObservationLog(observations: self.journal.recent())
                self.observationCount = self.journal.count()
                self.captureMessage = "段階0の点へ、今の身長補正を掛け直しました。"
            }
        }
    }

    func setSkill(_ level: SkillLevel) {
        operation.level = level
        operation.phase = .idle
        operation.pending = nil
        operation.save()
    }

    func moveTools(from source: IndexSet, to destination: Int) {
        operation.shelf.move(from: source, to: destination)
        operation.save()
    }

    func toggleOperationDetail() {
        operation.toggleDetail()
        operation.save()
    }

    func toggleControlSection() {
        operation.toggleControl()
    }

    func toggleEyesFree() {
        operation.eyesFree.toggle()
        operation.save()
    }

    func receiveOperation(_ input: OperationInput) {
        let effect = operation.preview(input)
        switch effect {
        case .saveObservation(let feedback):
            guard captureObservation() else { return }
            operation.commit(effect)
            ConfirmCue.play(feedback)
        case .saveControl(let feedback):
            guard recordControlPoint() else { return }
            operation.commit(effect)
            ConfirmCue.play(feedback)
        case .openWork:
            operation.commit(effect)
            tab = .map
        case .openExport:
            operation.commit(effect)
            tab = .export
        default:
            operation.commit(effect)
        }
    }

    func consumePendingConfirm() {
        guard OperationPending.consume() else { return }
        receiveOperation(.actionButton)
    }

    func rebase(_ observationID: UUID, onto targetID: UUID) {
        guard let source = observations.observations.first(where: { $0.id == observationID }),
              let target = observations.observations.first(where: { $0.id == targetID }),
              source.id != target.id else { return }
        let replaced = source.rebase(onto: target.captured)
        observations = observations.replacing(replaced)
        try? journal.commit(replaced)
        observationCount = journal.count()
        captureMessage = "\(source.name)を\(target.name)の座標に乗せ替えました。取得時の精度は残しています。"
    }

    var selectedControlPoint: ControlPoint? {
        mapMarks().first { $0.id == selectedControlPointID }
    }

    var isBenchmarkRunning: Bool {
        benchmark != nil && benchmarkStatistics == nil
    }

    var benchmarkProgressLabel: String? {
        guard let benchmark, isBenchmarkRunning else { return nil }
        return "三角点で検証 \(benchmark.samples.count)/\(benchmark.plan.expectedCount)"
    }

    func start() {
        loadUITestDrawingIfRequested()
        loadVIPackIfRequested()
        #if DEBUG
        resetStoreIfUITestRequested()
        #endif
        loadSceneIfRequested()
        #if DEBUG
        deselectSiteIfUITestRequested()
        #endif
        if !SurveyBuild.basicMode,
           stature.statureMeters == nil,
           !ProcessInfo.processInfo.arguments.contains("-skipStatureAsk") {
            asksStature = true
        }
        consumePendingConfirm()
        guard !SurveyBuild.basicMode else {
            if let pin = uiTestPin?.position, pin.isPlottable {
                viewport = camera.update(for: pin)
            }
            if let frame = sceneFrame {
                followUser = false
                viewport = MapViewport(
                    centerLatitude: frame.latitude,
                    centerLongitude: frame.longitude,
                    latitudeDelta: 0.02,
                    longitudeDelta: 0.02
                )
            }
            source.start()
            if readTask == nil {
                let readings = source.readings
                readTask = Task { [weak self] in
                    for await reading in readings {
                        await MainActor.run {
                            self?.apply(reading)
                        }
                    }
                }
            }
            return
        }
        radio.arm()
        radio.onRelay = { [weak self] packet in
            DispatchQueue.main.async {
                self?.relayRadio(packet)
            }
        }
        crew.arm()
        nearby.onFall = { [weak self] notice in
            DispatchQueue.main.async {
                guard let self, self.extras.fall else { return }
                self.crew.receiveFall(notice, position: self.workingReading.position)
            }
        }
        nearby.onSOS = { [weak self] packet in
            DispatchQueue.main.async {
                guard let self, self.extras.sos else { return }
                self.ingestSOS(packet, arrived: .nearby)
            }
        }
        nearby.onAid = { [weak self] packet in
            DispatchQueue.main.async {
                guard let self, self.extras.firstResponse else { return }
                self.ingestAid(packet, arrived: .nearby)
            }
        }
        nearby.onBucket = { [weak self] envelope in
            DispatchQueue.main.async {
                self?.ingestBucket(envelope)
            }
        }
        nearby.observePeers { [weak self] count in
            DispatchQueue.main.async {
                self?.disasterPeerCount(count)
            }
        }
        startDisasterUplink()
        fall.setEnabled(extras.fall)
        fall.start()
        incidentTimer?.invalidate()
        incidentTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.crew.ageFall(now: Date())
            self?.closeIncidents(now: Date())
        }
        source.start()
        resumeGNSS()
        if readTask == nil {
            let readings = source.readings
            readTask = Task { [weak self] in
                for await reading in readings {
                    await MainActor.run {
                        self?.apply(reading)
                    }
                }
            }
        }
        let tiles = self.tiles
        Task { [weak self] in
            await tiles.reloadPacks()
            let count = await tiles.packCount()
            await MainActor.run {
                guard let self else { return }
                self.savedAreaCount = count
                if count > 0, !self.isDownloading {
                    self.downloadMessage = "オフライン \(count)件。表示中の範囲を追加で保存できます。"
                }
            }
        }
        refreshVisibleControlPoints()
    }

    func stop() {
        setSightForeground(false)
        pauseGNSS()
        source.stop()
    }

    private func syncSightSensors() {
        let on = sightInForeground && stature.style == .sight
        PhoneSight.setEnabled(on) { [weak self] tilt in
            self?.noteTilt(tilt)
        } onDistance: { [weak self] meters in
            self?.distanceUI.submit { [weak self] in
                self?.measuredEyeDistance = meters
            }
        }
        if !on {
            sightTiltRadians = nil
            measuredEyeDistance = nil
            announcedEyeLevel = false
        }
    }

    private func noteTilt(_ tilt: Double?) {
        let level = tilt.map(StatureMath.isEyeLevel) ?? false
        if level && !announcedEyeLevel {
            LevelCue.play()
            announcedEyeLevel = true
        } else if !level {
            announcedEyeLevel = false
        }
        tiltUI.submit { [weak self] in
            self?.sightTiltRadians = tilt
        }
    }

    func userPannedMap() {
        followUser = false
    }

    func recenter() {
        followUser = true
        camera = MapCameraFollow()
        if let position = navigationReading.position, position.isPlottable {
            viewport = camera.update(for: position)
        }
    }

    func noteVisible(bounds: GeoBounds, zoom: Int) {
        visibleBounds = bounds
        visibleZoom = zoom
        refreshVisibleControlPoints()
    }

    func selectControlPoint(_ id: String) {
        guard !isBenchmarkRunning else { return }
        guard mapMarks().contains(where: { $0.id == id }) else { return }
        if campaignPoint?.id != id {
            clearCampaign()
        }
        selectedControlPointID = id
        benchmarkMessage = nil
    }

    func startBenchmark() {
        guard !isBenchmarkRunning, let point = selectedControlPoint else { return }
        if campaignPoint?.id != point.id {
            rounds = []
            comparison = nil
            campaignClosed = false
        }
        campaignPoint = point
        benchmarkTask?.cancel()
        benchmarkStatistics = nil
        benchmarkExportURL = nil
        benchmarkMessage = nil
        benchmark = BenchmarkRecorder(
            point: point,
            plan: BenchmarkPlan(durationSeconds: benchmarkDurationSeconds, intervalSeconds: 1),
            startedAt: Date()
        )
        benchmarkTask = Task { [weak self] in
            while !Task.isCancelled {
                let finished = await MainActor.run { self?.pumpBenchmark() ?? true }
                if finished || Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func cancelBenchmark() {
        benchmarkTask?.cancel()
        benchmarkTask = nil
        guard let recorder = benchmark else { return }
        if recorder.samples.isEmpty {
            benchmark = nil
            benchmarkMessage = "位置が取れないので、記録を残せませんでした。"
            return
        }
        benchmarkMessage = "中止しました。取れた\(recorder.samples.count)点で集計しています。"
        finishBenchmark(recorder)
    }

    func dismissBenchmark() {
        benchmarkTask?.cancel()
        benchmarkTask = nil
        clearBenchmarkResults()
        selectedControlPointID = nil
        benchmarkMessage = nil
    }

    private func pumpBenchmark() -> Bool {
        guard var recorder = benchmark, benchmarkStatistics == nil else { return true }
        let now = Date()
        if recorder.isFinished(at: now) {
            finishBenchmark(recorder)
            return true
        }
        recorder.tick(reading: reading, now: now)
        benchmark = recorder
        return false
    }

    private func finishBenchmark(_ recorder: BenchmarkRecorder) {
        benchmark = recorder
        benchmarkTask = nil
        guard let statistics = BenchmarkStatistics.make(point: recorder.point, samples: recorder.samples) else {
            benchmark = nil
            benchmarkMessage = "位置が取れないので、記録を残せませんでした。"
            return
        }
        benchmarkStatistics = statistics
        if let position = recorder.samples.last?.position, let optimistic = statistics.horizontalOptimistic {
            instrumentTrust = instrumentTrust.setting(InstrumentState(position), optimistic: optimistic)
            try? instrumentTrust.save(to: siteDirectory)
        }
        let instrument = recorder.samples.last.map { InstrumentState($0.position) }
            ?? InstrumentState(receiver: .iphoneGPS, stage: .iphone, fixQuality: .standalone)
        rounds.append(BenchmarkRound(
            index: rounds.count + 1,
            startedAt: recorder.startedAt,
            samples: recorder.samples,
            statistics: statistics,
            instrument: instrument
        ))
        comparison = CampaignComparison.make(point: recorder.point, rounds: rounds)
        campaignClosed = rounds.count >= max(plannedRounds, 1)
        writeCampaignExport(point: recorder.point)
        if benchmarkMessage == nil {
            benchmarkMessage = campaignClosed
                ? "記録が終わりました。"
                : "置き直して、向きを変えてから次の回を始めてください。"
        }
    }

    private func writeCampaignExport(point: ControlPoint) {
        let plan = benchmark?.plan ?? BenchmarkPlan(durationSeconds: benchmarkDurationSeconds)
        var body = ""
        for (index, round) in rounds.enumerated() {
            let recorder = BenchmarkRecorder(point: point, plan: plan, startedAt: round.startedAt, samples: round.samples)
            let csv = BenchmarkCSV.render(recorder: recorder, statistics: round.statistics)
            if index == 0 {
                body = csv
            } else {
                let rows = csv.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
                body += rows.joined(separator: "\n")
            }
        }
        let safe = point.id.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sankakuten-\(safe).csv")
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            benchmarkExportURL = url
        } catch {
            benchmarkExportURL = nil
            benchmarkMessage = "CSVを書き出せませんでした。"
        }
    }

    private func clearBenchmarkResults() {
        clearCampaign()
    }

    func summarizeCampaign() {
        guard !rounds.isEmpty, !isBenchmarkRunning else { return }
        campaignClosed = true
        benchmarkMessage = "この回数でまとめました。"
    }

    func applyControlCorrection() {
        guard let point = campaignPoint, let comparison, let instrument = rounds.last?.instrument,
              let correction = ControlCorrection.make(
                point: point,
                instrument: instrument,
                comparison: comparison,
                acquiredAt: Date()
              ) else {
            benchmarkMessage = "回のずれがそろっていないので、補正値にはしません。"
            return
        }
        correctionStore = correctionStore.saving(correction)
        try? correctionStore.save(to: siteDirectory)
        benchmarkMessage = "\(point.name)の補正を、以後の観測から引きます。"
    }

    func chooseReturn(_ choice: ClosureChoice) {
        guard let start = correctionStore.active, let comparison, let point = campaignPoint, start.pointID == point.id else { return }
        let endAt = rounds.last?.samples.last?.loggedAt ?? Date()
        let span = journal.between(start.acquiredAt, and: endAt)
        let sourceRows = span.isEmpty ? observations.observations : span
        let updated: [FieldObservation]
        switch choice {
        case .apportion:
            updated = ClosureAdjustmentMath.apportion(
                observations: sourceRows,
                start: start,
                end: comparison.overall,
                endAt: endAt
            )
            benchmarkMessage = "途中の点に、時刻の割合で差を振りました。元の座標は残しています。"
        case .resurvey:
            updated = ClosureAdjustmentMath.markResurvey(
                observations: sourceRows,
                start: start,
                endAt: endAt
            )
            benchmarkMessage = "途中の点に要再測の印を付けました。元の座標は残しています。"
        }
        for (before, after) in zip(sourceRows, updated) where before != after {
            try? journal.commit(after)
        }
        observations = FieldObservationLog(observations: journal.recent())
        observationCount = journal.count()
        let check = ReturnCheck.compare(start: start, end: comparison.overall)
        correctionStore.lastReturnCheck = ReturnCheckRecord(
            pointID: point.id,
            startCorrectionID: start.id,
            checkedAt: Date(),
            horizontalDifferenceMeters: check.horizontalDifferenceMeters,
            verticalDifferenceMeters: check.verticalDifferenceMeters,
            valid: check.valid,
            choice: choice
        )
        try? correctionStore.save(to: siteDirectory)
    }

    private func clearCampaign() {
        benchmark = nil
        benchmarkStatistics = nil
        benchmarkExportURL = nil
        rounds = []
        comparison = nil
        campaignPoint = nil
        campaignClosed = false
    }

    private func refreshVisibleControlPoints() {
        let position = reading.position
        let userIsPlottable = position?.isPlottable == true
        let next = ControlPointCatalog.visible(
            controlPoints,
            userLatitude: userIsPlottable ? position?.latitudeDegrees : nil,
            userLongitude: userIsPlottable ? position?.longitudeDegrees : nil,
            bounds: visibleBounds
        )
        if next.map(\.id) != visibleControlPoints.map(\.id) {
            visibleControlPoints = next
        }
    }

    func downloadVisibleArea() {
        guard downloadTask == nil else { return }
        if batterySaver {
            downloadMessage = "電池節約中は、地図の追加保存を止めます。"
            return
        }
        guard let bounds = visibleBounds, let zoom = visibleZoom else {
            downloadMessage = "地図の範囲がまだ分かりません"
            return
        }
        let plan: TileDownloadPlan
        do {
            plan = try OfflineAreaPolicy.plan(bounds: bounds, zoom: zoom)
        } catch let error as TileDownloadError {
            downloadMessage = Self.message(for: error)
            return
        } catch {
            downloadMessage = "保存できませんでした"
            return
        }
        let directory = packDirectory.appendingPathComponent("view-\(UUID().uuidString)", isDirectory: true)
        let manifest = BaseMapPackManifest(
            id: directory.lastPathComponent,
            title: "表示中の範囲",
            style: .gsiStandard,
            minZoom: plan.zoomRange.lowerBound,
            maxZoom: plan.zoomRange.upperBound,
            bounds: bounds
        )
        isDownloading = true
        downloadMessage = "保存中 0/\(plan.tiles.count)"
        let (stream, continuation) = AsyncStream<RegionDownloadProgress>.makeStream()
        let progressTask = Task { [weak self] in
            for await progress in stream {
                let text = "保存中 \(progress.completed)/\(progress.total)"
                await MainActor.run {
                    self?.downloadMessage = text
                }
            }
        }
        let tiles = self.tiles
        downloadTask = Task { [weak self] in
            defer { continuation.finish() }
            do {
                let result = try await RegionTileDownloader().download(
                    plan: plan,
                    source: GSINetworkTileFetcher(),
                    directory: directory,
                    manifest: manifest,
                    progress: continuation
                )
                progressTask.cancel()
                await tiles.reloadPacks()
                let count = await tiles.packCount()
                await MainActor.run {
                    guard let self else { return }
                    self.isDownloading = false
                    self.downloadTask = nil
                    self.savedAreaCount = count
                    self.offlineRevision += 1
                    if result.failed > 0 {
                        self.downloadMessage = "一部を保存しました（\(result.completed)/\(result.completed + result.failed)）。"
                    } else {
                        self.downloadMessage = "保存しました。圏外でもこの範囲を表示します。"
                    }
                }
            } catch is CancellationError {
                progressTask.cancel()
                await tiles.reloadPacks()
                let count = await tiles.packCount()
                await MainActor.run {
                    guard let self else { return }
                    self.isDownloading = false
                    self.downloadTask = nil
                    self.savedAreaCount = count
                    self.offlineRevision += 1
                    self.downloadMessage = "中止しました"
                }
            } catch {
                progressTask.cancel()
                await MainActor.run {
                    guard let self else { return }
                    self.isDownloading = false
                    self.downloadTask = nil
                    self.downloadMessage = "保存できませんでした。電波を確認してください。"
                }
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    private func occupiedNames() -> Set<String> {
        var names = Set(controlPoints.map(\.name))
        if let project = drawing.project?.name {
            names.formUnion(ProjectStore.coordinateBookNames(projectName: project, at: drawing.projectsRoot))
            names.formUnion(stagedPoints().map(\.name))
            names.formUnion(journal.bookNames())
        } else {
            names.formUnion(journal.names())
            names.formUnion(journal.bookNames())
        }
        return names
    }

    /// 現場を切り替えたら、その現場の接頭辞と座標簿だけを見る。
    private func adoptSiteNaming() {
        guard let project = drawing.project?.name else {
            journal.bookProject = ""
            return
        }
        journal.adoptLegacyBook(into: project)
        journal.bookProject = project
        let stored = prefixStore.prefix(project: project, record: drawing.activeRecordFolder)
        pointPrefix = stored.isEmpty ? PointNamer.defaultPrefix : stored
        let names = occupiedNames()
        sequenceStore.note(project: project, prefix: pointPrefix, names: names)
        try? sequenceStore.save(to: siteDirectory)
    }

    func beginBookEnclosure() {
        enclosingBook = true
        followUser = false
        tab = .map
    }

    func cancelBookEnclosure() {
        enclosingBook = false
        tab = .export
    }

    func confirmBookEnclosure() {
        bookQuery.bounds = viewport.bounds
        enclosingBook = false
        tab = .export
    }

    func clearBookFilters() {
        bookQuery = CoordinateBookQuery()
    }

    func filteredBookEntries() -> [CoordinateBookEntry] {
        guard let project = drawing.project else {
            return CoordinateBookQuery.apply(
                CoordinateBookIndex.collect(
                    book: SiteCoordinateBook.load(from: siteDirectory),
                    observations: observations.observations,
                    known: controlPoints,
                    setup: deliverySetup
                ),
                query: bookQuery
            )
        }
        return ProjectStore.filteredCoordinates(
            projectName: project.name,
            at: drawing.projectsRoot,
            query: bookQuery,
            observations: observations.observations,
            known: controlPoints,
            siteBook: SiteCoordinateBook.load(from: siteDirectory),
            setup: deliverySetup
        )
    }

    func bookPreview() -> CoordinateBookPreview {
        let siteBook = SiteCoordinateBook.load(from: siteDirectory)
        guard let project = drawing.project else {
            let rows = CoordinateBookQuery.apply(
                CoordinateBookIndex.collect(
                    book: siteBook,
                    observations: observations.observations,
                    known: controlPoints,
                    setup: deliverySetup
                ),
                query: bookQuery
            )
            return CoordinateBookPreview(count: rows.count, sample: Array(rows.prefix(8)))
        }
        return ProjectStore.coordinateBookPreview(
            projectName: project.name,
            at: drawing.projectsRoot,
            query: bookQuery,
            observations: observations.observations,
            known: controlPoints,
            siteBook: siteBook,
            setup: deliverySetup
        )
    }

    func exportDelivery(_ format: DeliveryFormat) {
        let query = bookQuery
        let zone = drawing.zone
        let projectName = drawing.project?.name
        let root = drawing.projectsRoot
        let site = siteDirectory
        let known = controlPoints
        let journal = journal
        let setup = deliverySetup
        exportMessage = "書き出しています。"
        exportURL = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let observations = journal.allObservations()
            let siteBook = journal.bookEntries()
            let entries: [CoordinateBookEntry]
            if let projectName {
                entries = ProjectStore.filteredCoordinates(
                    projectName: projectName,
                    at: root,
                    query: query,
                    observations: observations,
                    known: known,
                    siteBook: siteBook,
                    setup: setup
                )
            } else {
                entries = CoordinateBookQuery.apply(
                    CoordinateBookIndex.collect(book: siteBook, observations: observations, known: known, setup: setup),
                    query: query
                )
            }
            guard !entries.isEmpty else {
                DispatchQueue.main.async {
                    self.exportMessage = "絞り込みに合う点がありません。"
                    self.exportURL = nil
                }
                return
            }
            let bytes = CoordinateDelivery.data(entries, format: format, zone: zone)
            do {
                let folder = try Self.deliveryFolder(projectName: projectName, root: root, site: site)
                let url = folder.appendingPathComponent(format.filename)
                try bytes.write(to: url, options: .atomic)
                let rawFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("raw", isDirectory: true)
                if let files = try? FileManager.default.contentsOfDirectory(at: rawFolder, includingPropertiesForKeys: nil) {
                    for file in files where ["ubx", "json"].contains(file.pathExtension.lowercased()) {
                        let dest = folder.appendingPathComponent(file.lastPathComponent)
                        try? FileManager.default.removeItem(at: dest)
                        try? FileManager.default.copyItem(at: file, to: dest)
                    }
                }
                DispatchQueue.main.async {
                    self.exportURL = url
                    self.exportMessage = "\(format.label)を \(entries.count) 点、\(format.filename) に書きました。"
                }
            } catch {
                DispatchQueue.main.async {
                    self.exportURL = nil
                    self.exportMessage = "書き出せませんでした。"
                }
            }
        }
    }

    private static func deliveryFolder(projectName: String?, root: URL, site: URL) throws -> URL {
        if let projectName {
            return try ProjectStore.exportDirectory(projectName: projectName, at: root)
        }
        let folder = site.appendingPathComponent("出す", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func bookKind(for work: WorkRequirement) -> String {
        work.id == "boundary" ? "基準点" : work.shortTitle
    }

    /// 仮置きの点。座標簿に同じ名前が無いものだけ。現場が違う点は出さない。
    func stagedPoints() -> [FieldObservation] {
        let booked = Set(basicPoints().map(\.name))
        let staged = observations.observations.filter { !booked.contains($0.name) }
        if let project = drawing.project?.name {
            return staged.filter { stagedOwner[$0.id] == project }
        }
        guard let position = navigationReading.position ?? reading.position, position.isPlottable else { return [] }
        return ControlPointCatalog.visible(
            staged.map {
                ControlPoint(
                    id: $0.id.uuidString,
                    name: $0.name,
                    kind: "観測",
                    latitudeDegrees: $0.captured.latitudeDegrees,
                    longitudeDegrees: $0.captured.longitudeDegrees
                )
            },
            userLatitude: position.latitudeDegrees,
            userLongitude: position.longitudeDegrees,
            bounds: nil
        ).compactMap { mark in staged.first { $0.id.uuidString == mark.id } }
    }

    /// 検品した仮置きを、人が押したときだけ台帳へ入れる。
    func acceptStaged(_ observation: FieldObservation) {
        var observation = observation
        if observation.name2 == nil || observation.name2?.isEmpty == true {
            observation.name2 = recordedDeviceName
        }
        let work = workCatalog.works.first { $0.id == observation.workID }
        let kind = observation.workID == "boundary" ? "GCP" : (work?.shortTitle ?? observation.workID)
        remember(bookEntry(from: observation, kind: kind))
        captureMessage = "\(observation.name)を台帳に入れました。"
    }

    private func remember(_ entry: CoordinateBookEntry) {
        if let project = drawing.project?.name {
            journal.bookProject = project
            sequenceStore.note(project: project, prefix: pointPrefix, names: [entry.name])
            try? sequenceStore.save(to: siteDirectory)
        }
        try? journal.upsertBook(entry)
        if let project = drawing.project {
            try? ProjectStore.saveCoordinate(entry, projectName: project.name, at: drawing.projectsRoot)
        }
        if SurveyBuild.basicMode { basicRevision += 1 }
        reloadProjectMarks()
    }

    /// 現場があるときはその現場の点だけ。無いときは公式点を 50km 以内だけ。
    func mapMarks() -> [ControlPoint] {
        let site = drawing.project != nil
        let position = navigationReading.position ?? reading.position
        let source = catalogPoints
        let catalog = SurveyMarkLayer.catalog(
            source,
            siteSelected: site,
            userLatitude: position?.isPlottable == true ? position?.latitudeDegrees : nil,
            userLongitude: position?.isPlottable == true ? position?.longitudeDegrees : nil
        )
        let book = site ? projectMarks : []
        if site {
            return SurveyMarkLayer.siteMarks(catalog: catalog, book: book)
        }
        return SurveyMarkLayer.forMap(catalog: catalog, book: book)
    }

    var siteReadout: String {
        let site = drawing.project?.name ?? "現場なし"
        let names = mapMarks().map(\.name).sorted().joined(separator: " ")
        let place = drawing.placementReadout ?? "配置なし"
        return "\(site) \(WorldCrsRegistry.label(drawing.zone)) \(names) \(place)"
    }

    func nearestShownMark() -> ControlPoint? {
        let pool = projectMarks.isEmpty ? visibleControlPoints : projectMarks
        guard let position = navigationReading.position ?? reading.position, position.isPlottable else { return pool.first }
        func meters(_ mark: ControlPoint) -> Double {
            GRS80Geodesic.inverse(
                latitude1: position.latitudeDegrees,
                longitude1: position.longitudeDegrees,
                latitude2: mark.latitudeDegrees,
                longitude2: mark.longitudeDegrees
            )?.distanceMeters ?? .greatestFiniteMagnitude
        }
        let ranked = pool.sorted { meters($0) < meters($1) }
        return ranked.first { meters($0) >= 2 } ?? ranked.first
    }

    @Published var switchNote = ""

    func selectProject(named name: String) {
        guard let project = drawing.projects.first(where: { $0.name == name }) else {
            switchNote = "見つからない \(drawing.projects.map(\.name).joined(separator: "、"))"
            return
        }
        drawing.select(project)
        adoptSiteNaming()
        reloadProjectMarks()
        reloadZumenOverlay()
        switchNote = project.name
    }

    func applyZumenOverlay(_ paths: [GeographicPath]) {
        zumenMapPaths = paths
        zumenMapRevision += 1
    }

    func applyChildOverlay(_ paths: [GeographicPath]) {
        childMapPaths = paths
        zumenMapRevision += 1
    }

    func applyKuiOverlay(_ paths: [GeographicPath]) {
        kuiMapPaths = paths
        zumenMapRevision += 1
    }

    func reloadZumenOverlay() {
        guard let project = drawing.project else {
            applyZumenOverlay([])
            return
        }
        applyZumenOverlay(ZumenAlignStore.overlayPaths(projectName: project.name, at: drawing.projectsRoot))
        applyKuiOverlay([])
        if ZumenLaunch.childPreview || UserDefaults.standard.bool(forKey: "arts.child.joined") {
            // 子機の重ねは受け取り側が入れる。現場を替えただけでは消さない。
        } else {
            applyChildOverlay([])
        }
    }

    private func loadStagedOwners() {
        let url = siteDirectory.appendingPathComponent("staged-owners.json")
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        for (key, name) in stored {
            if let id = UUID(uuidString: key) { stagedOwner[id] = name }
        }
    }

    private func noteStaged(_ id: UUID) {
        guard let name = drawing.project?.name else { return }
        stagedOwner[id] = name
        var stored: [String: String] = [:]
        for (key, value) in stagedOwner { stored[key.uuidString] = value }
        let url = siteDirectory.appendingPathComponent("staged-owners.json")
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func selectNextProject() {
        let projects = drawing.projects.sorted { $0.name < $1.name }
        let pairs = [
            ("合わせA", "合わせB"),
            ("合わせB", "合わせA"),
            ("七系現場", "九系現場"),
            ("九系現場", "七系現場")
        ]
        if let name = drawing.project?.name,
           let match = pairs.first(where: { $0.0 == name }),
           let other = projects.first(where: { $0.name == match.1 }) {
            drawing.select(other)
            switchNote = other.name
            return
        }
        guard let current = drawing.project, let index = projects.firstIndex(where: { $0.id == current.id }) else {
            if let first = projects.first { drawing.select(first) }
            return
        }
        drawing.select(projects[(index + 1) % projects.count])
    }

    func reloadProjectMarks() {
        let next = SurveyMarkLayer.marks(from: basicPoints())
        if next != projectMarks {
            projectMarks = next
        }
    }

    /// 選んでいる現場の基準点だけを読む。前の現場の共有ファイルは載せない。
    private func reloadSiteCatalog() {
        if let name = drawing.project?.name {
            migrateLegacyCatalog(into: name)
            catalogPoints = loadSiteCatalog(named: name)
        } else {
            catalogPoints = launchCatalogPoints
        }
        controlPoints = catalogPoints
        refreshVisibleControlPoints()
    }

    private func loadSiteCatalog(named name: String) -> [ControlPoint] {
        guard let stored = ProjectStore.loadControlCatalog(projectName: name, at: drawing.projectsRoot) else { return [] }
        if stored.fileName.hasSuffix(".json") {
            return (try? ControlPointCatalog.loadJSON(stored.data)) ?? []
        }
        let text = ControlPointCatalog.text(from: stored.data)
        return (try? ControlPointCatalog.loadCSV(text)) ?? []
    }

    /// 共有の control-points は、その点を既に台帳へ入れた現場だけへ移す。
    private func migrateLegacyCatalog(into name: String) {
        if ProjectStore.loadControlCatalog(projectName: name, at: drawing.projectsRoot) != nil { return }
        let ownerURL = siteDirectory.appendingPathComponent("control-points-owner.txt")
        let owner = (try? String(contentsOf: ownerURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let owner, !owner.isEmpty, owner != name { return }
        let legacyJSON = siteDirectory.appendingPathComponent("control-points.json")
        let legacyCSV = siteDirectory.appendingPathComponent("control-points.csv")
        let fileName: String
        let data: Data
        let points: [ControlPoint]
        if let json = try? Data(contentsOf: legacyJSON), let loaded = try? ControlPointCatalog.loadJSON(json), !loaded.isEmpty {
            fileName = "control-points.json"
            data = json
            points = loaded
        } else if let csv = try? Data(contentsOf: legacyCSV) {
            let loaded = (try? ControlPointCatalog.loadCSV(ControlPointCatalog.text(from: csv))) ?? []
            guard !loaded.isEmpty else { return }
            fileName = "control-points.csv"
            data = csv
            points = loaded
        } else {
            return
        }
        let bookNames = Set(ProjectStore.coordinateBookNames(projectName: name, at: drawing.projectsRoot))
        let catalogNames = Set(points.map(\.name))
        let owned = owner == name || ProjectStore.legacyCatalogBelongs(catalogNames: catalogNames, bookNames: bookNames)
        guard owned else { return }
        try? ProjectStore.saveControlCatalog(data, projectName: name, at: drawing.projectsRoot, fileName: fileName)
        try? name.write(to: ownerURL, atomically: true, encoding: .utf8)
    }

    private func adoptSavedZone() {
        if crsSuggestedProject != drawing.project?.id { crsSuggestion = nil }
        if let zone = drawing.project?.zone {
            trustedZone = zone
            trustedZoneSource = SiteZoneFlow.resolved(drawing.project?.zoneSource)
            zoneIsExplicit = SiteZoneFlow.looksConfirmed(drawing.project?.zoneSource)
        } else {
            trustedZone = nil
            trustedZoneSource = nil
            zoneIsExplicit = false
        }
    }

    private func basicProjectReady() -> Bool {
        guard SurveyBuild.basicMode else { return true }
        guard drawing.project != nil else {
            captureMessage = "先にプロジェクトを作ってください。"
            return false
        }
        return true
    }

    func basicPoints() -> [CoordinateBookEntry] {
        guard let project = drawing.project else { return [] }
        return ProjectStore.coordinateBookEntries(projectName: project.name, at: drawing.projectsRoot)
    }

    func renameBasicPoint(recordID: String, to rawName: String) {
        guard let project = drawing.project else {
            captureMessage = "先にプロジェクトを作ってください。"
            return
        }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var entry = basicPoints().first(where: { $0.id == recordID }) else { return }
        let oldName = entry.name
        guard name != oldName else { return }
        entry.name = name
        do {
            try ProjectStore.saveCoordinate(entry, projectName: project.name, at: drawing.projectsRoot)
            try? journal.upsertBook(entry)
            sequenceStore.note(project: project.name, prefix: pointPrefix, names: [oldName, name])
            try? sequenceStore.save(to: siteDirectory)
            if basicTarget?.id == recordID { basicTarget = entry }
            basicRevision += 1
            reloadProjectMarks()
            captureMessage = "\(oldName) を \(name) に変えました。"
        } catch {
            captureMessage = "点の名前を変えられませんでした。"
        }
    }

    func bookDisplayLabel(_ entry: CoordinateBookEntry) -> String {
        CoordinateBookIdentity.displayLabel(entry, among: basicPoints())
    }

    func aimBasic(name: String, latitude: String, longitude: String, height: String, plane: StakePlane? = nil) {
        guard let latitudeDegrees = Double(latitude), let longitudeDegrees = Double(longitude) else {
            captureMessage = "緯度と経度を数にしてください。"
            return
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        basicTarget = CoordinateBookEntry(
            name: trimmed.isEmpty ? "入力" : trimmed,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            ellipsoidalHeightMeters: Double(height),
            horizontalAccuracyMeters: 0,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date(),
            kind: "設計",
            poleHeightApplied: Double(height) == nil ? nil : true
        )
        stakePlane = plane
        captureMessage = "\(basicTarget.map(bookDisplayLabel) ?? "入力") へ測設します。"
        tab = .map
        followCad()
        refreshPrecisionGate()
    }

    func aimBasic(_ entry: CoordinateBookEntry) {
        basicTarget = entry
        stakePlane = nil
        captureMessage = "\(bookDisplayLabel(entry)) へ測設します。"
        tab = .map
        followCad()
        refreshPrecisionGate()
    }

    func importCoordinateFile(data: Data, filename: String) {
        if drawing.project == nil {
            drawing.createProject(named: "座標")
        }
        if drawing.project == nil, let existing = drawing.projects.first {
            drawing.select(existing)
        }
        guard drawing.project != nil else {
            failSheet("先に現場を作ってください。")
            return
        }
        importBasic(data: data, filename: filename)
        coordinateMessage = bookNote ?? exportMessage
        if trustedZone == nil {
            coordinateZoneChoices = PlaneZoneLabel.pickerZones(site: drawing.zone)
            bookNote = "系を選んでください。奈良の現場は第VI系です。"
            zoneIsExplicit = false
        }
        focusImportedPoints()
    }

    func chooseCoordinateZone(_ zone: Int) {
        guard PlaneRectangular.isKnown(zone) else { return }
        applyExplicitZone(zone)
        coordinateZoneChoices = []
        let count = basicPoints().count
        let note = count > 0 ? Self.readNote(count: count, zone: zone) : PlaneZoneLabel.button(zone)
        bookNote = note
        exportMessage = note
        coordinateMessage = note
    }

    private static func zoneName(_ zone: Int) -> String {
        if zone >= SiteCrsDefinition.firstID { return WorldCrsRegistry.label(zone) }
        return zone == 6 ? "第VI系" : "第\(zone)系"
    }

    private static func placedNote(zone: Int) -> String {
        let name = Self.zoneName(zone)
        return "図面を座標で置きました（\(name)）"
    }

    private static func readNote(count: Int, zone: Int) -> String {
        let name = Self.zoneName(zone)
        return "\(count)点を読みました（\(name)）"
    }

    private func applyExplicitZone(_ zone: Int, source: ZoneSource = .chosen) {
        let step = SiteZoneFlow.applyExplicit(
            siteZone: drawing.zone,
            siteSource: drawing.project?.zoneSource,
            trustedZone: trustedZone,
            requested: zone,
            source: source
        )
        guard step.zone == zone, step.trustedZone == zone else { return }
        guard drawing.noteCommittedZone(zone, source: source) else { return }
        trustedZone = zone
        trustedZoneSource = source
        zoneIsExplicit = SiteZoneFlow.looksConfirmed(source)
    }

    /// 国と座標系の画面で確定した物を、現場の系として覚える。
    func confirmCrs(_ definition: SiteCrsDefinition, geoid: CrsGeoidGrid?) -> Bool {
        guard drawing.confirmCrs(definition, geoid: geoid) else { return false }
        adoptSavedZone()
        coordinateZoneChoices = []
        bookZoneChoices = []
        crsSuggestion = nil
        reloadProjectMarks()
        // 前の系の名前を画面に残さない。
        let label = PlaneZoneLabel.button(definition.id)
        bookNote = label
        exportMessage = label
        coordinateMessage = label
        return true
    }

    /// 地図の「標高 未計算」を押した時に、その場で国のジオイドを足せるか。だめなら国と座標系の画面で決める。
    var canAskHeights: Bool {
        drawing.zone < SiteCrsDefinition.firstID && drawing.project?.zone != nil && reading.position?.isPlottable == true
    }

    func askHeights(_ library: CrsLibrary) {
        guard canAskHeights, let position = reading.position else { return }
        fetchHeights(library, at: position, first: true)
    }

    /// 地図の注記。海外で座標系が決まる前は JGD2024 と出さない。
    var mapPreviewNote: String {
        let decided = zoneIsExplicit || drawing.project?.zone != nil || drawing.zone >= SiteCrsDefinition.firstID
        let overseas: Bool = {
            if crsSuggestion != nil { return true }
            guard let position = reading.position, position.isPlottable else { return false }
            let lat = position.latitudeDegrees
            let lon = position.longitudeDegrees
            return !(lat >= 20 && lat <= 46 && lon >= 122 && lon <= 154.2)
        }()
        return CoordinateText.previewNote(zone: drawing.zone, coordinateSystemDecided: decided, overseas: overseas)
    }

    /// 標高を決めた現場で、持っている範囲の外へ出たら続きを取る。日本の系も、世界の座標系も。1分に1回まで。
    func extendHeights(_ library: CrsLibrary) {
        let world = drawing.zone >= SiteCrsDefinition.firstID
        guard (canAskHeights || world), !fetchingHeights, let held = drawing.heights, let position = reading.position,
              position.isPlottable,
              held.undulation(latitude: position.latitudeDegrees, longitude: position.longitudeDegrees) == nil else { return }
        let now = Date()
        if let asked = heightsAskedAt, now.timeIntervalSince(asked) < 60 { return }
        heightsAskedAt = now
        fetchHeights(library, at: position, first: false)
    }

    private func fetchHeights(_ library: CrsLibrary, at position: GeodeticPosition, first: Bool) {
        guard !fetchingHeights, let project = drawing.project?.id else { return }
        let held = drawing.heights
        let latitude = position.latitudeDegrees
        let longitude = position.longitudeDegrees
        fetchingHeights = true
        Task { [weak self] in
            defer { self?.fetchingHeights = false }
            if library.geoids == nil { await library.refresh() }
            let world = await MainActor.run { self?.drawing.zone ?? 0 >= SiteCrsDefinition.firstID }
            if world {
                guard let held else { return }
                let grid = await library.geoid(for: held.geoid, latitude: latitude, longitude: longitude)
                guard let self, self.drawing.project?.id == project else { return }
                guard let grid else {
                    if first { self.captureMessage = "標高のデータを取得できませんでした。電波の良い所でもう一度押してください。" }
                    return
                }
                let grids = (self.drawing.heights?.grids ?? []) + [grid]
                if self.drawing.setHeights(SiteHeights(geoid: held.geoid, grids: grids)), first {
                    self.captureMessage = "\(held.geoid.name)で標高を出しています。"
                }
                return
            }
            let choices = library.geoids?.candidates(iso: "JP", latitude: latitude, longitude: longitude) ?? []
            let info = choices.first { info in
                guard let held else { return info.country == "JP" }
                return info.id == held.geoid.id && (info.sha256 ?? "") == held.geoid.sha256
            }
            var grid: CrsGeoidGrid?
            if let info {
                // 一覧の広さの限りを使う。id だけで組み直すと、1点ずつの配布元では取れない。
                grid = await library.geoid(library.listedGeoid(info.id) ?? info, latitude: latitude, longitude: longitude)
            } else if let held {
                grid = await library.geoid(for: held.geoid, latitude: latitude, longitude: longitude)
            }
            guard let self, self.drawing.project?.id == project, self.drawing.zone < SiteCrsDefinition.firstID else { return }
            guard let info, let grid else {
                if first { self.captureMessage = "標高のデータを取得できませんでした。電波の良い所でもう一度押してください。" }
                return
            }
            let ref = held?.geoid ?? CrsGeoidRef(id: info.id, name: info.name, frame: info.frame ?? "", sha256: info.sha256 ?? "")
            let grids = (self.drawing.heights?.grids ?? []) + [grid]
            if self.drawing.setHeights(SiteHeights(geoid: ref, grids: grids)), first { self.captureMessage = "\(ref.name)で標高を出しています。" }
        }
    }

    /// 最初に観測した位置で、一度だけ国を仮に当てる。日本と、もう系が決まっている現場では何も出さない。
    private func suggestCountry(at position: GeodeticPosition) {
        guard let id = drawing.project?.id, crsSuggestedProject != id else { return }
        guard position.isPlottable, drawing.zone < SiteCrsDefinition.firstID, !zoneIsExplicit else { return }
        crsSuggestedProject = id
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let hit = CrsLibrary.borders.locate(latitude: position.latitudeDegrees, longitude: position.longitudeDegrees).first
            DispatchQueue.main.async {
                guard let self, self.crsSuggestedProject == id, !self.zoneIsExplicit else { return }
                self.crsSuggestion = hit.flatMap { $0.iso == "JP" ? nil : $0 }
            }
        }
    }

    var sameNameOffsetLine: String? {
        guard let selected = selectedControlPoint else { return nil }
        let marks = mapMarks()
        guard let other = SurveyMarkLayer.offsetPartner(of: selected, among: marks) else { return nil }
        let control = SurveyMarkLayer.markShape(selected) == .control ? selected : other
        let observed = SurveyMarkLayer.markShape(selected) == .observed ? selected : other
        return SurveyMarkLayer.sameNameOffset(control: control, observed: observed, zone: drawing.zone)?.line
    }

    var zoneChoiceLabel: String {
        zoneIsExplicit ? PlaneZoneLabel.button(drawing.zone) : "系を選ぶ"
    }

    var mapTargetVisible: Bool {
        guard SurveyBuild.basicMode else { return false }
        return cadStaking || cadPick != nil || basicTarget != nil || selectedControlPoint != nil
    }

    func dismissMapTarget() {
        cancelMapSnap()
        cadStaking = false
        cadPick = nil
        basicTarget = nil
        selectedControlPointID = nil
        stakeoutCamera = false
        precisionStakeout = false
        stakePlane = nil
    }

    /// 図面の頂点へ寄せる。図面全体の交点総当たりはしない。
    func snapDrawingVertex() {
        guard let coordinate = drawing.mapPaths.first?.coordinates.first else { return }
        let latitude = coordinate.latitudeDegrees
        let longitude = coordinate.longitudeDegrees
        let zone = trustedZone ?? drawing.zone
        guard let projected = PlaneRectangular.forward(
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            zone: zone
        ) else { return }
        cancelMapSnap()
        if let document = drawing.document,
           let local = DrawingPlacement.toDrawing(
            easting: projected.eastingMeters,
            northing: projected.northingMeters,
            axis: drawing.axis,
            transform: drawing.activeTransform,
            composesAxis: drawing.activeComposesAxis
           ),
           let hit = DrawingSnap.nearestVertex(in: document, to: local) {
            finishDrawingSnap(hit, document: document, zone: zone)
            return
        }
        let ground = SnapTolerance.groundMeters(
            longitudeDelta: viewport.longitudeDelta,
            latitudeDegrees: latitude,
            screenWidthPoints: 390
        )
        _ = snapControlPoint(latitude: latitude, longitude: longitude, ground: ground, zone: zone)
    }

    func handleMapTap(latitude: Double, longitude: Double, free: Bool, mapWidth: Double = 390) {
        let zone = trustedZone ?? drawing.zone
        guard let projected = PlaneRectangular.forward(
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            zone: zone
        ) else { return }
        let ground = SnapTolerance.groundMeters(
            longitudeDelta: viewport.longitudeDelta,
            latitudeDegrees: latitude,
            screenWidthPoints: mapWidth
        )
        if !free {
            if let document = drawing.document,
               let local = DrawingPlacement.toDrawing(
                easting: projected.eastingMeters,
                northing: projected.northingMeters,
                axis: drawing.axis,
                transform: drawing.activeTransform,
                composesAxis: drawing.activeComposesAxis
               ) {
                let fileScale = drawing.activeTransform.map { abs($0.scale) } ?? document.metersPerUnit
                let reach = SnapTolerance.drawingUnits(
                    groundMeters: ground,
                    metersPerFileUnit: fileScale
                )
                scheduleMapSnap(
                    document: document,
                    local: local,
                    reach: reach,
                    zone: zone,
                    latitude: latitude,
                    longitude: longitude,
                    ground: ground,
                    revision: drawing.mapRevision
                )
                return
            }
            if snapControlPoint(latitude: latitude, longitude: longitude, ground: ground, zone: zone) { return }
        }
        guard free else { return }
        cadPick = CadPick(
            name: "自由点",
            latitude: latitude,
            longitude: longitude,
            eastingMeters: projected.eastingMeters,
            northingMeters: projected.northingMeters,
            zone: zone
        )
    }

    /// 連続タップは世代だけ残す。計算は裏で行い、結果はメインで書く。
    private func scheduleMapSnap(
        document: DrawingDocument,
        local: PlanarPoint,
        reach: Double,
        zone: Int,
        latitude: Double,
        longitude: Double,
        ground: Double,
        revision: Int
    ) {
        cancelMapSnap()
        let generation = mapSnapGeneration
        mapSnapTask = Task.detached(priority: .userInitiated) { [weak self] in
            let hit = DrawingSnap.nearest(in: document, to: local, tolerance: reach)
            if Task.isCancelled { return }
            await MainActor.run { [weak self] in
                guard let self, self.mapSnapGeneration == generation else { return }
                guard self.drawing.mapRevision == revision else { return }
                if let hit {
                    self.finishDrawingSnap(hit, document: document, zone: zone)
                    return
                }
                _ = self.snapControlPoint(latitude: latitude, longitude: longitude, ground: ground, zone: zone)
            }
        }
    }

    private func cancelMapSnap() {
        mapSnapGeneration += 1
        mapSnapTask?.cancel()
        mapSnapTask = nil
    }

    private func finishDrawingSnap(_ hit: DrawingSnapHit, document: DrawingDocument, zone: Int) {
        let plane = DrawingPlacement.toPlane(
            hit.point,
            axis: drawing.axis,
            transform: drawing.activeTransform,
            composesAxis: drawing.activeComposesAxis
        )
        guard let geo = PlaneRectangular.inverse(
            northingMeters: plane.northing,
            eastingMeters: plane.easting,
            zone: zone
        ) else { return }
        let named = label(near: hit.point, in: document).flatMap { StakeTargetNames.isName($0) ? $0 : nil }
        cadPick = CadPick(
            name: named ?? "図面の点",
            latitude: geo.latitudeDegrees,
            longitude: geo.longitudeDegrees,
            snapKind: hit.kind.label,
            eastingMeters: plane.easting,
            northingMeters: plane.northing,
            zone: zone,
            fromSheet: true,
            inBook: bookContains(latitude: geo.latitudeDegrees, longitude: geo.longitudeDegrees)
        )
    }

    /// 同じ所の座標簿の点。測った点も含め、近い点があれば重ねて足さない。
    private func bookContains(latitude: Double, longitude: Double) -> Bool {
        basicPoints().contains {
            abs($0.latitudeDegrees - latitude) < 1e-8 && abs($0.longitudeDegrees - longitude) < 1e-8
        }
    }

    /// 押した図面の点を「図面から出した位置」として座標簿に足す。同じ所にあれば増やさず、測った点は変えない。
    func addCadToBook() {
        guard var pick = cadPick, pick.fromSheet, !pick.inBook else { return }
        guard basicProjectReady(), let project = drawing.project else { return }
        let book = basicPoints()
        if let existing = book.first(where: {
            abs($0.latitudeDegrees - pick.latitude) < 1e-8 && abs($0.longitudeDegrees - pick.longitude) < 1e-8
        }) {
            pick.name = existing.name
            pick.inBook = true
            cadPick = pick
            captureMessage = "\(existing.name) はもう座標簿にあります。"
            return
        }
        let taken = Set(book.map(\.name))
        let named = pick.name == "図面の点" ? nil : pick.name
        let name: String
        if let named, !taken.contains(named) {
            name = named
        } else {
            let base = named.map { "図面\($0)-" } ?? "図面"
            var index = 1
            var candidate = "\(base)\(index)"
            while taken.contains(candidate) {
                index += 1
                candidate = "\(base)\(index)"
            }
            name = candidate
        }
        let entry = CoordinateBookEntry(
            name: name,
            latitudeDegrees: pick.latitude,
            longitudeDegrees: pick.longitude,
            ellipsoidalHeightMeters: nil,
            horizontalAccuracyMeters: 0,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date(),
            kind: "設計",
            source: DrawingBookOrigin.label
        )
        do {
            try ProjectStore.saveCoordinate(entry, projectName: project.name, at: drawing.projectsRoot)
        } catch {
            captureMessage = "座標簿に書けませんでした。空き容量を確かめてください。"
            return
        }
        rememberAddedBookPoint(entry)
        pick.name = name
        pick.inBook = true
        cadPick = pick
        captureMessage = "\(name) を座標簿に足しました（\(DrawingBookOrigin.label)）。高さはありません。"
    }

    /// 図面から足した点が、いまの拾い位置に残っている。
    var cadPickShowsAddedNote: Bool {
        guard let pick = cadPick, pick.fromSheet, pick.inBook else { return false }
        return basicPoints().contains {
            abs($0.latitudeDegrees - pick.latitude) < 1e-8
                && abs($0.longitudeDegrees - pick.longitude) < 1e-8
                && $0.source == DrawingBookOrigin.label
        }
    }

    private func rememberAddedBookPoint(_ entry: CoordinateBookEntry) {
        if let project = drawing.project?.name {
            journal.bookProject = project
            sequenceStore.note(project: project, prefix: pointPrefix, names: [entry.name])
            try? sequenceStore.save(to: siteDirectory)
        }
        try? journal.upsertBook(entry)
        if SurveyBuild.basicMode { basicRevision += 1 }
        reloadProjectMarks()
    }

    private func snapControlPoint(latitude: Double, longitude: Double, ground: Double, zone: Int) -> Bool {
        guard let point = controlPoints.min(by: { lhs, rhs in
            hypot(lhs.latitudeDegrees - latitude, lhs.longitudeDegrees - longitude)
                < hypot(rhs.latitudeDegrees - latitude, rhs.longitudeDegrees - longitude)
        }) else { return false }
        let north = (point.latitudeDegrees - latitude) * 111_320
        let east = (point.longitudeDegrees - longitude) * 111_320 * max(0.2, abs(cos(latitude * .pi / 180)))
        guard (north * north + east * east).squareRoot() <= ground else { return false }
        let held = PlaneRectangular.forward(
            latitudeDegrees: point.latitudeDegrees,
            longitudeDegrees: point.longitudeDegrees,
            zone: zone
        )
        cadPick = CadPick(
            name: point.name,
            latitude: point.latitudeDegrees,
            longitude: point.longitudeDegrees,
            snapKind: "点",
            eastingMeters: held?.eastingMeters,
            northingMeters: held?.northingMeters,
            zone: zone
        )
        return true
    }

    func stakeCadPick() {
        guard let pick = cadPick else { return }
        let plane: StakePlane?
        if let easting = pick.eastingMeters, let northing = pick.northingMeters, let zone = pick.zone {
            plane = StakePlane(easting: easting, northing: northing, zone: zone)
        } else {
            plane = nil
        }
        aimBasic(name: pick.name, latitude: String(pick.latitude), longitude: String(pick.longitude), height: "", plane: plane)
        cadStaking = true
        followCad()
    }

    var cadHeadline: String? {
        guard cadStaking, let lines = basicStakeoutLines else { return nil }
        if lines.distance == "位置を待っています" { return lines.distance }
        if let meters = cadDistanceMeters, meters < 0.03 { return "到達" }
        return "あと \(lines.distance)"
    }

    var cadHint: String {
        guard let position = navigationReading.position, position.isPlottable,
              let target = basicTarget,
              let guide = stakeGuide(from: position, to: target) else { return "" }
        if let close = closeReadout(for: position, guide: guide) {
            if close.northUp { return "\(close.forwardText)　\(close.rightText)　北基準" }
            return "\(close.forwardText)　\(close.rightText)"
        }
        if let heading = position.headingDegrees ?? position.courseDegrees {
            let rad = (heading - guide.azimuthDegrees) * .pi / 180
            let forward = cos(rad)
            let right = sin(rad)
            if abs(forward) >= abs(right) { return forward >= 0 ? "前へ" : "後ろへ" }
            return right >= 0 ? "右へ" : "左へ"
        }
        if abs(guide.northMeters) >= abs(guide.eastMeters) {
            return guide.northMeters >= 0 ? "北へ" : "南へ"
        }
        return guide.eastMeters >= 0 ? "東へ" : "西へ"
    }

    var cadDistanceMeters: Double? {
        guard let position = navigationReading.position, position.isPlottable, let target = basicTarget,
              let guide = stakeGuide(from: position, to: target) else { return nil }
        return guide.distanceMeters
    }

    /// スナップした目標は、保持した東・北をそのまま使う。
    private func stakeGuide(from position: GeodeticPosition, to target: CoordinateBookEntry) -> BasicStakeoutGuide? {
        let plane = stakePlane?.zone == drawing.zone ? stakePlane : nil
        let delivered = deliveredPosition(position)
        return BasicStakeout.guide(
            from: delivered,
            to: target,
            zone: drawing.zone,
            targetEasting: plane?.easting,
            targetNorthing: plane?.northing,
            currentOrthometric: currentOrthometric(delivered),
            designOrthometric: target.orthometricHeightMeters,
            currentOrthometricSource: currentOrthometric(delivered) == nil ? nil : "kbm",
            designOrthometricSource: target.orthometricHeightMeters == nil ? nil : "kbm",
            currentGroundReady: currentGroundReady
        )
    }

    private func label(near point: PlanarPoint, in document: DrawingDocument) -> String? {
        var best: (String, Double)?
        for entity in document.entities {
            guard case let .text(origin, string, _, _) = entity.primitive else { continue }
            let distance = origin.distance(to: point)
            if distance <= 3, best == nil || distance < best!.1 {
                best = (string, distance)
            }
        }
        return best?.0
    }

    private func followCad() {
        guard let target = basicTarget else {
            stakeoutCamera = false
            return
        }
        stakeoutCamera = true
        followUser = false
        guard let position = navigationReading.position, position.isPlottable else {
            viewport = MapViewport(
                centerLatitude: target.latitudeDegrees,
                centerLongitude: target.longitudeDegrees,
                latitudeDelta: 0.004,
                longitudeDelta: 0.004
            )
            return
        }
        let south = min(position.latitudeDegrees, target.latitudeDegrees)
        let north = max(position.latitudeDegrees, target.latitudeDegrees)
        let west = min(position.longitudeDegrees, target.longitudeDegrees)
        let east = max(position.longitudeDegrees, target.longitudeDegrees)
        let midLatitude = (south + north) / 2
        let cosine = max(0.2, abs(cos(midLatitude * .pi / 180)))
        let minimumLatitude = 20.0 / 111_320
        let minimumLongitude = 20.0 / (111_320 * cosine)
        let latitudeDelta = max((north - south) * 1.8, minimumLatitude)
        let longitudeDelta = max((east - west) * 1.8, minimumLongitude)
        viewport = MapViewport(
            centerLatitude: midLatitude - latitudeDelta * 0.18,
            centerLongitude: (west + east) / 2,
            latitudeDelta: latitudeDelta,
            longitudeDelta: longitudeDelta
        )
    }

    func stakeSelectedControlPoint() {
        guard let point = selectedControlPoint else {
            captureMessage = "先に点を選んでください。"
            return
        }
        let marks = mapMarks()
        let catalog = marks.filter { SurveyMarkLayer.markShape($0) == .control }
        let book = marks.filter { SurveyMarkLayer.markShape($0) == .observed }
        let explicit = point.id.hasPrefix("book-") ? point.id : nil
        let target = SurveyMarkLayer.defaultTarget(
            catalog: catalog,
            book: book,
            name: point.name,
            explicitBookID: explicit
        ) ?? point
        if let recordID = SurveyMarkLayer.recordID(fromMarkID: target.id),
           let entry = basicPoints().first(where: { $0.id == recordID }) {
            aimBasic(entry)
        } else {
            aimBasic(
                name: target.mapLabel,
                latitude: String(target.latitudeDegrees),
                longitude: String(target.longitudeDegrees),
                height: ""
            )
        }
        tab = .map
    }

    private func focusImportedPoints() {
        let marks = projectMarks.isEmpty ? controlPoints : projectMarks
        guard !marks.isEmpty else { return }
        var south = marks.map(\.latitudeDegrees).min() ?? 0
        var north = marks.map(\.latitudeDegrees).max() ?? 0
        var west = marks.map(\.longitudeDegrees).min() ?? 0
        var east = marks.map(\.longitudeDegrees).max() ?? 0
        let padLatitude = max((north - south) * 0.35, 0.0012)
        let padLongitude = max((east - west) * 0.35, 0.0012)
        south -= padLatitude
        north += padLatitude
        west -= padLongitude
        east += padLongitude
        followUser = false
        viewport = MapViewport(
            centerLatitude: (south + north) / 2,
            centerLongitude: (west + east) / 2,
            latitudeDelta: max(north - south, 0.002),
            longitudeDelta: max(east - west, 0.002)
        )
        visibleBounds = GeoBounds(south: south, west: west, north: north, east: east)
        refreshVisibleControlPoints()
        tab = .map
    }

    var basicStakeoutLine: String? {
        basicStakeoutLines.map { "\($0.zone) \($0.name) \($0.distance) \($0.north) \($0.east) \($0.height)" }
    }

    var basicStakeoutLines: StakeoutLines? {
        guard SurveyBuild.basicMode, let target = basicTarget else { return nil }
        let height = stakeoutHeightLine(for: target)
        guard zoneIsExplicit else {
            return StakeoutLines(
                zone: "系を選んでください",
                name: bookDisplayLabel(target),
                distance: "奈良の現場は第VI系です。",
                north: "",
                east: "",
                height: height
            )
        }
        let zone = PlaneZoneLabel.button(drawing.zone)
        guard let position = navigationReading.position, position.isPlottable,
              let guide = stakeGuide(from: position, to: target) else {
            return StakeoutLines(zone: zone, name: bookDisplayLabel(target), distance: "位置を待っています", north: "", east: "", height: height)
        }
        let close = closeReadout(for: position, guide: guide)
        let north = Self.offsetText(guide.northMeters, positive: "北", negative: "南")
        var east = Self.offsetText(guide.eastMeters, positive: "東", negative: "西")
        if close?.northUp == true { east += "　北基準" }
        return StakeoutLines(
            zone: zone,
            name: bookDisplayLabel(target),
            distance: Self.horizontalText(guide.distanceMeters),
            north: north,
            east: east,
            height: height
        )
    }

    /// 切り盛りか「高さは未確認」か、どちらか一方。系が未選択でも同じ判定にする。
    private func stakeoutHeightLine(for target: CoordinateBookEntry) -> String {
        guard let position = navigationReading.position else { return "高さは未確認" }
        let delivered = deliveredPosition(position)
        return CoordinateText.cutFill(
            current: stakeoutHeightDifference(current: delivered, target: target),
            design: 0
        ) ?? "高さは未確認"
    }

    func refreshPrecisionGate() {
        guard basicTarget != nil, let meters = cadDistanceMeters else {
            if precisionStakeout { precisionStakeout = false }
            return
        }
        let next = CloseStakeout.engage(precisionStakeout, distanceMeters: meters)
        if next != precisionStakeout { precisionStakeout = next }
    }

    /// 精密画面。1 m 以内は前後左右。北基準は向きが無いときだけ。
    var precisionReadout: PrecisionReadout? {
        guard precisionStakeout, let target = basicTarget, let position = navigationReading.position, position.isPlottable,
              let guide = stakeGuide(from: position, to: target),
              let close = CloseStakeout.readout(
                northMeters: guide.northMeters,
                eastMeters: guide.eastMeters,
                heightMeters: guide.heightMeters,
                azimuthDegrees: guide.azimuthDegrees,
                distanceMeters: guide.distanceMeters,
                courseDegrees: position.courseDegrees,
                headingDegrees: position.headingDegrees
              ) else { return nil }
        let shown = deliveredPosition(position)
        let here = PlaneRectangular.forward(
            latitudeDegrees: shown.latitudeDegrees,
            longitudeDegrees: shown.longitudeDegrees,
            zone: drawing.zone
        )
        let northing = here.map { "X \(FixedNumber.string($0.northingMeters, fractionDigits: 2))" } ?? "X —"
        let easting = here.map { "Y \(FixedNumber.string($0.eastingMeters, fractionDigits: 2))" } ?? "Y —"
        let height = "\(CoordinateText.ellipsoidalHeight(shown.ellipsoidalHeightMeters))　\(CoordinateText.siteHeight(shown, zone: drawing.zone))"
        return PrecisionReadout(close: close, xText: northing, yText: easting, zText: height)
    }

    private func closeReadout(for position: GeodeticPosition, guide: BasicStakeoutGuide) -> CloseStakeout.Readout? {
        guard CloseStakeout.engage(precisionStakeout, distanceMeters: guide.distanceMeters) else { return nil }
        return CloseStakeout.readout(
            northMeters: guide.northMeters,
            eastMeters: guide.eastMeters,
            heightMeters: guide.heightMeters,
            azimuthDegrees: guide.azimuthDegrees,
            distanceMeters: guide.distanceMeters,
            courseDegrees: position.courseDegrees,
            headingDegrees: position.headingDegrees
        )
    }

    /// 標高どうし、または楕円体高どうし。基準がそろわないときは高さは未確認。
    /// 詳細行と同じ文にして、盛りと未確認を同時に出さない。
    var stakeoutCutFill: String? {
        guard let target = basicTarget, navigationReading.position != nil else { return nil }
        return stakeoutHeightLine(for: target)
    }

    /// ポールは確認済みのとき、下レーザーは測った距離があるときだけ地上高。
    private var currentGroundReady: Bool {
        instrument.antennaToGroundMeters != nil
    }

    private func stakeoutHeightDifference(current delivered: GeodeticPosition, target: CoordinateBookEntry) -> Double? {
        let currentHeight = currentOrthometric(delivered)
        return CoordinateText.stakeoutDifference(
            currentEllipsoidal: delivered.ellipsoidalHeightMeters,
            currentOrthometric: currentHeight,
            designEllipsoidal: target.ellipsoidalHeightMeters,
            designOrthometric: target.orthometricHeightMeters,
            currentOrthometricSource: currentHeight == nil ? nil : "kbm",
            designOrthometricSource: target.orthometricHeightMeters == nil ? nil : "kbm",
            currentGroundReady: currentGroundReady,
            designGroundApplied: target.poleHeightApplied
        )
    }

    /// 測設の標高は KBM だけ。ジオイドの標高とは混ぜない。
    private func currentOrthometric(_ delivered: GeodeticPosition) -> Double? {
        guard let separation = deliverySetup.acceptedKBM,
              let ellipsoidal = delivered.ellipsoidalHeightMeters,
              ellipsoidal.isFinite else { return nil }
        return ellipsoidal - separation
    }

    private static func horizontalText(_ meters: Double) -> String {
        let magnitude = abs(meters)
        if magnitude < 1 {
            return String(format: "%.0f cm", magnitude * 100)
        }
        if magnitude >= 1000 {
            return String(format: "%.2f km", magnitude / 1000)
        }
        return String(format: "%.2f m", magnitude)
    }

    private static func offsetText(_ meters: Double, positive: String, negative: String) -> String {
        let word = meters < 0 ? negative : positive
        let magnitude = abs(meters)
        if magnitude < 1 {
            return String(format: "%@ %.0f cm", word, magnitude * 100)
        }
        return String(format: "%@ %.2f m", word, magnitude)
    }

    @discardableResult
    func recordStake() -> Bool {
        if rawCaptureStatus == "記録中" { rawCaptureStatus = "停止" }
        endRawCapture()
        guard basicProjectReady() else { return false }
        guard let target = basicTarget else {
            captureMessage = "先に測設する座標を選んでください。"
            return false
        }
        guard let position = reading.position, position.isPlottable, position.hasValidHorizontalAccuracy else {
            captureMessage = "位置が無いので残せません。"
            return false
        }
        if instrument.complianceEnabled {
            let duration = epochWatch.duration(at: position.timestamp) ?? 0
            if !PrecisionGate.complianceAllowsStart(fix: position.fixQuality == .rtkFix, durationSeconds: duration) {
                captureMessage = "準拠モードは FIX が 10 秒以上のときだけ仮置きできます。"
                return false
            }
        }
        guard let guide = stakeGuide(from: position, to: target) else {
            captureMessage = "目標までの距離を出せません。"
            return false
        }
        guard let name = nextPointName else {
            captureMessage = "点名の頭は、空や見えない文字を除いて30文字までにしてください。"
            return false
        }
        var condition = ObservationCondition.snapshot(
            position: position,
            stage: stageTransition.stage,
            durationSeconds: epochWatch.duration(at: position.timestamp),
            epochCount: epochWatch.count,
            stature: stature,
            sight: liveSight
        )
        annotate(&condition, position: position)
        let observation = FieldObservation(
            name: name,
            workID: "stakeout",
            captured: position,
            condition: condition
        )
        store(observation)
        let height = guide.heightMeters.map { String(format: "%+.3f", $0) } ?? "—"
        let result = String(
            format: "%@を仮置きしました。ΔX %+.3f ΔY %+.3f ΔH %@",
            name, guide.eastMeters, guide.northMeters, height
        )
        stakeResult = result
        captureMessage = result
        return true
    }

    func compareScale(drawingMeters: Double?, measuredMeters: Double?) {
        guard let drawingMeters, let measuredMeters,
              let result = ScaleCheck.compare(drawingMeters: drawingMeters, measuredMeters: measuredMeters) else {
            scaleMessage = "2つの距離を、0より大きい数で入れてください。"
            return
        }
        let millimetres = result.differenceMeters * 1000
        let ratio = result.ratio > 0 ? Int((1 / result.ratio).rounded()) : 0
        scaleMessage = String(
            format: "%@。差 %+.1f mm。1/%d。",
            result.passed ? "合格" : "不合格",
            millimetres,
            ratio
        )
    }

    func addLocalizeDraft(name: String, designEast: Double?, designNorth: Double?, measuredEast: Double?, measuredNorth: Double?) {
        guard let designEast, let designNorth, let measuredEast, let measuredNorth else {
            localizeMessage = "設計と測定の東西南北を数で入れてください。"
            return
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        localizeDrafts.append(LocalizeDraft(
            name: trimmed.isEmpty ? "点\(localizeDrafts.count + 1)" : trimmed,
            designEast: designEast,
            designNorth: designNorth,
            measuredEast: measuredEast,
            measuredNorth: measuredNorth
        ))
        localizeMessage = "\(localizeDrafts.count)点たまりました。3点以上で合わせます。"
    }

    func runLocalize() {
        guard localizeDrafts.count >= PrecisionGate.minimumKnownPoints else {
            localizeMessage = "既知点が3点に足りません。いま \(localizeDrafts.count) 点。"
            return
        }
        let pairs = localizeDrafts.map {
            (source: PlanarPoint(x: $0.measuredEast, y: $0.measuredNorth), target: PlanarPoint(x: $0.designEast, y: $0.designNorth))
        }
        guard let fit = SiteLocalize.fit(pairs) else {
            localizeMessage = "点が重なっているので、合わせられません。"
            return
        }
        siteLocalization = fit.transform
        if let name = drawing.project?.name {
            try? ProjectStore.saveLocalization(
                SiteLocalizationRecord(zone: drawing.zone, transform: fit.transform),
                projectName: name,
                at: drawing.projectsRoot
            )
        }
        localizeMessage = String(format: "合わせました。残差 %.1f mm。縮尺は1のまま。", fit.rmsMeters * 1000)
    }

    func clearLocalize() {
        siteLocalization = nil
        if let name = drawing.project?.name {
            ProjectStore.clearLocalization(projectName: name, at: drawing.projectsRoot)
        }
        localizeMessage = "合わせを外しました。"
    }

    func refreshCadPoints() -> [NamedStakePoint] {
        var byName: [String: NamedStakePoint] = [:]
        for point in controlPoints where StakeTargetNames.isName(point.name) {
            byName[point.name] = NamedStakePoint(
                id: point.id,
                name: point.name,
                latitude: point.latitudeDegrees,
                longitude: point.longitudeDegrees,
                distance: ""
            )
        }
        if let document = drawing.document {
            let zone = trustedZone ?? drawing.zone
            for entity in document.entities {
                guard case let .point(vertex) = entity.primitive else { continue }
                guard let name = label(near: vertex, in: document), StakeTargetNames.isName(name) else { continue }
                if byName[name] != nil { continue }
                let plane = drawing.axis.plane(drawingX: vertex.x, drawingY: vertex.y)
                guard let geo = PlaneRectangular.inverse(
                    northingMeters: plane.northing,
                    eastingMeters: plane.easting,
                    zone: zone
                ) else { continue }
                byName[name] = NamedStakePoint(
                    id: "point-\(name)",
                    name: name,
                    latitude: geo.latitudeDegrees,
                    longitude: geo.longitudeDegrees,
                    distance: ""
                )
            }
        }
        let here = navigationReading.position
        var list = Array(byName.values)
        for index in list.indices {
            list[index].distance = Self.distanceText(
                from: here,
                latitude: list[index].latitude,
                longitude: list[index].longitude
            )
            list[index].meters = Self.distanceMeters(
                from: here,
                latitude: list[index].latitude,
                longitude: list[index].longitude
            )
        }
        list.sort {
            if $0.meters != $1.meters { return $0.meters < $1.meters }
            return $0.name < $1.name
        }
        cadMessage = list.isEmpty
            ? "点名のある測点がありません。地図の図面をタップして測設します。"
            : "点名のある測点が\(list.count)点あります。地図の図面をタップして測設します。"
        return list
    }

    func aimNamedStakePoint(_ point: NamedStakePoint) {
        aimBasic(
            name: point.name,
            latitude: String(point.latitude),
            longitude: String(point.longitude),
            height: ""
        )
        cadPick = CadPick(name: point.name, latitude: point.latitude, longitude: point.longitude)
        cadStaking = true
        cadMessage = "\(point.name) へ測設します。"
        tab = .map
        followCad()
    }

    private static func distanceMeters(from position: GeodeticPosition?, latitude: Double, longitude: Double) -> Double {
        guard let position, position.isPlottable,
              let gap = GRS80Geodesic.inverse(
                latitude1: position.latitudeDegrees,
                longitude1: position.longitudeDegrees,
                latitude2: latitude,
                longitude2: longitude
              ) else { return .greatestFiniteMagnitude }
        return gap.distanceMeters
    }

    private static func distanceText(from position: GeodeticPosition?, latitude: Double, longitude: Double) -> String {
        let meters = distanceMeters(from: position, latitude: latitude, longitude: longitude)
        guard meters < .greatestFiniteMagnitude else { return "" }
        return horizontalText(meters)
    }

    func restoreExportedBook() {
        guard let project = drawing.project else {
            exportMessage = "先に現場を作ってください。"
            return
        }
        if let folder = try? ProjectStore.exportDirectory(projectName: project.name, at: drawing.projectsRoot),
           let file = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter({ ["csv", "sima"].contains($0.pathExtension.lowercased()) })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            .last,
           let data = try? Data(contentsOf: file) {
            importBasic(data: data, filename: file.lastPathComponent)
            return
        }
        guard let url = exportURL, let data = try? Data(contentsOf: url) else {
            exportMessage = "先にデータを書き出してください。"
            return
        }
        if url.pathExtension.lowercased() == "json" {
            restoreBasicBackup(data: data)
        } else {
            importBasic(data: data, filename: url.lastPathComponent)
        }
    }

    private var didLoadUITestDrawing = false

    /// `-uitestDrawing n` のとき、その番号の試験図面を1回だけ読む。
    private func loadUITestDrawingIfRequested() {
        guard !didLoadUITestDrawing else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uitestDrawing"),
              args.indices.contains(flag + 1),
              let step = Int(args[flag + 1]) else { return }
        didLoadUITestDrawing = true
        uiTestDrawingStep = step - 1
        tab = .map
        showNextUITestDrawing()
    }

    /// 東京付近の座標を、わざと 1 系で開く試験図面。
    private static let wrongZoneSample = """
    0
    SECTION
    2
    HEADER
    9
    $ACADVER
    1
    AC1021
    9
    $INSUNITS
    70
    6
    0
    ENDSEC
    0
    SECTION
    2
    ENTITIES
    0
    LINE
    8
    図
    10
    -5992.920
    20
    -35363.238
    11
    -5982.920
    21
    -35363.238
    0
    ENDSEC
    0
    EOF
    """

    /// 試験の図面を順に読む。1、2、3、生成した 5、壊れた 6。
    func showNextUITestDrawing() {
        if drawing.project == nil {
            drawing.createProject(named: "図面試験")
        }
        guard drawing.project != nil else {
            uiTestDrawingStatus = drawing.message ?? "現場を作れません"
            return
        }
        uiTestDrawingStep += 1
        let step = uiTestDrawingStep
        let data: Data
        let fileName: String
        let zone: Int?
        let axis: DrawingAxis?
        switch step {
        case 1:
            let sidecar = DrawingSidecar.load(UITestDrawingBytes.irabuMeta)
            data = UITestDrawingBytes.irabu
            fileName = "1_irabu_xvi_utf8.dxf"
            zone = sidecar?.zone
            axis = sidecar?.drawingAxis
        case 2:
            data = UITestDrawingBytes.nagoya
            fileName = "2_nagoya_vii_ac1021_ansi932.dxf"
            zone = 7
            axis = .cadEastNorth
        case 3:
            data = UITestDrawingBytes.millimetres
            fileName = "3_site_local_mm.dxf"
            zone = nil
            axis = nil
        case 4:
            data = Data()
            fileName = "5_heavy_vii_150k_lines.dxf"
            zone = HeavyDrawingFixture.zone
            axis = .cadEastNorth
        case 6:
            data = Data()
            fileName = "empty.dxf"
            zone = nil
            axis = nil
        case 7:
            data = Data(Self.wrongZoneSample.utf8)
            fileName = "wrong-zone.dxf"
            zone = 1
            axis = .cadEastNorth
        case 8, 9, 10, 11, 12, 13:
            data = UITestDrawingBytes.sfig
            fileName = "7_local_origin_mm_sfig.sfc"
            zone = 2
            axis = .cadEastNorth
        default:
            data = UITestDrawingBytes.broken
            fileName = "6_broken.dxf"
            zone = nil
            axis = nil
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let bytes = step == 4 ? HeavyDrawingFixture.makeDXF() : data
            let parsed = Result { try DrawingImport.load(bytes, fileName: fileName) }
            DispatchQueue.main.async {
                self.tab = .map
                switch parsed {
                case let .success(document):
                    var note = self.drawing.installParsed(
                        document,
                        data: bytes,
                        fileName: fileName,
                        zone: zone,
                        axis: axis
                    )
                    if step == 9 || (10...13).contains(step), let survey = try? SFCParser.open(bytes),
                       let fit = SFCPointFit.align(document: survey.document, book: survey.book) {
                        self.drawing.placeAligned(survey.document, transform: fit.transform, zone: 2)
                        note = note.replacingOccurrences(of: "仮置き。", with: "")
                        note += "点名で合わせました。残差 \(String(format: "%.3f", fit.rmsMeters)) m。"
                    }
                    if step == 7 {
                        let warning = ZoneAdvisor.placement(
                            drawingX: -5992.920,
                            drawingY: -35363.238,
                            zone: 1,
                            axis: .cadEastNorth,
                            referenceLatitude: 35.681236,
                            referenceLongitude: 139.767125,
                            referenceName: "現在地"
                        )
                        if let message = warning.message { note += message }
                    }
                    self.uiTestDrawingStatus = note
                    self.frameMapToDrawing()
                    if let zoom = Self.previewZoom(step) {
                        self.applyPreviewZoom(zoom)
                    }
                case let .failure(error):
                    self.uiTestDrawingStatus = (error as? DXFError)?.description ?? "図面を読めませんでした。"
                }
            }
        }
    }

    private static func previewZoom(_ step: Int) -> Int? {
        switch step {
        case 10: return 5
        case 11: return 14
        case 12: return 18
        case 13: return MapTileOverzoom.appMaxZoom
        default: return nil
        }
    }

    private func applyPreviewZoom(_ zoom: Int) {
        let longitude = MapZoom.longitudeDelta(forZoom: zoom, screenWidthPoints: 390)
        var latitude = viewport.centerLatitude
        var centerLongitude = viewport.centerLongitude
        if zoom >= MapTileOverzoom.providerMaxZoom, let corner = drawing.mapPaths.first?.coordinates.first {
            latitude = corner.latitudeDegrees
            centerLongitude = corner.longitudeDegrees
        }
        let cosine = max(0.2, abs(cos(latitude * .pi / 180)))
        let latitudeDelta = longitude * cosine
        followUser = false
        viewport = MapViewport(
            centerLatitude: latitude - latitudeDelta * 0.15,
            centerLongitude: centerLongitude,
            latitudeDelta: latitudeDelta,
            longitudeDelta: longitude
        )
    }

    private func frameMapToDrawing() {
        if let bounds = drawing.mapIndex.bounds {
            followUser = false
            let latitude = max(bounds.north - bounds.south, 0.002) * 1.8
            let longitude = max(bounds.east - bounds.west, 0.002) * 1.8
            viewport = MapViewport(
                centerLatitude: (bounds.south + bounds.north) / 2,
                centerLongitude: (bounds.west + bounds.east) / 2,
                latitudeDelta: latitude,
                longitudeDelta: longitude
            )
            return
        }
        var south = Double.greatestFiniteMagnitude
        var north = -Double.greatestFiniteMagnitude
        var west = Double.greatestFiniteMagnitude
        var east = -Double.greatestFiniteMagnitude
        var any = false
        for path in drawing.mapPaths {
            for coordinate in path.coordinates {
                any = true
                south = min(south, coordinate.latitudeDegrees)
                north = max(north, coordinate.latitudeDegrees)
                west = min(west, coordinate.longitudeDegrees)
                east = max(east, coordinate.longitudeDegrees)
            }
        }
        guard any else { return }
        followUser = false
        viewport = MapViewport(
            centerLatitude: (south + north) / 2,
            centerLongitude: (west + east) / 2,
            latitudeDelta: max(north - south, 0.002) * 1.8,
            longitudeDelta: max(east - west, 0.002) * 1.8
        )
    }

    func refreshProjectSheet() {
        guard let name = drawing.project?.name else {
            projectSheet = nil
            return
        }
        projectSheet = ProjectStore.loadSheet(projectName: name, at: drawing.projectsRoot)
    }

    func importProjectSheet(data: Data, fileName: String, sidecar: Data? = nil, books: [(Data, String)] = []) {
        guard drawing.project?.name != nil else {
            sheetMessage = "先に現場を作ってください。"
            projectSheet = nil
            return
        }
        let kind = Self.sheetKind(fileName: fileName, data: data)
        guard kind != "unknown" else {
            sheetMessage = "\(fileName) は図面として読めません。PDF、画像、DXF、SFC を選んでください。"
            return
        }
        let sidecarWasAttached = sidecar != nil
        let meta = (sidecar ?? heldSidecarData).flatMap(DrawingSidecar.load)
        if kind == "dxf" || kind == "sfc" {
            sheetMessage = "図面を読んでいます。"
            DispatchQueue.global(qos: .userInitiated).async {
                let parsed = Result { try DrawingImport.load(data, fileName: fileName) }
                DispatchQueue.main.async {
                    self.finishDrawingSheet(
                        parsed,
                        data: data,
                        fileName: fileName,
                        kind: kind,
                        meta: meta,
                        books: books,
                        sidecarWasAttached: sidecarWasAttached
                    )
                }
            }
            return
        }
        storeLooseSheet(data: data, fileName: fileName, kind: kind, note: nil)
        importBooks(books)
    }

    func failSheet(_ reason: String) {
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        sheetMessage = text.isEmpty ? "図面を読めませんでした。" : text
    }

    func holdSidecar(_ data: Data) {
        heldSidecarData = data
        guard let sidecar = DrawingSidecar.load(data), let zone = sidecar.zone else { return }
        let held = SheetZoneGate.hold(trustedZone: trustedZone, trustedSource: trustedZoneSource, sidecarZone: zone)
        trustedZone = held.trustedZone
        trustedZoneSource = held.trustedSource
        sheetZoneCandidate = held.candidateZone
        sheetZoneSource = held.candidateSource
        sheetMessage = "\(zone)系（EPSG \(sidecar.epsg)）を覚えました。図面を選んでください。"
    }

    func acceptSheetZone(_ zone: Int) {
        guard let pending = pendingSheet, PlaneRectangular.isKnown(zone) else { return }
        stageForPlacement(pending, zone: zone, source: .chosen)
    }

    func placeImportedSheet() {
        guard let pending = pendingSheet else {
            failSheet("置く図面がありません。先に図面を読んでください。")
            return
        }
        let declared = pending.declaredZone ?? sheetZoneCandidate
        let declaredSource = pending.declaredSource ?? sheetZoneSource
        let decision = SheetZoneGate.place(
            siteZone: drawing.zone,
            siteSource: drawing.project?.zoneSource,
            trustedZone: trustedZone,
            trustedSource: trustedZoneSource,
            declaredZone: declared,
            declaredSource: declaredSource
        )
        guard decision.placed else {
            canPlaceOnSite = false
            if let notice = decision.notice {
                drawing.presentZoneConflict(notice)
                sheetMessage = notice
            }
            return
        }
        let zone = decision.zone
        let source = decision.source ?? SiteZoneFlow.placeSource(trusted: trustedZoneSource)
        let applied = drawing.noteCommittedZone(zone, source: source)
        guard applied else {
            canPlaceOnSite = false
            if let notice = drawing.zoneConflict {
                sheetMessage = notice
            }
            return
        }
        trustedZone = zone
        trustedZoneSource = source
        zoneIsExplicit = SiteZoneFlow.looksConfirmed(source)
        let books = pending.books
        let census = pending.document.importCensus
        pendingSheet = nil
        canPlaceOnSite = false
        placeDrawing(pending, zone: zone, axis: pending.axis)
        importBooks(books)
        frameMapToSurvey()
        if sheetUsesCoordinates {
            sheetMessage = Self.placedNote(zone: zone) + "\n" + census
        }
    }

    func useDeclaredSheetZone() {
        guard let pending = pendingSheet, let declared = pending.declaredZone else {
            drawing.adoptAlignmentZone()
            return
        }
        guard drawing.noteCommittedZone(declared, source: .chosen) else { return }
        trustedZone = declared
        trustedZoneSource = .chosen
        zoneIsExplicit = true
        drawing.clearZoneConflict()
        let books = pending.books
        let census = pending.document.importCensus
        pendingSheet = nil
        canPlaceOnSite = false
        placeDrawing(pending, zone: declared, axis: pending.axis)
        importBooks(books)
        frameMapToSurvey()
        if sheetUsesCoordinates {
            sheetMessage = Self.placedNote(zone: declared) + "\n" + census
        }
    }

    func declineDeclaredSheetZone() {
        pendingSheet = nil
        canPlaceOnSite = false
        drawing.clearZoneConflict()
        sheetMessage = "現場の系のままにします。図面は置いていません。"
    }

    enum ReturnedImport {
        case imported(String)
        case needsZone
        case failed(String)
    }

    /// サーバーから返った一覧を座標簿へ入れる。CSV には直さず、元のファイルも書き換えない。同じ名前の点は入れない。
    func importReturnedCoordinates(_ list: ZumenReturnedList, chosenZone: Int? = nil) -> ReturnedImport {
        guard let project = drawing.project else { return .failed("先に現場を選んでください。") }
        if list.points.isEmpty { return .failed(ZumenCopy.emptyReturnedList) }
        if !list.countMatches { return .failed(ZumenCopy.countMismatch) }
        let zone: Int
        if let returned = list.zone, PlaneRectangular.isKnown(returned) {
            if let conflict = ZumenZoneGate.conflict(returned: returned, site: trustedZone, siteChosen: zoneIsExplicit) {
                return .failed(conflict)
            }
            zone = returned
        } else if zoneIsExplicit, let trustedZone {
            zone = trustedZone
        } else if let chosenZone, PlaneRectangular.isKnown(chosenZone) {
            zone = chosenZone
        } else {
            bookZoneChoices = PlaneRectangular.zones.map(\.number)
            bookNote = ZumenCopy.chooseZone
            exportMessage = bookNote
            return .needsZone
        }
        let entries = list.bookEntries(zone: zone)
        if entries.isEmpty { return .failed(ZumenCopy.emptyReturnedList) }
        let existing = basicPoints()
        let prepared = ZumenBookImport.prepare(entries: entries, existing: existing)
        do {
            if !prepared.added.isEmpty {
                try ProjectStore.saveCoordinates(prepared.added, projectName: project.name, at: drawing.projectsRoot)
                for entry in prepared.added {
                    try? journal.upsertBook(entry)
                }
            }
        } catch {
            return .failed("読み込めませんでした。")
        }
        if list.zone != nil, !zoneIsExplicit {
            applyExplicitZone(zone, source: .chosen)
        } else if chosenZone != nil {
            applyExplicitZone(zone, source: .chosen)
        }
        bookZoneChoices = []
        basicRevision += 1
        reloadProjectMarks()
        var parts: [String] = []
        if prepared.added.isEmpty {
            parts.append(ZumenCopy.nothingAdded)
        } else {
            parts.append(ZumenCopy.addedPoints(prepared.added, among: existing))
        }
        if !prepared.skippedNames.isEmpty {
            parts.append(ZumenCopy.skippedNames(prepared.skippedNames))
        }
        let note = parts.joined(separator: "。")
        bookNote = note
        exportMessage = note
        return .imported(note)
    }

    func acceptBookZone(_ zone: Int) {
        guard PlaneRectangular.isKnown(zone) else { return }
        guard let pending = pendingBook else {
            bookZoneChoices = []
            chooseCoordinateZone(zone)
            return
        }
        bookZoneChoices = []
        pendingBook = nil
        commitPlaneBook(pending.data, filename: pending.filename, zone: zone, adoptZone: true, source: .chosen)
    }

    private func finishDrawingSheet(
        _ parsed: Result<DrawingDocument, Error>,
        data: Data,
        fileName: String,
        kind: String,
        meta: DrawingSidecar?,
        books: [(Data, String)],
        sidecarWasAttached: Bool = false
    ) {
        switch parsed {
        case let .failure(error):
            let reason = (error as? DXFError)?.description
                ?? (error as? SFCError)?.description
                ?? error.localizedDescription
            sheetUsesCoordinates = false
            sheetMessage = "\(fileName) を読めませんでした。\(reason)"
        case let .success(document):
            // 世界の座標系で確定した現場では、図面の値をその座標系で読む。日本の系の推定は使わない。
            if meta?.zone == nil, drawing.zone >= SiteCrsDefinition.firstID {
                stageForPlacement(
                    PendingDrawingSheet(data: data, fileName: fileName, document: document, kind: kind, axis: meta?.drawingAxis ?? .cadEastNorth, books: books),
                    zone: drawing.zone,
                    source: .chosen,
                    sidecarWasAttached: sidecarWasAttached
                )
                return
            }
            let here = placementSample()
            let decision = FieldPackPlacement.resolve(
                sidecar: meta,
                x: document.bounds.midX,
                y: document.bounds.midY,
                latitude: here.latitude,
                longitude: here.longitude,
                prefecture: drawing.project?.prefecture
            )
            let axis = decision.axis ?? .cadEastNorth
            if meta == nil, kind == "dxf" {
                pendingSheet = PendingDrawingSheet(
                    data: data,
                    fileName: fileName,
                    document: document,
                    kind: kind,
                    axis: axis,
                    books: books
                )
                sheetZoneChoices = PlaneZoneLabel.pickerZones(site: drawing.zone)
                canPlaceOnSite = false
                sheetUsesCoordinates = false
                sheetMessage = "meta.json が読めません。系を選んでください。奈良の現場は第VI系です。\n" + document.importCensus
                return
            }
            guard let zone = decision.zone else {
                pendingSheet = PendingDrawingSheet(
                    data: data,
                    fileName: fileName,
                    document: document,
                    kind: kind,
                    axis: axis,
                    books: books
                )
                sheetZoneChoices = decision.choices
                sheetUsesCoordinates = false
                sheetMessage = "系を選んでください。"
                return
            }
            let source: ZoneSource = meta?.zone != nil ? .epsg : .automatic
            stageForPlacement(
                PendingDrawingSheet(data: data, fileName: fileName, document: document, kind: kind, axis: axis, books: books),
                zone: zone,
                source: source,
                sidecarWasAttached: sidecarWasAttached
            )
        }
    }

    private func stageForPlacement(
        _ pending: PendingDrawingSheet,
        zone: Int,
        source: ZoneSource = .automatic,
        sidecarWasAttached: Bool = false
    ) {
        var pending = pending
        pending.declaredZone = zone
        pending.declaredSource = source
        pendingSheet = pending
        let siteZone = drawing.zone
        applyExplicitZone(zone, source: source)
        let decision = SheetZoneGate.place(
            siteZone: drawing.zone,
            siteSource: drawing.project?.zoneSource,
            trustedZone: trustedZone,
            trustedSource: trustedZoneSource,
            declaredZone: zone,
            declaredSource: source
        )
        if !decision.placed {
            canPlaceOnSite = false
            sheetUsesCoordinates = true
            sheetZoneChoices = []
            drawing.concealUnplacedSheet()
            if sidecarWasAttached, zone != siteZone {
                drawing.showUncommittedZone(zone)
            }
            if let notice = decision.notice {
                drawing.presentZoneConflict(notice)
                sheetMessage = notice
            }
            return
        }
        canPlaceOnSite = true
        sheetUsesCoordinates = true
        sheetZoneChoices = []
        if let name = drawing.project?.name,
           let record = try? ProjectStore.saveSheet(
            data: pending.data,
            fileName: pending.fileName,
            kind: pending.kind,
            projectName: name,
            at: drawing.projectsRoot
           ) {
            projectSheet = record
        }
        sheetMessage = Self.placedNote(zone: zone) + "\n" + pending.document.importCensus
    }

    private func placeDrawing(_ pending: PendingDrawingSheet, zone: Int, axis: DrawingAxis) {
        let epsg = WorldCrsRegistry.find(zone).map { $0.definition.epsg.map(String.init) ?? "番号なし" } ?? String(6668 + zone)
        var note = drawing.installParsed(
            pending.document,
            data: pending.data,
            fileName: pending.fileName,
            zone: zone,
            axis: axis
        )
        let names = SiteDXF.controlNames(in: pending.document)
        let axisLabel = axis == .surveyNorthEast ? "X北 Y東" : "X東 Y北"
        note += "\(WorldCrsRegistry.label(zone))（EPSG \(epsg)）。\(axisLabel)。"
        if pending.kind == "dxf", !names.isEmpty {
            let bad = SiteDXF.mismatches(drawing: names, ledger: basicPoints().map(\.name))
            note += bad.isEmpty ? "測設_基準点は台帳と一致。" : "台帳と違う: \(bad.joined(separator: " "))。"
        }
        if let record = ProjectStore.loadSheet(projectName: drawing.project?.name ?? "", at: drawing.projectsRoot) {
            projectSheet = record
        }
        if let name = drawing.project?.name,
           let record = try? ProjectStore.saveSheet(
            data: pending.data,
            fileName: pending.fileName,
            kind: pending.kind,
            projectName: name,
            at: drawing.projectsRoot
           ) {
            projectSheet = record
        }
        sheetMessage = note
        sheetZoneChoices = []
        if drawing.mapPaths.isEmpty {
            sheetMessage = note + "地図には出ていません。"
            return
        }
        frameMapToDrawing()
        tab = .map
    }

    private func storeLooseSheet(data: Data, fileName: String, kind: String, note extra: String?) {
        guard let name = drawing.project?.name else { return }
        do {
            let record = try ProjectStore.saveSheet(
                data: data,
                fileName: fileName,
                kind: kind,
                projectName: name,
                at: drawing.projectsRoot
            )
            projectSheet = record
            canPlaceOnSite = false
            sheetUsesCoordinates = false
            var note = "済。\(record.fileName)。\(record.byteCount) バイト。"
            if let extra { note += extra }
            sheetMessage = note
        } catch {
            sheetUsesCoordinates = false
            sheetMessage = "図面を置けませんでした。"
        }
    }

    private func importBooks(_ books: [(Data, String)]) {
        for book in books {
            importBasic(data: book.0, filename: book.1)
        }
    }

    private func commitPlaneBook(_ data: Data, filename: String, zone: Int, adoptZone: Bool, source: ZoneSource = .automatic) {
        guard let project = drawing.project else { return }
        let parsed = CoordinateExchange.parse(data: data, filename: filename, zone: zone)
        guard !parsed.isEmpty else {
            noteCoordinate("0行です。")
            return
        }
        let existing = basicPoints()
        let prepared = ZumenBookImport.prepare(entries: parsed, existing: existing)
        let entries = prepared.added
        do {
            if !entries.isEmpty {
                try ProjectStore.saveCoordinates(entries, projectName: project.name, at: drawing.projectsRoot)
            }
            try? ZumenSiteFiles.saveCoordinateOriginal(
                data: data,
                fileName: filename,
                projectName: project.name,
                at: drawing.projectsRoot
            )
            sequenceStore.note(project: project.name, prefix: pointPrefix, names: entries.map(\.name))
            try? sequenceStore.save(to: siteDirectory)
            if adoptZone {
                let chosen = source == .chosen
                applyExplicitZone(
                    zone,
                    source: SiteZoneFlow.planeBookSource(personChose: chosen, current: chosen ? nil : source)
                )
            }
            basicRevision += 1
            showSurveyMarks(entries)
            let total = basicPoints().count
            var note = adoptZone ? Self.readNote(count: total, zone: zone) : "\(total)点を読みました"
            if entries.isEmpty {
                note = ZumenCopy.nothingAdded
            } else if !prepared.skippedNames.isEmpty {
                note += "。" + ZumenCopy.addedPoints(entries, among: existing) + "。" + ZumenCopy.skippedNames(prepared.skippedNames)
            } else if existing.contains(where: { old in entries.contains { CoordinateBookIdentity.nameKey($0.name) == CoordinateBookIdentity.nameKey(old.name) } }) {
                note = ZumenCopy.addedPoints(entries, among: existing)
            }
            exportMessage = note
            bookNote = note
        } catch {
            exportMessage = "読み込めませんでした。"
            bookNote = exportMessage
        }
    }

    private func showSurveyMarks(_ entries: [CoordinateBookEntry]) {
        _ = entries
        reloadProjectMarks()
    }

    private func frameMapToSurvey() {
        frameMapToDrawing()
        guard !controlPoints.isEmpty else { return }
        var south = viewport.centerLatitude - viewport.latitudeDelta / 2
        var north = viewport.centerLatitude + viewport.latitudeDelta / 2
        var west = viewport.centerLongitude - viewport.longitudeDelta / 2
        var east = viewport.centerLongitude + viewport.longitudeDelta / 2
        for point in controlPoints {
            south = min(south, point.latitudeDegrees)
            north = max(north, point.latitudeDegrees)
            west = min(west, point.longitudeDegrees)
            east = max(east, point.longitudeDegrees)
        }
        let padLatitude = max((north - south) * 0.2, 0.0008)
        let padLongitude = max((east - west) * 0.2, 0.0008)
        south -= padLatitude
        north += padLatitude
        west -= padLongitude
        east += padLongitude
        followUser = false
        viewport = MapViewport(
            centerLatitude: (south + north) / 2,
            centerLongitude: (west + east) / 2,
            latitudeDelta: max(north - south, 0.001),
            longitudeDelta: max(east - west, 0.001)
        )
        visibleBounds = GeoBounds(south: south, west: west, north: north, east: east)
        refreshVisibleControlPoints()
    }

    private func adoptControlCatalog(_ points: [ControlPoint], data: Data) {
        guard let project = drawing.project else { return }
        controlPoints = points
        catalogPoints = points
        try? ProjectStore.saveControlCatalog(data, projectName: project.name, at: drawing.projectsRoot)
        try? ZumenSiteFiles.saveCoordinateOriginal(
            data: data,
            fileName: "control-points.csv",
            projectName: project.name,
            at: drawing.projectsRoot
        )
        try? project.name.write(
            to: siteDirectory.appendingPathComponent("control-points-owner.txt"),
            atomically: true,
            encoding: .utf8
        )
        refreshVisibleControlPoints()
        let entries = points.map { point in
            CoordinateBookEntry(
                name: point.name,
                latitudeDegrees: point.latitudeDegrees,
                longitudeDegrees: point.longitudeDegrees,
                ellipsoidalHeightMeters: point.comparableEllipsoidalHeightMeters,
                horizontalAccuracyMeters: 0,
                verticalAccuracyMeters: nil,
                satelliteCount: nil,
                fixDurationSeconds: 0,
                recordedAt: Date(),
                kind: point.kind,
                source: "基準点"
            )
        }
        do {
            let existing = basicPoints()
            let prepared = ZumenBookImport.prepare(entries: entries, existing: existing)
            if !prepared.added.isEmpty {
                try ProjectStore.saveCoordinates(prepared.added, projectName: project.name, at: drawing.projectsRoot)
            }
            sequenceStore.note(project: project.name, prefix: pointPrefix, names: entries.map(\.name))
            try? sequenceStore.save(to: siteDirectory)
            basicRevision += 1
            showSurveyMarks(prepared.added)
            let total = basicPoints().count
            var note = trustedZone.map { Self.readNote(count: total, zone: $0) } ?? "\(total)点を読みました"
            if prepared.added.isEmpty {
                note = ZumenCopy.nothingAdded
            } else if !prepared.skippedNames.isEmpty {
                note = ZumenCopy.addedPoints(prepared.added, among: existing) + "。" + ZumenCopy.skippedNames(prepared.skippedNames)
            }
            exportMessage = note
            bookNote = note
        } catch {
            exportMessage = "読み込めませんでした。"
            bookNote = exportMessage
        }
    }

    /// 画面試験だけ。`-uitestLatitude` があるとき、地図と測設の現在地をその経緯度に固定する。
    private let uiTestPin: PositionReading? = FieldModel.pinnedTestReading()

    private static func pinnedTestReading() -> PositionReading? {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> Double? {
            guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
            return Double(args[index + 1])
        }
        guard let latitude = value("-uitestLatitude"), let longitude = value("-uitestLongitude") else { return nil }
        return PositionReading(
            position: IPhonePosition.make(
                latitudeDegrees: latitude,
                longitudeDegrees: longitude,
                ellipsoidalHeightMeters: 45.2,
                horizontalAccuracyMeters: 1,
                verticalAccuracyMeters: nil,
                timestamp: Date(),
                courseDegrees: value("-uitestCourse"),
                headingDegrees: value("-uitestHeading")
            ),
            availability: .available
        )
    }

    private func placementSample() -> (latitude: Double?, longitude: Double?) {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> Double? {
            guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
            return Double(args[index + 1])
        }
        if let latitude = value("-uitestLatitude"), let longitude = value("-uitestLongitude") {
            return (latitude, longitude)
        }
        let position = navigationReading.position ?? reading.position
        if let position, position.isPlottable {
            return (position.latitudeDegrees, position.longitudeDegrees)
        }
        return (nil, nil)
    }

    private func prepareEPSGClash(holdFirst: Bool) {
        if let existing = drawing.projects.first(where: { $0.name == "五系" }) {
            drawing.select(existing)
        } else {
            drawing.createProject(named: "五系")
        }
        _ = drawing.noteCommittedZone(5, source: .chosen)
        trustedZone = 5
        trustedZoneSource = .chosen
        zoneIsExplicit = true
        // 拒む図面を、前の試行で置いた線の上に出さない。
        drawing.concealUnplacedSheet()
        let meta = Data("{\"epsg\":6674,\"axis\":\"EN\",\"unit\":\"m\"}".utf8)
        let dxf = Self.lineDXF(east: 1000, north: -250)
        if holdFirst {
            holdSidecar(meta)
            importProjectSheet(data: dxf, fileName: "epsg6.dxf")
        } else {
            importProjectSheet(data: dxf, fileName: "epsg6.dxf", sidecar: meta)
        }
    }

    #if DEBUG
    /// 画面試験だけ。前の試験が残した現場と座標簿を消し、次の試験を空から始める。
    private func resetStoreIfUITestRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-uitestResetStore") else { return }
        drawing.deselect()
        let root = drawing.projectsRoot
        if let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for item in items {
                try? FileManager.default.removeItem(at: item)
            }
        }
        drawing.reload()
        rememberSession()
        basicRevision += 1
    }

    /// 画面試験だけ。前の試験が選んだ現場を外し、次の試験を未選択から始める。
    private func deselectSiteIfUITestRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-uitestDeselectSite") else { return }
        drawing.deselect()
    }
    #endif

    private func loadSceneIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-uitestScene"), args.indices.contains(index + 1) else { return }
        switch args[index + 1] {
        case "duplicate-book":
            seedDuplicateBook()
        case "epsg-hold":
            prepareEPSGClash(holdFirst: true)
        case "epsg-direct":
            prepareEPSGClash(holdFirst: false)
        case "far":
            seedSite(
                name: "遠方",
                zone: 9,
                points: [("遠方点", 43, 142)],
                file: "far.dxf",
                anchor: (43, 142),
                transform: nil,
                select: "遠方"
            )
            sceneFrame = (43, 142)
        case "isolation":
            seedIsolationSites()
        case "open":
            drawing.deselect()
            catalogPoints = [
                ControlPoint(id: "near", name: "近点", kind: "基準点", latitudeDegrees: 43, longitudeDegrees: 141.005),
                ControlPoint(id: "far", name: "遠点", kind: "基準点", latitudeDegrees: 43, longitudeDegrees: 142)
            ]
            sceneFrame = (43, 141)
        case "zone":
            seedSite(
                name: "七系",
                zone: 7,
                points: [("七系点", 43, 141)],
                file: "seven.dxf",
                anchor: (43, 141),
                transform: nil,
                select: "七系"
            )
            sceneFrame = (43, 141)
        case "switch":
            seedSite(
                name: "七系現場",
                zone: 7,
                points: [("七の点", 43.01, 141.01), ("共通点", 43.02, 141.02)],
                file: "site-a.dxf",
                anchor: (43.01, 141.01),
                transform: nil,
                select: nil
            )
            seedSite(
                name: "九系現場",
                zone: 9,
                points: [("九の点", 43.04, 141.04), ("共通点", 43.02, 141.02)],
                file: "site-b.dxf",
                anchor: (43.04, 141.04),
                transform: nil,
                select: nil
            )
            if let project = drawing.projects.first(where: { $0.name == "七系現場" }) {
                drawing.select(project)
            }
            sceneFrame = (43.01, 141.01)
        case "align":
            let kept = Similarity2D(scale: 1, rotationDegrees: 3.5, translationEasting: 25.5, translationNorthing: -10.25)
            let other = Similarity2D(scale: 1, rotationDegrees: 0, translationEasting: 4, translationNorthing: 8)
            seedSite(
                name: "合わせA",
                zone: 7,
                points: [("A点", 43.01, 141.01)],
                file: "align-a.dxf",
                anchor: (43.01, 141.01),
                transform: kept,
                select: nil
            )
            seedSite(
                name: "合わせB",
                zone: 9,
                points: [("B点", 43.03, 141.03)],
                file: "align-b.dxf",
                anchor: (43.03, 141.03),
                transform: other,
                select: nil
            )
            if let project = drawing.projects.first(where: { $0.name == "合わせA" }) {
                drawing.select(project)
            }
            sceneFrame = (43.01, 141.01)
        default:
            break
        }
    }

    /// 画面試験用。現場Aに近い34点と記録点を置き、現場Bは空のままにする。
    private func seedIsolationSites() {
        if drawing.projects.contains(where: { $0.name == "現場A" }) {
            if let project = drawing.projects.first(where: { $0.name == "現場A" }) {
                drawing.select(project)
            }
            sceneFrame = (34.6004, 135.8004)
            return
        }
        drawing.createProject(named: "現場A")
        drawing.noteCommittedZone(6, source: .chosen)
        let names = ["3-1MIYA'", "4-6MIYA'", "4-13MIYA'", "4-18MIYA'"]
        var csv = ["id,name,kind,grade,latitude_deg,longitude_deg,height_m,height_kind,ellipsoidal_height_m,source_note"]
        for index in 0..<34 {
            let name = index < names.count ? names[index] : String(format: "M%02d", index + 1)
            let latitude = 34.600 + Double(index) * 0.00003
            let longitude = 135.800 + Double(index) * 0.00003
            csv.append("\"\(name)\",\"\(name)\",基準点,,\(latitude),\(longitude),,orthometric,,試験")
            let entry = CoordinateBookEntry(
                name: name,
                latitudeDegrees: latitude,
                longitudeDegrees: longitude,
                ellipsoidalHeightMeters: 40,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                satelliteCount: 12,
                fixDurationSeconds: 30,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                kind: "基準点",
                source: "基準点"
            )
            try? ProjectStore.saveCoordinate(entry, projectName: "現場A", at: drawing.projectsRoot)
        }
        let recorded = CoordinateBookEntry(
            name: "記録A",
            latitudeDegrees: 34.6009,
            longitudeDegrees: 135.8009,
            ellipsoidalHeightMeters: 41,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            satelliteCount: 12,
            fixDurationSeconds: 30,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_100),
            kind: "観測",
            source: "観測",
            solution: .rtkFix
        )
        try? ProjectStore.saveCoordinate(recorded, projectName: "現場A", at: drawing.projectsRoot)
        try? ProjectStore.saveControlCatalog(Data(csv.joined(separator: "\n").utf8), projectName: "現場A", at: drawing.projectsRoot)
        drawing.createProject(named: "現場B")
        if let siteA = drawing.projects.first(where: { $0.name == "現場A" }) {
            drawing.select(siteA)
        }
        reloadProjectMarks()
        reloadSiteCatalog()
        sceneFrame = (34.6004, 135.8004)
    }

    private func seedDuplicateBook() {
        let site = "同名点"
        if drawing.projects.first(where: { $0.name == site }) == nil {
            drawing.createProject(named: site)
        } else if let existing = drawing.projects.first(where: { $0.name == site }) {
            drawing.select(existing)
        }
        _ = drawing.noteCommittedZone(8, source: .chosen)
        trustedZone = 8
        trustedZoneSource = .chosen
        zoneIsExplicit = true
        guard let project = drawing.project else { return }
        let first = CoordinateBookEntry(
            name: "T1",
            latitudeDegrees: 35.1156,
            longitudeDegrees: 136.9021,
            ellipsoidalHeightMeters: 40,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            satelliteCount: 12,
            fixDurationSeconds: 8,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            kind: "観測",
            source: "観測",
            solution: .rtkFix,
            name2: "1号機",
            poleHeightApplied: true,
            recordID: "dup-t1-a"
        )
        let second = CoordinateBookEntry(
            name: "T1",
            latitudeDegrees: 35.1158,
            longitudeDegrees: 136.9024,
            ellipsoidalHeightMeters: nil,
            orthometricHeightMeters: 12.5,
            horizontalAccuracyMeters: 0,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date(timeIntervalSince1970: 1_700_086_400),
            kind: "図面座標",
            source: "図面",
            name2: "2号機",
            recordID: "dup-t1-b"
        )
        try? ProjectStore.saveCoordinates([first, second], projectName: project.name, at: drawing.projectsRoot)
        journal.bookProject = project.name
        try? journal.upsertBook(first)
        try? journal.upsertBook(second)
        basicRevision += 1
        reloadProjectMarks()
        sceneFrame = (35.1157, 136.90225)
        tab = .map
    }

    private func seedSite(
        name: String,
        zone: Int,
        points: [(String, Double, Double)],
        file: String,
        anchor: (Double, Double),
        transform: Similarity2D?,
        select: String?
    ) {
        if let existing = drawing.projects.first(where: { $0.name == name }) {
            drawing.select(existing)
            _ = drawing.noteCommittedZone(zone, source: .chosen)
            if let select, let project = drawing.projects.first(where: { $0.name == select }) {
                drawing.select(project)
            }
            return
        }
        drawing.createProject(named: name)
        drawing.noteCommittedZone(zone)
        for point in points {
            guard let project = drawing.project else { continue }
            let entry = CoordinateBookEntry(
                name: point.0,
                latitudeDegrees: point.1,
                longitudeDegrees: point.2,
                ellipsoidalHeightMeters: 40,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                satelliteCount: 12,
                fixDurationSeconds: 30,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                kind: "観測",
                source: "観測",
                solution: .rtkFix
            )
            try? ProjectStore.saveCoordinate(entry, projectName: project.name, at: drawing.projectsRoot)
        }
        reloadProjectMarks()
        guard let plane = PlaneRectangular.forward(
            latitudeDegrees: anchor.0,
            longitudeDegrees: anchor.1,
            zone: zone
        ) else { return }
        let data = Self.lineDXF(east: plane.eastingMeters, north: plane.northingMeters)
        guard let document = try? DrawingImport.load(data, fileName: file) else { return }
        _ = drawing.installParsed(document, data: data, fileName: file, zone: zone, axis: .cadEastNorth)
        if let transform {
            drawing.placeAligned(document, transform: transform, zone: zone)
        }
    }

    private static func lineDXF(east: Double, north: Double) -> Data {
        let text = """
        0
        SECTION
        2
        HEADER
        9
        $INSUNITS
        70
        6
        0
        ENDSEC
        0
        SECTION
        2
        ENTITIES
        0
        LINE
        8
        SITE
        10
        \(east)
        20
        \(north)
        11
        \(east + 40)
        21
        \(north + 20)
        0
        ENDSEC
        0
        EOF

        """
        return Data(text.utf8)
    }

    private func loadVIPackIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uitestField"),
              args.indices.contains(flag + 1) else { return }
        let mode = args[flag + 1]
        guard mode == "vi" || mode == "vi-fail" || mode == "vi-nomet" else { return }
        if drawing.project?.name != "六系" {
            if let existing = drawing.projects.first(where: { $0.name == "六系" }) {
                drawing.select(existing)
            } else {
                drawing.createProject(named: "六系")
            }
        }
        if mode == "vi-fail" {
            importProjectSheet(data: Data("not-a-dxf".utf8), fileName: "broken.dxf")
            return
        }
        if mode == "vi-nomet" {
            importProjectSheet(data: VIPack.dxf, fileName: VIPack.dxfFileName)
            return
        }
        // 試験は、伊良部の 16 系が残った状態から始める。人が選んだ系ではないので、meta の 6674 が上書きする。
        drawing.noteLeftoverZone(16)
        trustedZone = nil
        trustedZoneSource = nil
        zoneIsExplicit = false
        importProjectSheet(
            data: VIPack.dxf,
            fileName: VIPack.dxfFileName,
            sidecar: VIPack.meta,
            books: [(VIPack.csv, "control-points.csv"), (VIPack.sima, "points.sima")]
        )
    }

    var poleHeightLine: String {
        if receiverModel.id == ReceiverCatalog.r10.id {
            if r10TiltUsed == true { return "傾き補正を使っているので、ポール高は引きません" }
            if instrument.poleHeightConfirmed {
                let drop = R10Height.dropMeters(
                    poleMeters: instrument.poleMeters,
                    poleConfirmed: true,
                    tiltUsed: r10TiltUsed
                ) ?? instrument.poleMeters
                return String(format: "ポール高 %.3f m ＋ アンテナ高 %.3f m", instrument.poleMeters, drop - instrument.poleMeters)
            }
        }
        switch antennaHeightState {
        case .unset:
            return "ポール高が入っていません"
        case .provisional(let meters):
            return String(format: "アンテナ高 %.3f m %@", meters, AntennaHeightGuide.provisionalLabel)
        case .set(let meters):
            return String(format: "ポール高 %.3f m", meters)
        }
    }

    var antennaHeightState: AntennaHeightGuide.State {
        AntennaHeightGuide.state(
            modelID: receiverModel.id,
            poleMeters: instrument.poleMeters,
            heightConfirmed: instrument.poleHeightConfirmed,
            catalogMeters: AntennaHeightGuide.catalogMeters(modelID: receiverModel.id)
        )
    }

    func confirmPoleHeight(_ meters: Double) {
        instrument.confirmEnteredPole(meters)
        guard instrument.poleHeightConfirmed, instrument.poleMeters == meters else { return }
        if let name = drawing.project?.name {
            try? ProjectStore.saveInstrument(instrument, projectName: name, at: drawing.projectsRoot)
        }
    }

    func applyReceiverAntennaHeight() {
        receiverPitchDegrees = nil
        receiverRollDegrees = nil
        if receiverModel.id == "vidoc", !instrument.poleHeightConfirmed {
            return
        }
        if let catalog = AntennaHeightGuide.catalogMeters(modelID: receiverModel.id) {
            instrument.poleMeters = catalog
            instrument.poleHeightConfirmed = true
        }
    }

    func refreshInstrument() {
        guard let name = drawing.project?.name else { return }
        instrument = ProjectStore.loadInstrument(projectName: name, at: drawing.projectsRoot)
        if let saved = ProjectStore.loadLocalization(projectName: name, at: drawing.projectsRoot), saved.zone == drawing.zone {
            siteLocalization = saved.transform
        } else {
            siteLocalization = nil
        }
        dropLaserHeightIfUnsupported()
    }

    var deliverySetup: SiteDeliverySetup {
        var setup = SiteDeliverySetup.make(instrument: instrument, localization: siteLocalization, zone: drawing.zone)
        if receiverModel.id == ReceiverCatalog.r10.id {
            setup.antennaHeightMeters = R10Height.dropMeters(
                poleMeters: instrument.poleMeters,
                poleConfirmed: instrument.poleHeightConfirmed,
                tiltUsed: r10TiltUsed
            )
        }
        return setup
    }

    func bookEntry(from observation: FieldObservation, kind: String) -> CoordinateBookEntry {
        CoordinateBookIndex.entry(from: observation, kind: kind, setup: deliverySetup)
    }

    /// 測設と表示。アンテナ高、KBM、ローカライズを一度だけ掛ける。
    func deliveredPosition(_ position: GeodeticPosition) -> GeodeticPosition {
        InstrumentDelivery.apply(position, setup: deliverySetup)
    }

    /// 下レーザーのアンテナ高は ViDoc の筐体寸法を足す。レーザーの無い機種では使わない。
    private func dropLaserHeightIfUnsupported() {
        guard instrument.antennaMethod == "laser",
              !receiverModel.profile.capabilities.contains(.laser) else { return }
        instrument.antennaMethod = "pole"
        instrumentMessage = "\(receiverModel.name) に下レーザーはありません。ポール高に替えました。"
    }

    func saveInstrument(poleEdited: Bool = false) {
        guard let name = drawing.project?.name else {
            instrumentMessage = "先に現場を作ってください。"
            return
        }
        let missingKBM = instrument.kbmSource.isEmpty || instrument.kbmVersion.isEmpty || instrument.kbmDate.isEmpty
        if instrument.kbmH != nil, missingKBM {
            instrumentMessage = "H の出典、版、日付を入れてください。"
            return
        }
        if instrument.cameraKind == "spcPlus" {
            instrument.cameraX = CameraOffset.spcPlus15ProMax.x
            instrument.cameraY = CameraOffset.spcPlus15ProMax.y
            instrument.cameraZ = CameraOffset.spcPlus15ProMax.z
        }
        if poleEdited {
            instrument.confirmEnteredPole(instrument.poleMeters)
        }
        do {
            try ProjectStore.saveInstrument(instrument, projectName: name, at: drawing.projectsRoot)
            let kbm = KBMCorrection.accepted(
                first: instrument.kbmFirstN,
                firstAt: instrument.kbmFirstAt,
                second: instrument.kbmSecondN,
                secondAt: instrument.kbmSecondAt
            )
            let firmware = receiverFirmware ?? rtkSession?.firmwareVersion ?? "未取得"
            let height = instrument.antennaToGroundMeters.map { String(format: "%.3f m", $0) } ?? "—"
            instrumentMessage = "残しました。カメラ \(CameraOffset.displayName(instrument.cameraKind)) \(instrument.antennaMethodLabel) \(height)。ファームウェア \(firmware)。"
        } catch {
            instrumentMessage = "設定を置けませんでした。"
        }
    }

    func noteTilt(_ degrees: Double, fromDevice: Bool) {
        guard degrees.isFinite else { return }
        if fromDevice, !deviceTiltLive {
            deviceTiltLive = true
            tiltWindow.removeAll(keepingCapacity: true)
            receiverTiltSamples.removeAll(keepingCapacity: true)
        }
        if !fromDevice { return }
        let now = Date().timeIntervalSinceReferenceDate
        receiverTiltSamples.append(BubbleLevel.Sample(at: now, degrees: degrees))
        receiverTiltSamples.removeAll { now - $0.at > 30 }
        tiltWindow.append((now, degrees))
        tiltWindow.removeAll { now - $0.0 > 15 }
        guard let stats = TiltMath.stats(tiltWindow.map(\.1)) else { return }
        tiltDegrees = stats.median
        tiltMeanDegrees = stats.mean
        tiltMaxDegrees = stats.maximum
    }

    func setRawCapture(_ on: Bool) {
        rawCaptureEnabled = on
        UserDefaults.standard.set(on, forKey: rawCaptureKey)
        if !on { endRawCapture() }
    }

    func endRawCapture() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        rtkSession?.endRawCapture()
        #endif
    }

    private func startRawCapture(_ observation: FieldObservation) {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        guard receiverModel.profile.capabilities.contains(.rawCapture) else { return }
        guard rawCaptureStatus != "記録中" else { return }
        let started = observation.captured.timestamp
        let name = RawObsFile.baseName(point: observation.name, started: started)
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("raw", isDirectory: true)
        let base = folder.appendingPathComponent(name)
        let formatter = ISO8601DateFormatter()
        let sidecar = RawObsSidecar(
            pointName: observation.name,
            fileName: name + ".ubx",
            startedAt: formatter.string(from: started),
            solution: observation.captured.solutionLabel,
            pdop: observation.captured.pdop,
            hdop: observation.captured.hdop,
            vdop: observation.captured.vdop,
            tiltMedianDegrees: observation.condition?.tiltMedianDegrees,
            tiltMeanDegrees: observation.condition?.tiltMeanDegrees,
            tiltMaxDegrees: observation.condition?.tiltMaxDegrees,
            latitudeDegrees: observation.captured.latitudeDegrees,
            longitudeDegrees: observation.captured.longitudeDegrees,
            restoreNote: nil
        )
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(sidecar) {
            try? data.write(to: base.appendingPathExtension("json"), options: .atomic)
        }
        rawObservationID = observation.id
        var stored = observation
        stored.condition?.rawFileName = name + ".ubx"
        observations = observations.replacing(stored)
        try? journal.commit(stored)
        rawCaptureStatus = "記録中"
        rtkSession?.beginRawCapture(at: base)
        #endif
    }

    private func noteRawRestore(unverified: Bool) {
        guard let id = rawObservationID,
              var stored = observations.observations.first(where: { $0.id == id }) else { return }
        if unverified {
            stored.condition?.rawRestoreNote = RawObsFile.restoreUnverified
        }
        observations = observations.replacing(stored)
        try? journal.commit(stored)
        if let file = stored.condition?.rawFileName {
            let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("raw", isDirectory: true)
                .appendingPathComponent(file.replacingOccurrences(of: ".ubx", with: ""))
            if var sidecar = try? JSONDecoder().decode(RawObsSidecar.self, from: Data(contentsOf: base.appendingPathExtension("json"))) {
                sidecar.restoreNote = unverified ? RawObsFile.restoreUnverified : nil
                if let data = try? JSONEncoder().encode(sidecar) {
                    try? data.write(to: base.appendingPathExtension("json"), options: .atomic)
                }
            }
        }
        rawObservationID = nil
    }

    func togglePPK() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if let base = ppkBase {
            PPKLog.finish(base: base, observationIDs: [])
            ppkShare = base.appendingPathExtension("json")
            ppkBase = nil
            ppkStatus = "停止"
            rtkSession?.setPPKBase(nil)
            return
        }
        guard let base = try? PPKLog.begin(
            deviceName: receiverModel.name,
            antennaHeightMeters: instrument.antennaToGroundMeters,
            in: documents
        ) else {
            ppkStatus = "記録を始められません"
            return
        }
        ppkBase = base
        ppkStatus = "記録中"
        ppkShare = nil
        rtkSession?.setPPKBase(base)
    }

    func lightFrontLaser() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        rtkSession?.lightFrontLaser()
        #endif
    }

    func measureFrontLaser() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        rtkSession?.measureFrontLaser()
        #endif
    }

    func lightLowerLaser() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        rtkSession?.lightLowerLaser()
        #else
        instrumentMessage = "受信機が無いので点灯できません。"
        #endif
    }

    func measureLowerLaser() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        rtkSession?.measureLowerLaser()
        #else
        instrumentMessage = "受信機が無いので測れません。"
        #endif
    }

    /// 記録の前に、答えがまだなら板を開いて true。
    private func asksR10Tilt(_ record: @escaping () -> Void) -> Bool {
        if tiltBroke {
            tiltBroke = false
            captureMessage = R10Height.tiltBroke
            return true
        }
        guard r10TiltOpen else { return false }
        r10Waiting = record
        captureMessage = R10Height.tiltFirst
        showsR10Tilt = true
        return true
    }

    func answerR10Tilt(_ uses: Bool) {
        let now = r10Tilt
        let record = r10Waiting
        r10Waiting = nil
        showsR10Tilt = false
        guard let now, now.state != .off else {
            if record != nil { captureMessage = "受信機の知らせが変わりました。まだ記録していません。もう一度「記録」を押してください。" }
            return
        }
        tiltAnswer = (now, uses)
        if captureMessage == R10Height.tiltFirst { captureMessage = nil }
        record?()
    }

    func closeR10Tilt() {
        if r10Waiting != nil { captureMessage = "まだ記録していません。もう一度「記録」を押してください。" }
        r10Waiting = nil
        showsR10Tilt = false
    }

    /// 見立てが変わったら答えを取り消し、測っている途中の点を捨てる。
    private func noteR10Tilt(_ reading: PositionReading) {
        guard let now = reading.r10Tilt else { return }
        let before = lastR10Tilt
        lastR10Tilt = now
        guard let before, now.differs(from: before) else { return }
        tiltAnswer = nil
        if controlFix.canRecord {
            tiltBroke = true
            captureMessage = R10Height.tiltBroke
        }
    }

    private func annotate(_ condition: inout ObservationCondition, position: GeodeticPosition) {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        if rtkSession?.mode == .rtk { condition.receiverModel = rtkSession?.receiverRecordName }
        condition.firmware = receiverFirmware ?? rtkSession?.firmwareVersion
        #else
        condition.firmware = receiverFirmware
        #endif
        condition.antennaMethod = instrument.antennaMethodLabel
        if let height = position.ellipsoidalHeightMeters {
            if receiverModel.id == ReceiverCatalog.r10.id {
                if let drop = R10Height.dropMeters(
                    poleMeters: instrument.poleMeters,
                    poleConfirmed: instrument.poleHeightConfirmed,
                    tiltUsed: r10TiltUsed
                ) {
                    condition.groundHeightMeters = height - drop
                    condition.groundHeightConfirmed = true
                }
            } else {
                condition.groundHeightMeters = instrument.groundMarkMeters(ellipsoidal: height)
                condition.groundHeightConfirmed = condition.groundHeightMeters == nil ? nil : true
            }
        }
        condition.hdop = position.hdop
        condition.vdop = position.vdop
        let tilt = BubbleLevel.stats(receiverTiltSamples, from: measureStartedAt)
        condition.tiltMedianDegrees = tilt?.mean
        condition.tiltMeanDegrees = tilt?.mean
        condition.tiltMaxDegrees = tilt?.maximum
        measureStartedAt = nil
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let record = IMUCalibrationStore.latest(hardwareID: DeviceIdentity.machine, bleName: receiverModel.name, in: documents) {
            condition.calibrationUsedAt = record.recordedAt
        }
    }

    func recordKBMSample(ellipsoidal: Double) {
        guard let h = instrument.kbmH else {
            instrumentMessage = "成果の高さ H を入れてください。"
            return
        }
        let sample = KBMCorrection.n(ellipsoidal: ellipsoidal, orthometric: h)
        let now = Date()
        if instrument.kbmFirstAt == nil {
            instrument.kbmFirstN = sample
            instrument.kbmFirstAt = now
            instrumentMessage = "\(KBMCorrection.title) 1回目 N \(String(format: "%+.3f", sample)) m。"
        } else if instrument.kbmFirstAt != now {
            instrument.kbmSecondN = sample
            instrument.kbmSecondAt = now
            let ok = KBMCorrection.accepted(
                first: instrument.kbmFirstN,
                firstAt: instrument.kbmFirstAt,
                second: instrument.kbmSecondN,
                secondAt: instrument.kbmSecondAt
            )
            instrumentMessage = ok
                ? "\(KBMCorrection.title) 2回の差は 2cm 以内。KBM は点検点にしません。"
                : "\(KBMCorrection.title) 2回の差が 2cm を超えています。"
        }
    }

    func projectSheetData() -> Data? {
        guard let name = drawing.project?.name else { return nil }
        return ProjectStore.sheetData(projectName: name, at: drawing.projectsRoot)
    }

    private static func sheetKind(fileName: String, data: Data) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "pdf" || data.starts(with: Data("%PDF".utf8)) { return "pdf" }
        if ext == "dxf" { return "dxf" }
        if ext == "sfc" { return "sfc" }
        if ["png", "jpg", "jpeg", "heic", "gif", "webp", "tif", "tiff"].contains(ext) { return "image" }
        return "unknown"
    }

    func exportBasic(_ format: DeliveryFormat) {
        guard let project = drawing.project else {
            exportMessage = "先にプロジェクトを作ってください。"
            exportURL = nil
            return
        }
        let entries = ProjectStore.coordinateBookEntries(projectName: project.name, at: drawing.projectsRoot)
        guard !entries.isEmpty else {
            exportMessage = "座標簿に点がありません。"
            exportURL = nil
            return
        }
        let bytes = CoordinateDelivery.data(entries, format: format, zone: drawing.zone)
        do {
            let folder = try Self.deliveryFolder(projectName: project.name, root: drawing.projectsRoot, site: siteDirectory)
            let url = folder.appendingPathComponent(format.filename)
            try bytes.write(to: url, options: .atomic)
            exportURL = url
            exportMessage = "\(format.label)を書きました。"
        } catch {
            exportURL = nil
            exportMessage = "書き出せませんでした。"
        }
    }

    private func noteCoordinate(_ text: String) {
        exportMessage = text
        bookNote = text
        coordinateMessage = text
    }

    func importBasic(data: Data, filename: String) {
        guard drawing.project != nil else {
            exportMessage = "先にプロジェクトを作ってください。"
            bookNote = exportMessage
            return
        }
        let text = ControlPointCatalog.text(from: data)
        if text.contains("latitude_deg") {
            do {
                let points = try ControlPointCatalog.loadCSV(text)
                guard !points.isEmpty else {
                    noteCoordinate("0行です。")
                    return
                }
                let declared = ControlCSVZone.declaredZone(in: text)
                let decision = ControlCSVZone.decide(
                    latitudes: points.map(\.latitudeDegrees),
                    longitudes: points.map(\.longitudeDegrees),
                    epsg: declared.epsg,
                    zoneColumn: declared.zone
                )
                if let zone = decision.zone, let source = decision.source {
                    applyExplicitZone(zone, source: source)
                }
                adoptControlCatalog(points, data: data)
                if decision.zone == nil {
                    bookZoneChoices = decision.candidates
                    let note = decision.note ?? "系を選んでください。"
                    bookNote = note
                    exportMessage = note
                    coordinateMessage = note
                }
            } catch let error as ControlPointError {
                switch error {
                case let .missingColumn(name):
                    noteCoordinate("見出しが読めません。\(name) がありません。")
                case .malformed:
                    noteCoordinate("見出しが読めません。")
                }
            } catch {
                noteCoordinate("ファイルを開けませんでした（OneDriveなどは一度ダウンロードしてください）: \(error.localizedDescription)")
            }
            return
        }
        guard let sample = CoordinateExchange.firstPlane(data: data, filename: filename) else {
            if CoordinateExchange.looksLikeSIMA(text, filename: filename) || text.contains("緯度") || text.contains("北,") {
                commitPlaneBook(data, filename: filename, zone: trustedZone ?? drawing.zone, adoptZone: false)
            } else {
                noteCoordinate("見出しが読めません。")
            }
            return
        }
        if let trustedZone {
            commitPlaneBook(
                data,
                filename: filename,
                zone: trustedZone,
                adoptZone: true,
                source: trustedZoneSource ?? SiteZoneFlow.resolved(drawing.project?.zoneSource)
            )
            return
        }
        let here = placementSample()
        let decision = FieldPackPlacement.zoneForPlane(
            northing: sample.northing,
            easting: sample.easting,
            latitude: here.latitude,
            longitude: here.longitude,
            trustedZone: trustedZone
        )
        guard let zone = decision.zone else {
            pendingBook = (data, filename)
            bookZoneChoices = decision.choices
            bookNote = "系を選んでください。"
            exportMessage = bookNote
            return
        }
        commitPlaneBook(data, filename: filename, zone: zone, adoptZone: true)
    }

    func makeBasicBackup() {
        let backup = BasicBackup.capture(at: drawing.projectsRoot)
        guard let data = backup.data() else {
            exportMessage = "バックアップを作れませんでした。"
            return
        }
        let url = siteDirectory.appendingPathComponent("バックアップ.json")
        do {
            try data.write(to: url, options: .atomic)
            exportURL = url
            exportMessage = "バックアップを作りました。ファイルに保存すると、入れ直したあとも戻せます。"
        } catch {
            exportMessage = "バックアップを書けませんでした。"
        }
    }

    func restoreBasicBackup(data: Data) {
        guard let backup = BasicBackup.load(data) else {
            exportMessage = "バックアップを読めませんでした。"
            return
        }
        do {
            let count = try backup.restore(at: drawing.projectsRoot)
            drawing.reload()
            if let current = backup.projects.last?.project,
               let match = drawing.projects.first(where: { $0.name == current.name }) {
                drawing.select(match)
            }
            basicRevision += 1
            exportMessage = "\(count)点を戻しました。"
        } catch {
            exportMessage = "戻せませんでした。"
        }
    }

    private func store(_ observation: FieldObservation) {
        var observation = observation
        if observation.name2 == nil || observation.name2?.isEmpty == true {
            observation.name2 = recordedDeviceName
        }
        if let project = drawing.project?.name {
            sequenceStore.note(project: project, prefix: pointPrefix, names: [observation.name])
            try? sequenceStore.save(to: siteDirectory)
        }
        observations = observations.appending(observation)
        if observations.observations.count > FieldJournal.recentLimit {
            observations = FieldObservationLog(observations: Array(observations.observations.suffix(FieldJournal.recentLimit)))
        }
        try? journal.commit(observation)
        observationCount = journal.count()
        rememberSession()
    }

    private func rememberSession() {
        try? journal.save(FieldSession(
            tab: tab.rawValue,
            projectName: drawing.project?.name,
            workID: workCatalog.selected.id,
            fixBeganAt: controlFix.fixBeganAt,
            fixEpochCount: controlFix.epochCount,
            fixRestarted: controlFix.restarted,
            fixPosition: controlFix.latest
        ))
    }

    private func persistFix(force: Bool) {
        let now = Date()
        if !force, now.timeIntervalSince(lastFixSave) < 1 { return }
        lastFixSave = now
        rememberSession()
    }

    func resumeGNSS() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        if showsRTK || rtkSession?.mode == .rtk { return }
        #endif
        gnss.resume()
    }

    #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
    func openRTK() {
        pauseGNSS()
        showsRTK = true
    }
    #endif

    func pauseGNSS() {
        gnss.pause()
    }

    func scanGNSS() {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        if rtkSession?.mode == .rtk { return }
        #endif
        gnssChoices = []
        gnss.scan()
    }

    func chooseGNSS(_ id: String) {
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        if rtkSession?.mode == .rtk { return }
        #endif
        gnss.choose(id)
    }

    private func apply(_ reading: PositionReading) {
        pendingReading = reading
        readingUI.submit { [weak self] in
            guard let self, let reading = self.pendingReading else { return }
            self.commit(reading)
        }
    }

    /// 画面へ出す位置は秒10回まで。方位のたびに全体を描き直すと、タップが届かなくなる。
    private func commit(_ reading: PositionReading) {
        self.reading = reading
        noteR10Tilt(reading)
        if let position = reading.position { suggestCountry(at: position) }
        if stakeoutCamera || cadStaking { followCad() }
        refreshPrecisionGate()
        if let position = reading.position {
            let wasRecording = controlFix.canRecord
            let transition = StageLadder.step(held: stageTransition.stage, reported: position)
            stageTransition = transition
            epochWatch.observe(position)
            if instrument.complianceEnabled {
                let fix = position.fixQuality == .rtkFix
                let seconds = fix ? epochWatch.duration(at: position.timestamp) : nil
                if let event = observationBeat.update(fix: fix, fixSeconds: seconds) {
                    ObservationBeatCue.play(event)
                }
            } else {
                observationBeat.reset()
            }
            let began = controlFix.fixBeganAt
            let wasRestarted = controlFix.restarted
            controlFix.observe(position, at: position.timestamp)
            if wasRecording && !StageGate.allowsRecording(workID: "boundary", stage: transition.stage) {
                if controlFix.canRecord {
                    controlFix.abort()
                }
                captureMessage = Self.stageDroppedRecording
            }
            captureMessage = StageDropNotice.resolve(
                current: captureMessage,
                stage: transition.stage,
                quality: position.fixQuality
            )
            persistFix(force: controlFix.fixBeganAt != began || controlFix.restarted != wasRestarted)
        }
        updateWalk()
        if let position = navigationReading.position, position.isPlottable {
            drawing.noteReference(
                latitude: position.latitudeDegrees,
                longitude: position.longitudeDegrees,
                name: "現在地"
            )
        }
        applyShareGate()
        radio.rename(crew.displayName)
        radio.refreshSpace()
        refreshSOS()
        noteDisasterMotion()
        if extras.firstResponse, firstDesk.episode?.active == true {
            publishFirst(speak: false)
        } else if extras.firstResponse {
            refreshAidArrows()
        }
        trackIncidents()
        refreshVisibleControlPoints()
        guard followUser, let position = navigationReading.position, position.isPlottable else { return }
        viewport = camera.update(for: position)
    }

    func applyShareGate(now: Date = Date()) {
        let position = navigationReading.position
        let plottable = position?.isPlottable == true
        let state = extras.sharesLocation
            ? LocationPrivacy.gate(
                hasFix: plottable,
                latitude: position?.latitudeDegrees ?? 0,
                longitude: position?.longitudeDegrees ?? 0,
                at: now,
                fence: drawing.project?.siteFence,
                hours: drawing.project?.workHours,
                paused: sharePaused
            )
            : ShareState.unset
        locationShare = state
        if extras.usesNearby || state.shares {
            crew.note(
                position: position,
                project: drawing.project,
                radius: drawing.machineRadiusMeters,
                root: drawing.projectsRoot,
                broadcast: state.shares,
                alert: extras.proximity,
                listen: extras.usesNearby,
                now: now
            )
        } else {
            crew.standDown()
        }
        shareViewers = LocationPrivacy.viewers(
            sharing: state.shares,
            peers: crew.peers.map { ShareViewer(id: $0.id, name: $0.name, role: $0.role.label) }
        )
    }

    func setSharePaused(_ paused: Bool) {
        sharePaused = paused
        applyShareGate()
    }

    func placeFence(radiusMeters: Double) {
        guard drawing.project != nil else {
            privacyMessage = "先にプロジェクトを作ってください。"
            return
        }
        guard let position = workingReading.position, position.isPlottable else {
            privacyMessage = "現在地がまだ無いので、中心を置けません。"
            return
        }
        let radius = LocationPrivacy.radiusMeters(radiusMeters)
        drawing.setSiteFence(SiteFence(
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            radiusMeters: radius
        ))
        privacyMessage = "現場の中心を現在地にしました。半径\(Int(radius))m。"
        applyShareGate()
    }

    func updateFenceRadius(_ meters: Double) {
        guard var fence = drawing.project?.siteFence else {
            privacyMessage = "先に現在地を現場の中心にしてください。"
            return
        }
        fence.radiusMeters = LocationPrivacy.radiusMeters(meters)
        drawing.setSiteFence(fence)
        privacyMessage = "半径を\(Int(fence.radiusMeters))mにしました。"
        applyShareGate()
    }

    func saveWorkHours(start: Int, end: Int) {
        guard drawing.project != nil else {
            privacyMessage = "先にプロジェクトを作ってください。"
            return
        }
        guard start >= 0, end <= 24, start < end else {
            privacyMessage = "作業時間は、同じ日の中で開始より終了を遅くしてください。"
            return
        }
        drawing.setWorkHours(WorkHours(startHour: start, endHour: end))
        privacyMessage = "作業時間を\(start)時から\(end)時までにしました。"
        applyShareGate()
    }

    private func trackIncidents(now: Date = Date()) {
        guard extras.recordsIncidents else { return }
        guard let project = drawing.project else { return }
        if restoredIncidentProject != project.name {
            restoredIncidentProject = project.name
            incidents.restore(projectName: project.name, at: drawing.projectsRoot)
        }
        var batch: [IncidentSample] = []
        if let position = navigationReading.position, position.isPlottable {
            batch.append(IncidentSample(
                at: now,
                id: crew.deviceID,
                name: crew.displayName,
                role: crew.role,
                latitudeDegrees: position.latitudeDegrees,
                longitudeDegrees: position.longitudeDegrees,
                horizontalAccuracyMeters: position.horizontalAccuracyMeters,
                courseDegrees: position.courseDegrees,
                headingDegrees: position.headingDegrees
            ))
        }
        for peer in crew.peers {
            batch.append(IncidentSample(
                at: peer.sentAt,
                id: peer.id,
                name: peer.name,
                role: peer.role,
                latitudeDegrees: peer.latitudeDegrees,
                longitudeDegrees: peer.longitudeDegrees,
                horizontalAccuracyMeters: peer.horizontalAccuracyMeters,
                courseDegrees: peer.courseDegrees,
                headingDegrees: peer.headingDegrees
            ))
        }
        incidents.observe(batch, projectName: project.name, at: drawing.projectsRoot)
        closeIncidents(now: now)
    }

    private func closeIncidents(now: Date) {
        guard let project = drawing.project else { return }
        incidents.relay.isReachable = radio.relayReachable
        fallRelay.isReachable = radio.relayReachable
        fallRelay.flush()
        sosRelay.isReachable = radio.relayReachable
        sosRelay.flush()
        aidRelay.isReachable = radio.relayReachable
        aidRelay.flush()
        flushDisasterSync()
        readMeshBattery()
        relayDisasterHeld(now: now)
        let results = (try? incidents.closeDue(
            projectName: project.name,
            at: drawing.projectsRoot,
            now: now,
            speeches: crew.recentSpeeches(),
            radio: radioClips(around: now),
            audio: radio.audioData()
        )) ?? []
        if !results.isEmpty {
            let sent = results.contains { $0.delivery == .sent }
            incidentNote = sent
                ? "ヒヤリハット報告書を記録し、P510へ渡しました"
                : "ヒヤリハット報告書を記録簿に入れました。P510にはまだ渡していません"
        }
        incidents.flush(projectName: project.name, at: drawing.projectsRoot, now: now)
        incidentOpen = incidents.latestID != nil
        if !results.isEmpty {
            reloadIncidentStats()
        }
    }

    func reloadIncidentStats() {
        guard let project = drawing.project else {
            incidentStatRows = []
            incidentHeat = []
            sealedIncidents = []
            return
        }
        incidentStatRows = IncidentStats.load(project: project, at: drawing.projectsRoot, anonymize: anonymizeStats)
        incidentHeat = IncidentStats.heat(incidentStatRows)
        sealedIncidents = IncidentBook.sealed(projectName: project.name, at: drawing.projectsRoot)
            .sorted { $0.occurredAt > $1.occurredAt }
            .prefix(8)
            .map { record in
                SealedIncidentRow(
                    id: record.id,
                    title: "\(AccidentReport.clock(record.occurredAt)) \(record.trigger.label) \(record.work.kind)"
                )
            }
    }

    func exportAccidentReport(_ id: UUID, names: AccidentNames) {
        guard let project = drawing.project else {
            statMessage = "先にプロジェクトを作ってください。"
            return
        }
        do {
            let result = try AccidentBook.export(
                incidentID: id,
                projectName: project.name,
                at: drawing.projectsRoot,
                names: names,
                generatedAt: Date()
            )
            statMessage = "対外説明を書きました。照合は\(result.status)です。\(result.fileName)"
        } catch {
            statMessage = "対外説明を書けませんでした。"
        }
    }

    func noteAmbulance(_ id: UUID) {
        guard let project = drawing.project else {
            statMessage = "先にプロジェクトを作ってください。"
            return
        }
        let stamp = AidStamp(at: Date(), text: "救急到着")
        if incidents.open[id] != nil {
            do {
                try incidents.noteAid(stamp, incidentID: id, projectName: project.name, at: drawing.projectsRoot)
                incidentNote = "救急到着を記録しました"
            } catch {
                incidentNote = "確定した記録には足せません。"
            }
            return
        }
        do {
            _ = try AccidentBook.append(text: "救急到着", at: Date(), incidentID: id, projectName: project.name, root: drawing.projectsRoot)
            statMessage = "救急到着を追記しました。記録.jsonは変えていません。"
        } catch {
            statMessage = "救急到着を追記できませんでした。"
        }
    }

    private var siteAddress: String? {
        let raw = drawing.project?.siteAid?.address.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    func exportIncidentStats() {
        guard let project = drawing.project else {
            statMessage = "先にプロジェクトを作ってください。"
            return
        }
        reloadIncidentStats()
        do {
            _ = try IncidentStats.writeCSV(incidentStatRows, projectName: project.name, at: drawing.projectsRoot)
            statsRelay.isReachable = radio.relayReachable
            let csv = IncidentStats.csv(incidentStatRows)
            let delivery = statsRelay.submit(csv: csv)
            statMessage = delivery == .sent
                ? "集計CSVを書き、P510へ渡しました"
                : "集計CSVを記録簿に書きました。P510にはまだ渡していません"
        } catch {
            statMessage = "集計CSVを書けませんでした。"
        }
    }

    private func radioClips(around now: Date) -> [IncidentRadioClip] {
        radio.recentUtterances().compactMap { utterance in
            let end = utterance.endedAt ?? utterance.startedAt
            let overlaps = end.timeIntervalSince(now) >= -IncidentBook.beforeSeconds
                && utterance.startedAt.timeIntervalSince(now) <= IncidentBook.afterSeconds
            guard overlaps else { return nil }
            return IncidentRadioClip(
                id: utterance.id,
                speaker: utterance.speaker,
                startedAt: utterance.startedAt,
                endedAt: utterance.endedAt,
                stationText: utterance.station?.text,
                audioByteCount: utterance.audioByteCount,
                delivered: utterance.delivered
            )
        }
    }

    private func incidentStrokes(around position: GeodeticPosition) -> [IncidentStroke] {
        guard let line = drawing.stationLine,
              let origin = PlaneRectangular.forward(
                latitudeDegrees: position.latitudeDegrees,
                longitudeDegrees: position.longitudeDegrees,
                zone: line.zone
              ) else { return [] }
        var east: [Double] = []
        var north: [Double] = []
        for vertex in line.vertices {
            let deltaEast = vertex.x - origin.eastingMeters
            let deltaNorth = vertex.y - origin.northingMeters
            if abs(deltaEast) < 150, abs(deltaNorth) < 150 {
                east.append(deltaEast)
                north.append(deltaNorth)
            } else if !east.isEmpty {
                break
            }
        }
        guard east.count >= 2 else { return [] }
        return [IncidentStroke(eastMeters: east, northMeters: north)]
    }

    private static var posix: Locale { Locale(identifier: "en_US_POSIX") }

    private static func meters(_ value: Double) -> String {
        String(format: "%.2fm", locale: posix, value)
    }

    private var headingNow: Double? {
        if let heading = reading.position?.headingDegrees, heading.isFinite { return heading }
        if let course = reading.position?.courseDegrees, course.isFinite { return course }
        return nil
    }

    private func ingestSteps(_ slot: PaceSlot, _ total: Int) {
        switch slot {
        case .calibration:
            calibrationSteps = total
        case .measure:
            measureSteps = total
            measureBridge?.add(totalSteps: total, headingDegrees: headingNow)
            refreshPace()
        case .bridge:
            bridgeSteps = max(bridgeSteps, total)
            deadReckon?.add(totalSteps: bridgeSteps, headingDegrees: headingNow)
            refreshBridge()
        }
    }

    private func updateWalk() {
        guard StepHardware.available else {
            if walkMode == .bridge { finishBridge(restored: false) }
            return
        }
        let desired = PaceMath.nextMode(current: walkMode, accuracyMeters: reading.position?.horizontalAccuracyMeters)
        if desired == .bridge {
            guard pace.strideMeters != nil else {
                if walkMode == .bridge { finishBridge(restored: false) }
                return
            }
            if walkMode != .bridge {
                guard startBridge() else { return }
            }
            deadReckon?.add(totalSteps: bridgeSteps, headingDegrees: headingNow)
            refreshBridge()
        } else if walkMode == .bridge {
            finishBridge(restored: true)
        }
    }

    @discardableResult
    private func startBridge() -> Bool {
        guard let stride = pace.strideMeters,
              let position = workingReading.position,
              position.isPlottable else { return false }
        walkMode = .bridge
        bridgeNotice = nil
        bridgeSteps = 0
        bridgeSeenX = nil
        bridgeSeenZ = nil
        deadReckon = WalkBridge(
            originLatitude: position.latitudeDegrees,
            originLongitude: position.longitudeDegrees,
            strideMeters: stride,
            slope: pace.slope,
            factorOverride: pace.factorOverride
        )
        paceSession.watch(.bridge, from: Date())
        holdPaceVision()
        refreshBridge()
        return true
    }

    private func finishBridge(restored: Bool) {
        walkMode = .gnss
        deadReckon = nil
        bridgeFix = nil
        bridgeSteps = 0
        bridgeSeenX = nil
        bridgeSeenZ = nil
        bridgeNotice = restored ? "GNSSに戻りました。" : nil
        paceSession.unwatch(.bridge)
        releasePaceVisionIfIdle()
    }

    private func refreshPace() {
        paceFix = measureBridge?.place()
    }

    private func refreshBridge() {
        guard walkMode == .bridge else { return }
        bridgeFix = deadReckon?.place()
    }

    private func holdPaceVision() {
        guard !paceVisionOn else { return }
        paceVisionOn = true
        SurveyVision.shared.add(paceVision) { [weak self] frame in
            self?.notePaceVision(frame)
        }
    }

    private func releasePaceVisionIfIdle() {
        guard !pacing, walkMode != .bridge, paceVisionOn else { return }
        paceVisionOn = false
        SurveyVision.shared.remove(paceVision)
        paceYaw = nil
        measureSeenX = nil
        measureSeenZ = nil
        bridgeSeenX = nil
        bridgeSeenZ = nil
    }

    private func notePaceVision(_ frame: VisionFrame) {
        guard frame.quality != .lost else { return }
        if paceYaw == nil {
            guard let heading = headingNow,
                  let forward = PaceMath.forwardFromPlusZ(x: frame.forwardX, z: frame.forwardZ),
                  let yaw = PaceMath.yawOfPlusZ(headingDegrees: heading, forwardFromPlusZDegrees: forward) else { return }
            paceYaw = yaw
        }
        guard let yaw = paceYaw else { return }
        if pacing, var track = measureBridge {
            if measureSeenX == nil {
                measureSeenX = frame.x
                measureSeenZ = frame.z
            }
            if let originX = measureSeenX, let originZ = measureSeenZ,
               let moved = PaceMath.horizontal(dx: frame.x - originX, dz: frame.z - originZ, yawDegrees: yaw) {
                track.setVisual(east: moved.east, north: moved.north)
                measureBridge = track
                refreshPace()
            }
        }
        if walkMode == .bridge, var track = deadReckon {
            if bridgeSeenX == nil {
                bridgeSeenX = frame.x
                bridgeSeenZ = frame.z
            }
            if let originX = bridgeSeenX, let originZ = bridgeSeenZ,
               let moved = PaceMath.horizontal(dx: frame.x - originX, dz: frame.z - originZ, yawDegrees: yaw) {
                track.setVisual(east: moved.east, north: moved.north)
                deadReckon = track
                refreshBridge()
            }
        }
    }

    private static func message(for error: TileDownloadError) -> String {
        switch error {
        case let .tooManyTiles(count, limit):
            return "範囲が広すぎます（\(count)枚、上限\(limit)）。拡大してから保存してください。"
        case .invalidBounds:
            return "この範囲は保存できません"
        case .nothingSaved:
            return "保存できませんでした。電波を確認してください。"
        }
    }
}

/// センサの表示更新を秒10回に揃える。連続した値は最後の一つを残す。
private final class UIThrottle {
    private let interval: TimeInterval
    private var last = Date.distantPast
    private var trailing: DispatchWorkItem?

    init(interval: TimeInterval = 0.1) {
        self.interval = interval
    }

    func submit(_ body: @escaping () -> Void) {
        let elapsed = Date().timeIntervalSince(last)
        if elapsed >= interval {
            last = Date()
            trailing?.cancel()
            trailing = nil
            body()
            return
        }
        trailing?.cancel()
        let wait = interval - elapsed
        let item = DispatchWorkItem { [weak self] in
            self?.last = Date()
            self?.trailing = nil
            body()
        }
        trailing = item
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)
    }
}

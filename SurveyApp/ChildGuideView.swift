import SwiftUI
import UIKit
import AudioToolbox
import SurveyCore
import ArtsAdvance

/// 子機（iPhone）の誘導。QR で現場に参加したあと、司令塔が割り振った点へ誘導し、観測を送って合否を受け取る。
/// 音だけで知らせる（振動は使わない）。
@MainActor
final class ChildGuideModel: ObservableObject {
    /// 参加を申し込んだ現場がある時だけ、入口のボタンを出す。
    static let joinedKey = "arts.child.joined"

    let store: ChildGuideStore
    private weak var field: FieldModel?
    @Published private(set) var observing = false
    @Published private(set) var fixSeconds: TimeInterval = 0
    @Published private(set) var requiredSeconds: TimeInterval = 10
    private var window = ObservationWindow()
    private var beat = ObservationBeat(requiredSeconds: 10)
    private var fixSince: Date?
    private var lastStatus: Date?
    private var lastPosition: GeodeticPosition?
    private var timer: Timer?

    init(account: ArtsAccount, field: FieldModel) {
        self.field = field
        let id = account.identity
        var base = account.base
        while base.hasSuffix("/") { base.removeLast() }
        let token = id?.token ?? ""
        let config = GatewayConfig(baseURL: URL(string: base + "/field")!, deviceID: id?.deviceId ?? "", token: { token })
        let queue = OfflineQueue(file: OfflineQueue.childFile(deviceID: id?.deviceId ?? ""))
        store = ChildGuideStore(child: Child(client: GatewayClient(config: config), queue: queue))
        store.onChange = { [weak self] in self?.objectWillChange.send() }
        store.onCue = { ChildGuideCue.play($0) }
    }

    var phase: ChildGuideStore.Phase { store.phase }

    func start() {
        Task { await tick() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancelObservation()
    }

    /// 定期の取り直し。貯めた観測を先に送り、承認・割り振りの変化を拾う。
    func tick() async {
        guard !observing else { return }
        if store.phase == .guiding { _ = await store.flushQueue() }
        await store.refresh()
        if store.phase != .guiding { lastPosition = nil }
        await ensureGeoid()
    }

    /// 持っている範囲の外なら、一覧の広さの限りでジオイドを取り、標高に使う。
    func ensureGeoid() async {
        guard let field, let held = field.drawing.heights, let p = lastPosition ?? field.reading.position else { return }
        if held.undulation(latitude: p.latitudeDegrees, longitude: p.longitudeDegrees) != nil { return }
        guard let grid = await store.fetchGeoid(ref: held.geoid, latitude: p.latitudeDegrees, longitude: p.longitudeDegrees) else { return }
        _ = field.drawing.setHeights(SiteHeights(geoid: held.geoid, grids: held.grids + [grid]))
    }

    /// 測位が来るたびに呼ぶ。FIX の秒を数え、観測中なら拍子の音を鳴らす。
    /// 位置は参加中だけ送り、休憩中は送らない。
    func feed(_ p: GeodeticPosition?, paused: Bool = false, now: Date = Date()) {
        lastPosition = p
        let fix = p?.isTrustedRTKFix ?? false
        if fix { if fixSince == nil { fixSince = p?.timestamp ?? now } } else { fixSince = nil }
        fixSeconds = fixSince.map { max(0, (p?.timestamp ?? now).timeIntervalSince($0)) } ?? 0
        store.noteFix(fix, at: now)
        if observing, let p {
            window.observe(t: p.timestamp, solution: CommonObservation.solution(fromFixQuality: p.fixQuality.rawValue), pdop: p.pdop)
            if let e = beat.update(fix: fix, fixSeconds: fix ? fixSeconds : nil) {
                ObservationBeatCue.play(e)
                if e == .done { Task { await finishObservation() } }
            }
        }
        if ChildGuideStatus.shouldSend(guiding: store.phase == .guiding, paused: paused, last: lastStatus, now: now), let p {
            lastStatus = now
            let fixText = CommonObservation.solution(fromFixQuality: p.fixQuality.rawValue)
            let battery = Self.batteryPercent
            Task {
                await store.sendStatus(lat: p.latitudeDegrees, lon: p.longitudeDegrees, fix: fixText,
                                       hacc: p.horizontalAccuracyMeters, correctionSource: p.correctionSource ?? "",
                                       correctionAge: p.correctionAgeSeconds ?? 999, battery: battery)
            }
        }
    }

    func beginObservation() {
        guard let row = store.target else { return }
        requiredSeconds = store.requiredSeconds(for: row)
        beat = ObservationBeat(requiredSeconds: requiredSeconds)
        window.begin(at: Date())
        observing = true
    }

    func cancelObservation() {
        window.cancel()
        beat.reset()
        observing = false
    }

    /// 必要な秒数が満ちたら閉じて送る（ボタンで早めに閉じることもできる）。
    func finishObservation() async {
        guard observing, let row = store.target, let site = store.siteID, let m = store.manifest else { cancelObservation(); return }
        observing = false
        guard let span = window.end(at: Date()) else { return }
        let p = lastPosition
        await ensureGeoid()
        var o = CommonObservation(
            obsID: UUID().uuidString.lowercased(), siteID: site, pointID: row.pid, packVersion: m.version,
            workClass: row.workClass, observedAt: span.endedAt, durationS: span.durationS ?? 0,
            solution: CommonObservation.solution(fromFixQuality: p?.fixQuality.rawValue ?? "none"),
            sats: p?.satelliteCount, hAccM: p?.horizontalAccuracyMeters, vAccM: p?.verticalAccuracyMeters,
            crs: m.crs, lat: p?.latitudeDegrees, lon: p?.longitudeDegrees, ellH: p?.ellipsoidalHeightMeters)
        o.apply(span: span)
        o.measuredName = row.name
        o.name2 = field?.recordedDeviceName
        guard let placed = await store.place(o, point: m.point(row.pid)) else {
            store.note("\(row.name) の観測は、この現場の座標系の外です。送っていません。")
            return
        }
        await store.submit(placed)
    }

    /// 向かう点までの距離（m）と方角。点に緯度経度が無い・測位が無い時は nil。
    func heading(to row: ChildGuideStore.Row) -> (meters: Double, direction: String)? {
        guard let p = lastPosition, let lat = row.lat, let lon = row.lon else { return nil }
        let r = 6_371_000.0
        let φ1 = p.latitudeDegrees * .pi / 180, φ2 = lat * .pi / 180
        let dφ = φ2 - φ1, dλ = (lon - p.longitudeDegrees) * .pi / 180
        let a = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        let d = 2 * r * atan2(sqrt(a), sqrt(1 - a))
        var b = atan2(sin(dλ) * cos(φ2), cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)) * 180 / .pi
        if b < 0 { b += 360 }
        let names = ["北", "北東", "東", "南東", "南", "南西", "西", "北西"]
        return (d, names[Int((b + 22.5) / 45) % 8])
    }

    private static var batteryPercent: Int {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? -1 : Int((level * 100).rounded())
    }
}

/// 子機の知らせの音。振動は使わない。
enum ChildGuideCue {
    static func play(_ cue: ChildGuideStore.Cue) {
        #if !SURVEY_PLAYGROUND
        switch cue {
        case .newPoint: AudioServicesPlaySystemSound(1007)
        case .pointRemoved: AudioServicesPlaySystemSound(1006)
        case .resurvey: AudioServicesPlaySystemSound(1005)
        case .fixLostWarning: AudioServicesPlaySystemSound(1073)
        }
        #endif
    }
}

/// 「データ」画面の入口。現場に参加を申し込んだ端末だけに出す。
struct ChildGuideButton: View {
    @ObservedObject var field: FieldModel
    @EnvironmentObject private var account: ArtsAccountModel
    @AppStorage(ChildGuideModel.joinedKey) private var joined = false
    @State private var shows = false
    @EnvironmentObject private var childWatch: ChildQueueWatcher

    var body: some View {
        if joined {
            Button {
                shows = true
            } label: {
                Label("現場グループ（子機）", systemImage: "figure.walk.motion")
                    .font(SurveyType(18, .heavy))
                    .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints)
                    .background(SurveyColor.green)
                    .foregroundStyle(SurveyColor.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("open-child-guide")
            .onAppear { childWatch.start() }
            .fullScreenCover(isPresented: $shows) {
                ChildGuideView(field: field, model: childWatch.guide)
            }
        }
    }
}

struct ChildGuideView: View {
    @ObservedObject var field: FieldModel
    @ObservedObject var model: ChildGuideModel
    @EnvironmentObject private var childWatch: ChildQueueWatcher
    @Environment(\.dismiss) private var dismiss

    init(field: FieldModel, model: ChildGuideModel) {
        self.field = field
        self.model = model
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    content
                    if let m = model.store.message {
                        Text(m)
                            .font(SurveyType(17, .heavy))
                            .foregroundStyle(model.store.lastVerdict?.verdict == "pass" ? SurveyColor.green : SurveyColor.amber)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("child-message")
                    }
                }
                .padding(16)
            }
            .navigationTitle("子機の誘導")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                        .font(SurveyType(17, .heavy))
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取り直す") { Task { await model.tick() } }
                        .font(SurveyType(16, .heavy))
                        .disabled(model.store.busy || model.observing)
                }
            }
        }
        .modifier(SurveyScheme())
        .onAppear {
            childWatch.guideVisible = true
            model.feed(field.reading.position, paused: field.sharePaused)
        }
        .onDisappear { childWatch.guideVisible = false }
        .onChange(of: field.reading) { _, r in model.feed(r.position, paused: field.sharePaused) }
        .onChange(of: field.sharePaused) { _, paused in
            if !paused { model.feed(field.reading.position, paused: false) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let site = model.store.siteNo ?? model.store.siteID {
                Text("現場 \(site)" + (model.store.roverNo.map { "　\($0)" } ?? ""))
                    .font(SurveyType(20, .heavy))
            }
            if let crs = SiteCRS.zoneLabel(model.store.manifest?.crs) {
                Text(crs)
                    .font(SurveyType(15, .heavy))
                    .accessibilityIdentifier("child-crs")
            }
            if let p = field.reading.position {
                Text(CoordinateText.siteHeight(p, zone: SiteCRS.planeZone(model.store.manifest?.crs) ?? field.drawing.zone))
                    .font(SurveyType(15, .semibold))
                    .accessibilityIdentifier("child-height")
            }
            Text(fixLine)
                .font(SurveyType(15, .semibold))
                .foregroundStyle((field.reading.position?.isTrustedRTKFix ?? false) ? SurveyColor.green : SurveyColor.amber)
        }
    }

    private var fixLine: String {
        guard let p = field.reading.position else { return "測位を待っています" }
        if p.isTrustedRTKFix { return "FIX \(Int(model.fixSeconds)) 秒　水平 \(String(format: "%.3f", p.horizontalAccuracyMeters)) m" }
        return "\(p.solutionLabel)　FIX ではありません"
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            Text("現場の情報を取りに行っています。")
                .font(SurveyType(16, .heavy))
        case .waitingApproval:
            Text("司令塔の承認を待っています。承認されると自動で誘導が始まります。")
                .font(SurveyType(16, .heavy))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("child-waiting")
        case .loadingPack:
            Text("現場パックを受け取っています。")
                .font(SurveyType(16, .heavy))
        case .refused(let why):
            Text(why)
                .font(SurveyType(16, .heavy))
                .foregroundStyle(SurveyColor.amber)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("child-refused")
        case .guiding:
            guiding
        }
    }

    @ViewBuilder private var guiding: some View {
        if let row = model.store.target {
            VStack(alignment: .leading, spacing: 10) {
                Text(row.needsResurvey ? "測り直し: \(row.name)" : "次の点: \(row.name)")
                    .font(SurveyType(26, .heavy))
                    .accessibilityIdentifier("child-target")
                if let h = model.heading(to: row) {
                    Text("\(h.direction)へ \(String(format: h.meters < 10 ? "%.2f" : "%.1f", h.meters)) m")
                        .font(SurveyType(34, .heavy))
                        .monospacedDigit()
                }
                if model.observing {
                    ProgressView(value: min(model.fixSeconds, model.requiredSeconds), total: model.requiredSeconds)
                    Text("観測中　FIX \(Int(model.fixSeconds)) / \(Int(model.requiredSeconds)) 秒")
                        .font(SurveyType(18, .heavy))
                    Button("やめる", role: .destructive) { model.cancelObservation() }
                        .font(SurveyType(16, .heavy))
                } else {
                    Button {
                        model.beginObservation()
                    } label: {
                        Text("観測を始める（FIX \(Int(model.store.requiredSeconds(for: row))) 秒）")
                            .font(SurveyType(20, .heavy))
                            .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints)
                            .background(SurveyColor.blue)
                            .foregroundStyle(SurveyColor.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.store.busy)
                    .accessibilityIdentifier("child-observe")
                }
            }
        } else {
            Text("割り振られた点はすべて終わりました。司令塔の指示を待ってください。")
                .font(SurveyType(18, .heavy))
                .foregroundStyle(SurveyColor.green)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("child-all-done")
        }
        let rest = model.store.remaining
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("担当の点（残り \(rest.count)）")
                    .font(SurveyType(15, .heavy))
                ForEach(rest) { r in
                    Button {
                        model.store.select(r.pid)
                    } label: {
                        HStack {
                            Text(r.name)
                            Spacer()
                            if r.needsResurvey { Text("測り直し").foregroundStyle(SurveyColor.amber) }
                            if r.pid == model.store.target?.pid { Image(systemName: "location.fill") }
                        }
                        .font(SurveyType(16, .semibold))
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.observing)
                }
            }
            .padding(.top, 8)
        }
    }
}

import Foundation
import SurveyCore

/// 右に出す物（左や中で選んだ物で変わる）。何も選んでいなければ採否の列。
public enum DetailTarget: Equatable, Sendable {
    case reviewQueue
    case rover(String)
    case point(String)
    case joinQR
    case surveyorLogin
    case createSite
    case closeSite
    /// 複数端末の接続状況一覧（機能2）。
    case devices
    /// 基準点の一覧（機能1）。
    case controlPoints
    /// 基準点1点。値は `ControlPoint.id`。
    case controlPoint(String)
    /// 測量データのスナップショット（機能3）。
    case snapshot
    /// 新点観測の操作（右の列）。
    case newPoint
    /// 差異の一覧と解決。
    case conflicts
}

/// iPad 司令塔の持ち物（画面の根）。ボードを 3 秒ごとに取り、取れない間も 1 秒ごとに灰色を進める。
/// 時計は差し替えられる（試験では手で進める）。SwiftUI には依らない（画面は ArtsAdvanceUI が包む）。
@MainActor
public final class AdvanceStore {
    public let commander: Commander
    public let clock: AdvanceClock
    public var onChange: (() -> Void)?

    public let requests: RequestsStore
    public let points: PointListStore
    public let assignment: AssignmentStore
    public let review: ReviewQueueStore
    public let joinQR: JoinQRStore
    public let login: SurveyorLoginStore
    public let site: SiteLifecycleStore
    public let controls: ControlPointStore
    public let sketches: TowerSketchBook
    public let conflicts: ConflictStore
    public let drawings: DrawingSyncStore

    public private(set) var board: BoardState?
    public private(set) var boardError: String?
    public private(set) var lastBoardOK: Date?
    /// ボードを取りに行った回数（試験・画面の点検用）。
    public private(set) var boardFetches = 0
    /// 計画点の pid ごとの、最後に測った名前。照合には使わない。
    public private(set) var lastLabels: [String: MeasuredLabel] = [:]
    public private(set) var detail: DetailTarget = .reviewQueue
    public private(set) var selectedRover: String?
    /// 接続状況一覧の絞り込み。
    public var deviceOverviewFilter: DeviceOverviewFilter = .all { didSet { changed() } }
    private var tracker = BoardTracker()
    public private(set) var schedule = PollSchedule()
    /// 直前に作ったスナップショット。共有シートへ渡す前に件数と時刻を見せる。
    public private(set) var lastSnapshot: SurveySnapshot?
    public private(set) var lastSnapshotData: Data?
    public private(set) var lastSnapshotURL: URL?
    public private(set) var snapshotMessage: String?
    /// 本番は capabilities.newpoint があるときだけ有効。デモは最初から有効。
    public var newPointObservationEnabled = false
    public private(set) var capabilities = AdvanceCapabilities.none
    public private(set) var book = BookSnapshot(version: 0, points: [], pending: [], openConflicts: 0)
    public private(set) var ingestedVersion = 0
    public var sketchPadExpanded = false { didSet { changed() } }
    public private(set) var bookMessage: String?
    /// 右の列で新点観測を始めたあと、地図のタップを受ける。
    public private(set) var newPointArmed = false
    public var newPointRover = "" { didSet { changed() } }
    public private(set) var pendingNewPoint: PlannedPoint?
    public private(set) var newPointMessage: String?
    public private(set) var newPointBusy = false
    /// 取り下げも含めて、一度使った pid・名前・uuid。
    private var reservedPointIDs: [String] = []
    private var loadedManifestVersion: Int?

    public init(commander: Commander, surveyor: String, clock: AdvanceClock = SystemClock(),
                plan: [PlannedPoint] = [], observations: [ObservedMark] = [], ledgerFile: URL? = nil,
                controlPoints: [ControlPoint] = [],
                sketchBucket: TowerSketchBucket = .live, sketchRoot: URL? = nil,
                drawingQueueFile: URL? = nil) {
        self.commander = commander; self.clock = clock
        requests = RequestsStore(commander: commander)
        points = PointListStore(plan: plan, observations: observations)
        assignment = AssignmentStore(commander: commander)
        review = ReviewQueueStore(commander: commander, surveyor: surveyor, ledgerFile: ledgerFile)
        joinQR = JoinQRStore(commander: commander, clock: clock)
        login = SurveyorLoginStore(commander: commander, clock: clock)
        site = SiteLifecycleStore(commander: commander)
        controls = ControlPointStore()
        sketches = TowerSketchBook(store: TowerSketchStore(bucket: sketchBucket, root: sketchRoot))
        conflicts = ConflictStore(commander: commander)
        drawings = DrawingSyncStore(commander: commander, file: drawingQueueFile)
        assignment.setPlan(plan)
        if !controlPoints.isEmpty { controls.replace(points: controlPoints, source: "seed") }
        let f: () -> Void = { [weak self] in self?.onChange?() }
        requests.onChange = f; points.onChange = f; assignment.onChange = f; review.onChange = f
        joinQR.onChange = f; login.onChange = f; site.onChange = f; controls.onChange = f
        sketches.onChange = f
        conflicts.onChange = f
        drawings.onChange = f
        sketches.onPersist = { [weak self] in
            guard let self, self.capabilities.drawings else { return }
            Task { await self.drawings.push(archive: self.sketches.archive) }
        }
        drawings.pointIDForSketch = { [weak self] raw in
            self?.pidForSketch(raw) ?? raw
        }
    }

    // MARK: 左・中の見え方（ボードから作るだけ）
    public var header: SiteHeaderModel {
        SiteHeaderModel.make(board: board, progress: points.plan.isEmpty ? nil : points.progress, boardError: boardError, lastOK: lastBoardOK, now: clock.now())
    }
    public var roverRows: [RoverRowModel] { board.map { RoverRowModel.rows($0, selected: selectedRover) } ?? [] }
    public var roverMarks: [RoverMark] {
        MapMarks.rovers(board, now: clock.now(), correction: controls.activeCorrection,
                        applyCorrection: controls.applyCorrectionToDisplay)
    }
    public var planMarks: [PlanMark] {
        MapMarks.plan(points.progress, assignment: assignment.draft, observations: points.observations)
    }
    public var pointFixes: [String: TowerPointFix] {
        TowerSketchGeometry.fixes(plan: points.plan, observations: points.observations)
    }
    public var sketchLines: [TowerResolvedPath] {
        sketches.archive.visibleLines.map {
            TowerSketchGeometry.resolve(id: $0.id, pointIDs: $0.pointIDs, colorCode: $0.colorCode,
                                        lineStyleCode: $0.lineStyleCode, closed: false, fixes: pointFixes)
        }
    }
    public var sketchAreas: [TowerResolvedPath] {
        sketches.archive.visibleAreas.map {
            TowerSketchGeometry.resolve(id: $0.id, pointIDs: $0.pointIDs, colorCode: $0.colorCode,
                                        lineStyleCode: $0.lineStyleCode, closed: true, fixes: pointFixes)
        }
    }
    public var sketchDraft: TowerResolvedPath? {
        guard sketches.isDrawing, !sketches.draftPointIDs.isEmpty else { return nil }
        return TowerSketchGeometry.resolve(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
            pointIDs: sketches.draftPointIDs,
            colorCode: sketches.draftColorCode,
            lineStyleCode: sketches.draftLineStyleCode,
            closed: sketches.tool == .area && sketches.draftPointIDs.count >= 3,
            fixes: pointFixes
        )
    }
    public var controlMarks: [ControlMark] { MapMarks.controls(controls.points, crs: board?.crs ?? commander.crs) }
    public var mapOverlay: [MapOverlaySample] {
        MapOverlay.samples(plan: planMarks, rovers: roverMarks, controls: controlMarks)
    }
    public var roverDisplays: [RoverDisplay] {
        (board?.rovers ?? []).compactMap {
            RoverDisplayBuilder.make(tile: $0, crs: board?.crs, correction: controls.activeCorrection,
                                     applyCorrection: controls.applyCorrectionToDisplay, now: clock.now())
        }
    }
    public func roverDisplay(_ roverNo: String) -> RoverDisplay? {
        roverDisplays.first { $0.roverNo == roverNo }
    }
    public var controlRows: [ControlPointRow] {
        controls.rows(crs: board?.crs ?? commander.crs, now: clock.now())
    }
    private var siteCRSError: String?
    /// 系が決まらず、子機を平面に置けないとき。
    public var projectionNotice: String? {
        let crs = board?.crs ?? commander.crs
        if WorldSiteCRS.isWorld(crs), SiteCRS.planeZone(crs) == nil {
            return "この現場の座標系をまだ取得できていません" + (siteCRSError.map { "（\($0)）" } ?? "")
        }
        if SiteCRS.planeZone(crs) == nil {
            if (board?.rovers.contains { $0.latitude != nil && $0.longitude != nil } ?? false) || !controls.points.isEmpty {
                return "座標系が平面直角ではないので、子機と基準点は地図に置けません"
            }
        }
        return nil
    }
    public var selectedTile: RoverTile? { selectedRover.flatMap { r in board?.rovers.first { $0.roverNo == r } } }
    /// 下のボタンの［採否 (n)］。
    public var reviewBadge: Int { review.pendingCount }
    /// 端末ごとの接続と担当点。割り振りの下書きが変わればすぐ変わる。
    public var deviceOverview: DeviceOverviewModel {
        DeviceOverview.make(
            board: board, draft: assignment.draft, pointNames: assignment.pointNames, plan: points.plan,
            progress: points.progress, rovers: assignment.rovers, isDirty: assignment.isDirty,
            isBehindServer: assignment.isBehindServer, needsReload: assignment.needsReload,
            filter: deviceOverviewFilter)
    }

    // MARK: 開く・回す
    /// 既にある現場を開き直す（/v1/me の site_id）。
    public func open(siteID: String) async {
        do {
            try await commander.adoptSite(siteID); site.adopted(siteID); sketches.load(siteID: siteID); boardError = nil
            await refreshCapabilities()
            await refreshPlanFromManifest(force: true)
            await assignment.load()
            _ = try? await commander.loadPack()    // 版がまだ無い現場もある（無ければ版は見ない）
            if let files = try? await commander.fetchPackFiles() { controls.loadPackFiles(files) }
            await refreshAdvanceSync()
        }
        catch { boardError = advanceMessage(error) }
        schedule.fetchSoon(); await tick()
    }

    /// 目録を読んで計画に入れる。目録が無い現場でも落とさない。版が同じなら読み直さない。
    public func refreshPlanFromManifest(force: Bool = false) async {
        do {
            let doc = try await commander.loadManifestDocument()
            if !force, loadedManifestVersion == doc.version { return }
            loadedManifestVersion = doc.version
            let crs = board?.crs ?? commander.crs ?? doc.pack.crs
            let server = doc.pack.points.map { NewPointObservation.plannedPoint(from: $0, crs: crs) }
            for p in server {
                reservedPointIDs.append(p.pid)
                reservedPointIDs.append(p.name)
                if let u = p.bookUUID { reservedPointIDs.append(u) }
            }
            applyPlan(NewPointObservation.mergePlan(server: server, local: points.plan))
            if !assignment.isDirty { await assignment.load(keepDraft: true) }
        } catch GatewayError.notFound {
            // 目録がまだ無い現場。今の計画のまま続ける。
        } catch {
            // 指紋違いなども、開いている画面は落とさない。
        }
    }

    private func applyPlan(_ plan: [PlannedPoint]) {
        points.setPlan(plan)
        assignment.setPlan(plan)
    }

    /// 1秒ごとに呼ぶ。3秒たっていればボードを取る（取れなければ時間だけ進める）、そうでなければ灰色だけ進める。
    public func tick() async {
        let now = clock.now()
        guard case .open = site.phase else { changed(); return }
        switch schedule.next(now: now) {
        case .fetchBoard:
            boardFetches += 1
            do {
                let j = try await commander.rawBoard()
                let b = tracker.ingest(j, now: clock.now())
                do { try await commander.followSiteCRS(b.crs); siteCRSError = nil } catch { siteCRSError = advanceMessage(error) }   // 次のボードでまた取りに行く
                apply(b); boardError = nil; lastBoardOK = clock.now()
                await refreshPlanFromManifest()
                await refreshPointLabels()
                await refreshAdvanceSync()
                if drawings.pending { await drawings.flush() }
            } catch {
                boardError = advanceMessage(error)
                if let v = tracker.view(now: clock.now()) { apply(v) }   // 取れない間も灰色は進める
            }
        case .advanceGray:
            if let v = tracker.view(now: now) { apply(v) }
        }
        joinQR.tick()
        changed()
    }

    /// `/points` の last_label だけを覚える。計画点の照合は pid と計画点名のまま。
    public func measuredNote(for pointName: String) -> String? {
        lastLabels[pointName]?.note
    }

    private func refreshPointLabels() async {
        guard let states = try? await commander.pointStates() else { return }
        var next: [String: MeasuredLabel] = [:]
        var plan = points.plan
        var planChanged = false
        for row in states.points {
            if let label = row.lastLabel {
                next[row.pid] = label
                if let name = row.name, !name.isEmpty { next[name] = label }
            }
            // 将来の last_measured が無ければ何もしない。仮の位置とのずれでは不合格にしない。
            guard let measured = row.lastMeasured else { continue }
            guard let index = plan.firstIndex(where: { $0.id == PointName.key(row.pid) || PointName.key($0.name) == PointName.key(row.name ?? "") }) else { continue }
            guard plan[index].isNewPoint else { continue }
            if let n = measured.n { plan[index].northing = n }
            if let e = measured.e { plan[index].easting = e }
            if let h = measured.h { plan[index].height = h }
            if plan[index].northing == nil || plan[index].easting == nil,
               let lat = measured.lat, let lon = measured.lon,
               let plane = SitePlane.project(latitude: lat, longitude: lon, crs: board?.crs ?? commander.crs) {
                plan[index].northing = plane.northing
                plan[index].easting = plane.easting
            }
            plan[index].newPointPhase = "measured"
            planChanged = true
        }
        lastLabels = next
        if planChanged { applyPlan(plan) }
    }

    public func startNewPointObservation() {
        guard newPointObservationEnabled else {
            newPointMessage = AdvanceStoreError.newPointDisabled.message
            detail = .newPoint
            changed()
            return
        }
        newPointArmed = true
        newPointMessage = "地図の測りたい場所を押してください"
        detail = .newPoint
        changed()
    }

    public func cancelNewPointObservation() {
        newPointArmed = false
        pendingNewPoint = nil
        newPointMessage = nil
        detail = .reviewQueue
        changed()
    }

    /// 地図のタップ。新点観測を右で始めたあとだけ仮の点を置く。
    public func placeProvisionalPoint(latitude: Double, longitude: Double) {
        guard newPointObservationEnabled, newPointArmed else { return }
        let crs = board?.crs ?? commander.crs
        guard let plane = SitePlane.project(latitude: latitude, longitude: longitude, crs: crs) else {
            newPointMessage = "この現場の座標系では、押した場所を平面に置けません"
            changed()
            return
        }
        let usedPIDs = points.plan.map(\.pid) + reservedPointIDs
        let usedNames = points.plan.map(\.name)
        let usedUUIDs = points.plan.compactMap(\.bookUUID)
        let identity = NewPointObservation.nextIdentity(existingPIDs: usedPIDs, existingNames: usedNames, existingUUIDs: usedUUIDs, reserved: reservedPointIDs)
        reservedPointIDs.append(contentsOf: [identity.pid, identity.name, identity.bookUUID])
        let point = PlannedPoint(
            name: identity.name, northing: plane.northing, easting: plane.easting,
            pid: identity.pid, bookUUID: identity.bookUUID, workClass: NewPointObservation.workClass,
            provisionalNorthing: plane.northing, provisionalEasting: plane.easting,
            newPointPhase: "provisional")
        var plan = points.plan.filter { $0.id != point.id }
        plan.append(point)
        applyPlan(plan)
        pendingNewPoint = point
        newPointMessage = "\(point.name) を仮に置きました。子機を選んで「ここを測って」を押してください"
        detail = .newPoint
        changed()
    }

    /// 右の列の送信。デモは仮サーバーへ、本番の処理は目録→割り振りの順。
    @discardableResult
    public func sendNewPointOrder() async -> Bool {
        guard newPointObservationEnabled else {
            newPointMessage = AdvanceStoreError.newPointDisabled.message
            changed()
            return false
        }
        guard let pending = pendingNewPoint, let latLon = provisionalLatLon(pending) else {
            newPointMessage = AdvanceStoreError.newPointNeedsTap.message
            changed()
            return false
        }
        let rover = PointName.key(newPointRover)
        guard assignment.rovers.contains(rover) else {
            newPointMessage = AdvanceStoreError.newPointNeedsRover.message
            changed()
            return false
        }
        newPointBusy = true; changed()
        defer { newPointBusy = false; changed() }
        do {
            var assign: [String: [String]] = [:]
            for (pidKey, r) in assignment.saved {
                let pid = assignment.planPoints[pidKey]?.pid ?? pidKey
                assign[r, default: []].append(pid)
            }
            let identity: NewPointObservation.Identity
            if capabilities.newpoint {
                let reply = try await commander.createNewPoint(
                    idem: "np-\(pending.pid)-\(pending.name)",
                    name: pending.name,
                    lat: latLon.latitude, lon: latLon.longitude,
                    n: pending.provisionalNorthing ?? pending.northing ?? 0,
                    e: pending.provisionalEasting ?? pending.easting ?? 0,
                    h: pending.provisionalHeight,
                    rover: rover)
                let pid = AdvanceJSON.text(reply["pid"]) ?? AdvanceJSON.text(reply["point_uuid"]) ?? pending.pid
                let name = AdvanceJSON.text(reply["name"]) ?? pending.name
                identity = NewPointObservation.Identity(pid: pid, name: name, bookUUID: AdvanceJSON.text(reply["point_uuid"]) ?? pid)
            } else {
                let local = NewPointObservation.Identity(pid: pending.pid, name: pending.name, bookUUID: pending.bookUUID ?? "")
                let sent = try await NewPointObservation.publishAndAssign(
                    commander: commander, identity: local,
                    latitude: latLon.latitude, longitude: latLon.longitude,
                    northing: pending.provisionalNorthing ?? pending.northing ?? 0,
                    easting: pending.provisionalEasting ?? pending.easting ?? 0,
                    rover: rover, currentAssign: assign)
                identity = sent.identity
            }
            if identity.pid != pending.pid || identity.name != pending.name {
                var plan = points.plan.filter { $0.id != pending.id }
                var renamed = pending
                renamed.pid = identity.pid
                renamed.name = identity.name
                renamed.bookUUID = identity.bookUUID
                plan.append(renamed)
                applyPlan(plan)
                pendingNewPoint = renamed
            }
            await refreshPlanFromManifest(force: true)
            await assignment.load(keepDraft: true)
            newPointArmed = false
            newPointMessage = "\(identity.name) を \(rover) へ送りました。測り終わるまで待ちます"
            schedule.fetchSoon()
            return true
        } catch {
            newPointMessage = advanceMessage(error)
            return false
        }
    }

    private func provisionalLatLon(_ point: PlannedPoint) -> (latitude: Double, longitude: Double)? {
        guard let n = point.provisionalNorthing ?? point.northing, let e = point.provisionalEasting ?? point.easting else { return nil }
        return SitePlane.inverse(northing: n, easting: e, crs: board?.crs ?? commander.crs)
    }

    /// 回し続ける（画面が出ている間）。Task を止めるか、現場が閉じたら終わる。
    public func run() async {
        while !Task.isCancelled {
            if case .closed = site.phase { return }
            await tick()
            if login.payload != nil { await login.poll() }
            do { try await clock.sleep(seconds: PollSchedule.grayInterval) } catch { return }
        }
    }

    // MARK: 選ぶ
    public func selectRover(_ r: String?) { selectedRover = r; detail = r.map { .rover($0) } ?? .reviewQueue; changed() }
    public func selectPoint(_ name: String?) {
        if let row = points.select(name) { detail = .point(row.id) } else { detail = .reviewQueue }
        changed()
    }
    public func show(_ d: DetailTarget) { detail = d; changed() }
    public func selectControlPoint(_ id: String?) {
        if let point = controls.select(id) { detail = .controlPoint(point.id) }
        else { detail = .controlPoints }
        changed()
    }
    public func setApplyControlCorrection(_ on: Bool) {
        controls.applyCorrectionToDisplay = on
        changed()
    }

    // MARK: 操作（成功したら次の1秒でボードを取り直す）
    public func approve(_ rid: String) async { if await requests.approve(rid) != nil { schedule.fetchSoon() }; changed() }
    public func removeSelectedRover() async {
        guard let t = selectedTile, let dev = t.deviceID else { return }
        if await requests.remove(deviceID: dev, roverNo: t.roverNo) { selectRover(nil); schedule.fetchSoon() }
    }
    public func saveAssignment() async { if await assignment.save() { schedule.fetchSoon() }; changed() }
    /// 残りの点（済みでなく、まだ誰にも付いていない点）を参加中の子機へ均等に割り振る。下書きだけ変え、送るのは保存。
    @discardableResult
    public func splitRemaining() -> Int {
        let done = Set(points.progress.rows.filter(\.isDone).map(\.point.id))
        do { let n = try assignment.splitEvenly(excluding: done); changed(); return n }
        catch { assignment.report(error); changed(); return 0 }
    }
    /// 閉じる前の文（未決の数）。
    public var closeWarning: String? { site.closeWarning(unreviewed: review.pendingCount) }
    public func closeSite(confirmed: Bool) async -> Bool {
        let ok = await site.close(unreviewed: review.pendingCount, confirmed: confirmed)
        if ok { joinQR.reset(); detail = .reviewQueue; selectedRover = nil; controls.select(nil) }
        changed(); return ok
    }

    /// 今の計画点・観測・採否・保存済みの割り振り・基準点・補正をひとまとめにする。下書きの割り振りは入れない。
    @discardableResult
    public func createSnapshot() -> SurveySnapshot? {
        do {
            let snap = try SnapshotBuilder.build(from: self)
            let data = try SurveySnapshotCodec.encode(snap)
            lastSnapshot = snap
            lastSnapshotData = data
            lastSnapshotURL = try writeSnapshotFile(data, named: SurveySnapshotCodec.fileName(for: snap))
            snapshotMessage = nil
            detail = .snapshot
            changed()
            return snap
        } catch let reject as SnapshotReject {
            snapshotMessage = reject.reason
            lastSnapshot = nil; lastSnapshotData = nil; lastSnapshotURL = nil
            detail = .snapshot
            changed()
            return nil
        } catch {
            snapshotMessage = "スナップショットを作れませんでした"
            lastSnapshot = nil; lastSnapshotData = nil; lastSnapshotURL = nil
            detail = .snapshot
            changed()
            return nil
        }
    }

    private func writeSnapshotFile(_ data: Data, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("artsx-snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func refreshCapabilities() async {
        do {
            let me = try await commander.me()
            capabilities = AdvanceCapabilities.parseMe(me)
        } catch {
            capabilities = .none
        }
        if capabilities.newpoint { newPointObservationEnabled = true }
        review.usesBookAdopt = capabilities.bookRead || capabilities.pendingObservations
        changed()
    }

    public func refreshAdvanceSync() async {
        guard capabilities.present else { return }
        if capabilities.bookRead || capabilities.pendingObservations {
            await refreshBook()
        }
        if capabilities.conflicts { await conflicts.refresh() }
        if capabilities.drawings, !drawings.pending {
            await drawings.pull(into: sketches)
        }
    }

    public func refreshBook() async {
        do {
            let snap = try await commander.fetchBook()
            book = snap
            ingestedVersion = snap.version
            review.baseVersion = snap.version
            applyBook(snap)
            for item in snap.pending {
                if let c = item.candidate() { _ = review.receive(c) }
            }
            bookMessage = nil
        } catch {
            bookMessage = advanceMessage(error)
        }
        changed()
    }

    public func tombstoneSelected(restore: Bool) async {
        guard capabilities.bookRead, let row = points.selectedRow else { return }
        let pid = row.point.pid.isEmpty ? row.point.name : row.point.pid
        do {
            let reply = try await commander.tombstoneBook(pointID: pid, restore: restore)
            if let v = AdvanceJSON.int(reply["version"]) {
                ingestedVersion = v
                review.baseVersion = v
            }
            await refreshBook()
            bookMessage = restore ? "\(row.point.name) を戻しました" : "\(row.point.name) を取り消しました"
        } catch {
            bookMessage = advanceMessage(error)
        }
        changed()
    }

    public func exportDXF() async {
        guard capabilities.canExportDXF else { return }
        _ = await drawings.exportDXF(siteLabel: (try? commander.requireSite()) ?? "site")
        changed()
    }

    private func applyBook(_ snap: BookSnapshot) {
        var plan = points.plan
        var changedPlan = false
        for point in snap.points where !point.tombstoned {
            let key = PointName.key(point.pointID)
            if let index = plan.firstIndex(where: { PointName.key($0.pid) == key || PointName.key($0.name) == PointName.key(point.name) }) {
                if let n = point.northing { plan[index].northing = n }
                if let e = point.easting { plan[index].easting = e }
                if let h = point.height { plan[index].height = h }
                if point.workClass == NewPointObservation.workClass || plan[index].isNewPoint {
                    if point.positionSource == "adopted" || point.positionSource == "measured" {
                        plan[index].newPointPhase = point.positionSource == "adopted" ? "measured" : (plan[index].newPointPhase ?? "measured")
                    }
                    if let pn = point.provisionalNorthing { plan[index].provisionalNorthing = pn }
                    if let pe = point.provisionalEasting { plan[index].provisionalEasting = pe }
                }
                changedPlan = true
            } else {
                plan.append(PlannedPoint(
                    name: point.name, northing: point.northing, easting: point.easting,
                    pid: point.pointID, bookUUID: point.legacyShortID ? nil : point.pointID,
                    height: point.height, workClass: point.workClass,
                    newPointPhase: point.workClass == NewPointObservation.workClass ? (point.positionSource == "design" ? "provisional" : "measured") : nil))
                changedPlan = true
            }
        }
        if changedPlan { applyPlan(plan) }
    }

    /// 選んでいる点が座標簿で取り消されているか。戻す操作はこれがあるときだけ出す。
    public var selectedPointTombstoned: Bool {
        guard let row = points.selectedRow else { return false }
        let pid = PointName.key(row.point.pid.isEmpty ? row.point.name : row.point.pid)
        let name = PointName.key(row.point.name)
        return book.points.contains { point in
            point.tombstoned && (PointName.key(point.pointID) == pid || PointName.key(point.name) == name)
        }
    }

    public func conflictDeviceName(_ raw: String) -> String {
        let rovers = (board?.rovers ?? []).map { (roverNo: $0.roverNo, deviceID: $0.deviceID) }
        return ConflictCopy.deviceLabel(raw, rovers: rovers)
    }

    private func pidForSketch(_ raw: String) -> String {
        let key = PointName.key(raw)
        if let point = points.plan.first(where: { PointName.key($0.pid) == key || PointName.key($0.name) == key }) {
            return point.pid.isEmpty ? point.name : point.pid
        }
        return raw
    }

    private func apply(_ b: BoardState) {
        board = b
        requests.update(board: b)
        assignment.update(board: b)
        if let s = selectedRover, !b.rovers.contains(where: { $0.roverNo == s }) {
            selectedRover = nil
            if case .rover = detail { detail = .reviewQueue }
        }
    }
    private func changed() { onChange?() }
}

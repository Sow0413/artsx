import Foundation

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

    public private(set) var board: BoardState?
    public private(set) var boardError: String?
    public private(set) var lastBoardOK: Date?
    /// ボードを取りに行った回数（試験・画面の点検用）。
    public private(set) var boardFetches = 0
    public private(set) var detail: DetailTarget = .reviewQueue
    public private(set) var selectedRover: String?
    /// 接続状況一覧の絞り込み。
    public var deviceOverviewFilter: DeviceOverviewFilter = .all { didSet { changed() } }
    private var tracker = BoardTracker()
    public private(set) var schedule = PollSchedule()

    public init(commander: Commander, surveyor: String, clock: AdvanceClock = SystemClock(),
                plan: [PlannedPoint] = [], observations: [ObservedMark] = [], ledgerFile: URL? = nil) {
        self.commander = commander; self.clock = clock
        requests = RequestsStore(commander: commander)
        points = PointListStore(plan: plan, observations: observations)
        assignment = AssignmentStore(commander: commander)
        review = ReviewQueueStore(commander: commander, surveyor: surveyor, ledgerFile: ledgerFile)
        joinQR = JoinQRStore(commander: commander, clock: clock)
        login = SurveyorLoginStore(commander: commander, clock: clock)
        site = SiteLifecycleStore(commander: commander)
        assignment.setPlan(plan)
        let f: () -> Void = { [weak self] in self?.onChange?() }
        requests.onChange = f; points.onChange = f; assignment.onChange = f; review.onChange = f
        joinQR.onChange = f; login.onChange = f; site.onChange = f
    }

    // MARK: 左・中の見え方（ボードから作るだけ）
    public var header: SiteHeaderModel {
        SiteHeaderModel.make(board: board, progress: points.plan.isEmpty ? nil : points.progress, boardError: boardError, lastOK: lastBoardOK, now: clock.now())
    }
    public var roverRows: [RoverRowModel] { board.map { RoverRowModel.rows($0, selected: selectedRover) } ?? [] }
    public var roverMarks: [RoverMark] { MapMarks.rovers(board) }
    public var planMarks: [PlanMark] { MapMarks.plan(points.progress, assignment: assignment.draft) }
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
        do { try await commander.adoptSite(siteID); site.adopted(siteID); boardError = nil; await assignment.load()
            _ = try? await commander.loadPack() }   // 版がまだ無い現場もある（無ければ版は見ない）
        catch { boardError = advanceMessage(error) }
        schedule.fetchSoon(); await tick()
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
                apply(b); boardError = nil; lastBoardOK = clock.now()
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
        let done = Set(points.progress.rows.filter(\.isDone).map(\.point.name))
        do { let n = try assignment.splitEvenly(excluding: done); changed(); return n }
        catch { assignment.report(error); changed(); return 0 }
    }
    /// 閉じる前の文（未決の数）。
    public var closeWarning: String? { site.closeWarning(unreviewed: review.pendingCount) }
    public func closeSite(confirmed: Bool) async -> Bool {
        let ok = await site.close(unreviewed: review.pendingCount, confirmed: confirmed)
        if ok { joinQR.reset(); detail = .reviewQueue; selectedRover = nil }
        changed(); return ok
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

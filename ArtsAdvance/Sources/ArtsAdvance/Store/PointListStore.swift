import Foundation

/// 左「点の列＋検索」。計画点と観測から PointProgress を作り、検索欄・［全部／残り／済み］で絞る。
@MainActor
public final class PointListStore {
    public var onChange: (() -> Void)?
    public private(set) var progress: PointProgress
    public private(set) var plan: [PlannedPoint]
    public private(set) var observations: [ObservedMark]
    public let rule: DoneRule
    public let workID: String?
    public var query = "" { didSet { changed() } }
    public var filter: PointFilter = .all { didSet { changed() } }
    public private(set) var selected: String?

    public init(plan: [PlannedPoint] = [], observations: [ObservedMark] = [], rule: DoneRule = .anyObservation, workID: String? = nil) {
        self.plan = plan; self.observations = observations; self.rule = rule; self.workID = workID
        progress = PointProgress(plan: plan, observations: observations, rule: rule, workID: workID)
    }

    /// 画面の行（検索と絞り込みの後）。
    public var rows: [PointRow] { progress.search(query, filter: filter) }
    public var summaryText: String { progress.summaryText }
    /// 例「12 件」。
    public var countText: String { "\(rows.count) 件" }

    public func setPlan(_ p: [PlannedPoint]) { plan = p; rebuild() }
    public func setObservations(_ o: [ObservedMark]) { observations = o; rebuild() }
    /// 観測を1件足す（同じ id は置き換えない＝足さない）。
    public func add(_ o: ObservedMark) { guard !observations.contains(where: { $0.id == o.id }) else { return }; observations.append(o); rebuild() }

    /// 点を選ぶ（右に点の詳しい所）。計画に無い名前は選べない。
    @discardableResult
    public func select(_ name: String?) -> PointRow? {
        guard let name else { selected = nil; changed(); return nil }
        guard let r = progress.row(named: name) else { return nil }
        selected = r.id; changed(); return r
    }
    public var selectedRow: PointRow? { selected.flatMap { progress.row(named: $0) } }
    /// 選んだ点の一番新しい観測の開始・終了・秒（右の点の詳しい所）。
    public var selectedTiming: PointTiming? { selectedRow.flatMap { PointTiming.latest(named: $0.point.name, in: observations) } }

    private func rebuild() {
        progress = PointProgress(plan: plan, observations: observations, rule: rule, workID: workID)
        if let s = selected, progress.row(named: s) == nil { selected = nil }
        changed()
    }
    private func changed() { onChange?() }
}

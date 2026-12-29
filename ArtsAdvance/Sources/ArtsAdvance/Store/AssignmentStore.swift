import Foundation

/// 中「割り振り」：点を子機（R番号）へ。1つの点は1台だけ（二重割り当ての禁止）。
/// 別の子機に付いている点を付けようとしたら断る。移す時は move で明示する。
/// 保存は版つき（Commander.assign）。基準の版は「今の割り振りの読み込み（load）」と保存の成功でだけ変わる（3秒ごとのボードでは変えない）。
/// 409 なら下書きを残したまま「他で直された」を出す（自動で取り直して送り直さない＝他の人の割り振りを消さない。箱166-1）。
/// 割り振りは目録の pid で送り、画面には名前を出す。pid と名前が違っても、どちらでも点を指せる。
@MainActor
public final class AssignmentStore {
    public let commander: Commander
    public var onChange: (() -> Void)?

    /// 点のキー → 画面の点名。
    public private(set) var pointNames: [String: String] = [:]
    /// 点のキー → 計画の点（座標で均等割りに使う）。
    public private(set) var planPoints: [String: PlannedPoint] = [:]
    /// 参加中の R番号（ボードから）。
    public private(set) var rovers: Set<String> = []
    /// 下書き（点のキー → R番号）。
    public private(set) var draft: [String: String] = [:]
    /// 最後に保存できた中身。
    public private(set) var saved: [String: String] = [:]
    public private(set) var message: String?
    /// 保存が 409 で止まった（取り直しを促す）。
    public private(set) var needsReload = false
    public private(set) var saving = false

    public init(commander: Commander) { self.commander = commander }

    public var isDirty: Bool { draft != saved }
    /// pid でも名前でも、計画の照合キーを返す。
    public func planKey(for point: String) -> String? {
        let k = PointName.key(point)
        if pointNames[k] != nil { return k }
        return planPoints.first { PointName.key($0.value.name) == k }?.key
    }
    public func rover(of point: String) -> String? { planKey(for: point).flatMap { draft[$0] } }
    public func points(of rover: String) -> [String] {
        let r = PointName.key(rover)
        return draft.filter { $0.value == r }.map { pointNames[$0.key] ?? $0.key }.sorted { PointName.areInIncreasingOrder($0, $1) }
    }
    /// 外された子機に付いたままの点（保存の前に付け直す）。
    public var orphaned: [String: String] { draft.filter { !rovers.contains($0.value) } }

    public func setPlan(_ plan: [PlannedPoint]) {
        pointNames = Dictionary(plan.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        planPoints = Dictionary(plan.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        draft = draft.filter { pointNames[$0.key] != nil }; changed()
    }
    public func update(board: BoardState) { rovers = Set(board.rovers.map(\.roverNo)); boardVersion = board.assignVersion; changed() }
    /// ボードに見えている版（表示用）。
    public private(set) var boardVersion: Int?
    /// 下書きの基準の版（nil＝まだ読み込んでいない）。
    public var baseVersion: Int? { commander.assignBaseVersion }
    /// 他で直されている（ボードの版が基準より新しい）。保存の前に取り直しを促す。
    public var isBehindServer: Bool { guard let b = boardVersion else { return false }; return b > (baseVersion ?? -1) }

    /// 今の割り振りを読み込む（開いた時・人が「取り直す」を押した時）。下書きは読み込んだ中身で置き換える。
    /// `keepDraft` が真で、未保存の下書きがあるときは、保存済みだけ更新して下書きは残す。
    @discardableResult
    public func load(keepDraft: Bool = false) async -> Bool {
        guard !saving else { return false }
        do {
            let r = try await commander.loadAssignments()
            var m: [String: String] = [:], unknown: [String] = []
            for p in r.points {
                let k = planKey(for: p.pid) ?? p.name.flatMap { planKey(for: $0) }
                if let k { m[k] = PointName.key(p.rover) } else { unknown.append(p.name ?? p.pid) }
            }
            saved = m
            if !(keepDraft && isDirty) { draft = m }
            needsReload = false
            message = unknown.isEmpty ? nil : "計画に無い点の割り振りがあります: " + unknown.joined(separator: "、")
            changed(); return true
        } catch { message = advanceMessage(error); changed(); return false }
    }

    /// 点を子機に付ける。1つでも別の子機に付いていれば、どれも付けずに断る。
    public func assign(_ points: [String], to rover: String) throws {
        let r = try checkRover(rover)
        let keys = try checkPoints(points)
        for k in keys { if let cur = draft[k], cur != r { throw AdvanceStoreError.alreadyAssigned(point: pointNames[k] ?? k, rover: cur) } }
        for k in keys { draft[k] = r }
        message = nil; changed()
    }
    /// 別の子機に付いていても移す（人が「移す」と選んだ時だけ）。
    public func move(_ points: [String], to rover: String) throws {
        let r = try checkRover(rover)
        for k in try checkPoints(points) { draft[k] = r }
        message = nil; changed()
    }
    /// 参加中の R番号（R01, R02 … の順）。画面の選択肢に使う。
    public var roverList: [String] { rovers.sorted { PointName.areInIncreasingOrder($0, $1) } }

    /// まだ誰にも付いていない点（済みの点は除く）を、参加中の子機へ均等に割り振る。
    /// 点は座標の広がりが大きい方の軸で並べ、続いた塊ごとに1台へ渡す（各子機の受け持ちが地図上でまとまる）。
    /// 今の受け持ちが少ない子機ほど多めに渡し、全体の点数がそろうようにする。座標の無い点は最後に回す。
    /// 下書きを変えるだけ。子機へ送るのは「保存」。戻り値は割り振った点の数。
    @discardableResult
    public func splitEvenly(excluding done: Set<String> = []) throws -> Int {
        let roverOrder = roverList
        guard !roverOrder.isEmpty else { throw AdvanceStoreError.noRovers }
        let doneKeys = Set(done.compactMap { planKey(for: $0) ?? (pointNames[PointName.key($0)] != nil ? PointName.key($0) : nil) })
        let free = pointNames.keys.filter { draft[$0] == nil && !doneKeys.contains($0) }
        guard !free.isEmpty else { throw AdvanceStoreError.nothingToSplit }

        let located = free.compactMap { k -> (String, Double, Double)? in
            guard let p = planPoints[k], let n = p.northing, let e = p.easting else { return nil }
            return (k, n, e)
        }
        let unlocated = free.filter { k in !located.contains { $0.0 == k } }
            .sorted { PointName.areInIncreasingOrder(pointNames[$0] ?? $0, pointNames[$1] ?? $1) }
        let ns = located.map(\.1), es = located.map(\.2)
        let spreadN = (ns.max() ?? 0) - (ns.min() ?? 0), spreadE = (es.max() ?? 0) - (es.min() ?? 0)
        let ordered = located.sorted { a, b in
            spreadE >= spreadN ? (a.2, a.1) < (b.2, b.1) : (a.1, a.2) < (b.1, b.2)
        }.map(\.0) + unlocated

        // 受け持ちの目標：(今の受け持ち合計 + 新しい点) を台数で割り、今の分を引いた数を渡す。
        let current = Dictionary(uniqueKeysWithValues: roverOrder.map { r in (r, draft.values.filter { $0 == r }.count) })
        let total = current.values.reduce(0, +) + ordered.count
        var quota: [String: Int] = [:]
        for (i, r) in roverOrder.enumerated() {
            let target = total / roverOrder.count + (i < total % roverOrder.count ? 1 : 0)
            quota[r] = max(0, target - (current[r] ?? 0))
        }
        // 目標の合計が足りない（今の受け持ちが偏っている）時は、少ない子機から順に足す。
        var short = ordered.count - quota.values.reduce(0, +)
        while short > 0 {
            for r in roverOrder.sorted(by: { (current[$0] ?? 0) + (quota[$0] ?? 0) < (current[$1] ?? 0) + (quota[$1] ?? 0) }) where short > 0 {
                quota[r, default: 0] += 1; short -= 1
            }
        }
        var excess = quota.values.reduce(0, +) - ordered.count
        while excess > 0 {
            for r in roverOrder.reversed() where excess > 0 && (quota[r] ?? 0) > 0 { quota[r]! -= 1; excess -= 1 }
        }
        var index = 0
        for r in roverOrder {
            for _ in 0..<(quota[r] ?? 0) where index < ordered.count { draft[ordered[index]] = r; index += 1 }
        }
        message = nil; changed()
        return index
    }

    public func unassign(_ points: [String]) { for p in points { if let k = planKey(for: p) { draft[k] = nil } }; changed() }
    /// 画面の操作で起きた誤りを、割り振りの欄に出す。
    public func report(_ error: Error) { message = advanceMessage(error); changed() }
    public func discardDraft() { draft = saved; message = nil; changed() }

    /// 送る形（R番号 → pid の列）。1つの点が2台に入っていれば投げる（送らない）。
    public func payload() throws -> [String: [String]] {
        var out: [String: [String]] = [:], seen: [String: String] = [:]
        for (k, r) in draft {
            if let other = seen[k], other != r { throw AdvanceStoreError.duplicateInPayload(pointNames[k] ?? k) }
            seen[k] = r
            out[r, default: []].append(planPoints[k]?.pid ?? k)
        }
        return out.mapValues { $0.sorted { PointName.areInIncreasingOrder($0, $1) } }
    }

    @discardableResult
    public func save() async -> Bool {
        guard !saving else { return false }   // 保存中の二度押しは弾く（箱166-3）
        if let (k, r) = orphaned.first { message = "\(pointNames[k] ?? k): " + AdvanceStoreError.unknownRover(r).message; changed(); return false }
        let body: [String: [String]]
        do { body = try payload() } catch { message = advanceMessage(error); changed(); return false }
        saving = true; changed(); defer { saving = false; changed() }
        do {
            _ = try commander.requireSite()
            try await commander.assign(body)
            saved = draft; needsReload = false; message = nil; return true
        } catch GatewayError.conflict("version_mismatch") {
            needsReload = true; message = GatewayError.conflict("version_mismatch").message; return false
        } catch { message = advanceMessage(error); return false }
    }

    private func checkRover(_ rover: String) throws -> String {
        let r = PointName.key(rover)
        guard rovers.contains(r) else { throw AdvanceStoreError.unknownRover(rover) }
        return r
    }
    private func checkPoints(_ points: [String]) throws -> [String] {
        try points.map { p in
            guard let k = planKey(for: p) else { throw AdvanceStoreError.unknownPoint(p) }
            return k
        }
    }
    private func changed() { onChange?() }
}

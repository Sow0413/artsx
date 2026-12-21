import Foundation

/// 中「割り振り」：点を子機（R番号）へ。1つの点は1台だけ（二重割り当ての禁止）。
/// 別の子機に付いている点を付けようとしたら断る。移す時は move で明示する。
/// 保存は版つき（Commander.assign）。基準の版は「今の割り振りの読み込み（load）」と保存の成功でだけ変わる（3秒ごとのボードでは変えない）。
/// 409 なら下書きを残したまま「他で直された」を出す（自動で取り直して送り直さない＝他の人の割り振りを消さない。箱166-1）。
// 判断待ち: 割り振りの点を何で呼ぶか。今は点名（照合キー＝空白を除いて大文字）で送る。業務口の試験では uuid を送っている。
//          読み込み（GET /points）の pid は、計画の点名の照合キーか name で計画に当てる。当たらない点は message に出す。
@MainActor
public final class AssignmentStore {
    public let commander: Commander
    public var onChange: (() -> Void)?

    /// 点のキー → 画面の点名。
    public private(set) var pointNames: [String: String] = [:]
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
    public func rover(of point: String) -> String? { draft[PointName.key(point)] }
    public func points(of rover: String) -> [String] {
        let r = PointName.key(rover)
        return draft.filter { $0.value == r }.map { pointNames[$0.key] ?? $0.key }.sorted { PointName.areInIncreasingOrder($0, $1) }
    }
    /// 外された子機に付いたままの点（保存の前に付け直す）。
    public var orphaned: [String: String] { draft.filter { !rovers.contains($0.value) } }

    public func setPlan(_ plan: [PlannedPoint]) {
        pointNames = Dictionary(plan.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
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
    @discardableResult
    public func load() async -> Bool {
        guard !saving else { return false }
        do {
            let r = try await commander.loadAssignments()
            var m: [String: String] = [:], unknown: [String] = []
            for p in r.points {
                let k = [p.pid, p.name].compactMap { $0 }.map(PointName.key).first { pointNames[$0] != nil }
                if let k { m[k] = PointName.key(p.rover) } else { unknown.append(p.name ?? p.pid) }
            }
            saved = m; draft = m; needsReload = false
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
    public func unassign(_ points: [String]) { for p in points { draft[PointName.key(p)] = nil }; changed() }
    public func discardDraft() { draft = saved; message = nil; changed() }

    /// 送る形（R番号 → 点名の列）。1つの点が2台に入っていれば投げる（送らない）。
    public func payload() throws -> [String: [String]] {
        var out: [String: [String]] = [:], seen: [String: String] = [:]
        for (k, r) in draft {
            if let other = seen[k], other != r { throw AdvanceStoreError.duplicateInPayload(pointNames[k] ?? k) }
            seen[k] = r
            out[r, default: []].append(pointNames[k] ?? k)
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
        try points.map { p in let k = PointName.key(p); guard pointNames[k] != nil else { throw AdvanceStoreError.unknownPoint(p) }; return k }
    }
    private func changed() { onChange?() }
}

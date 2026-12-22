import Foundation

// 機能2：複数端末の接続状況一覧。ボードの札と割り振りの下書きから、端末ごとの担当点を1画面分にまとめる。
// 画面の割り振り操作と合わせるため、担当点は保存前の draft を見せる。

/// 一覧の絞り込み。
public enum DeviceOverviewFilter: String, Equatable, Sendable, CaseIterable {
    case all, problem, remaining
    public var label: String {
        switch self {
        case .all: return "全部"
        case .problem: return "問題のある端末"
        case .remaining: return "残りのある端末"
        }
    }
}

/// 担当の測点1つ。済み●／残り◇（点の列と同じ形）。
public struct DeviceAssignedPoint: Equatable, Sendable, Identifiable {
    public var name: String
    public var isDone: Bool
    public var id: String { PointName.key(name) }
    public var mark: String { isDone ? "●" : "◇" }
    public var label: String { "\(mark) \(name)" }
}

/// 一覧の行の種類。子機のほか、未割当と外れた子機の点を別の行にする。
public enum DeviceAssignmentKind: String, Equatable, Sendable {
    case rover, unassigned, orphaned
}

/// 端末1台（または未割当・外れた点）の行。
public struct DeviceAssignmentRow: Equatable, Sendable, Identifiable {
    public var kind: DeviceAssignmentKind
    public var roverNo: String?
    public var deviceID: String?
    public var tone: BoardTone
    public var solutionText: String
    public var correctionText: String
    /// 灰色の時だけ。例「42秒 受信なし」・まだ一度も来ていなければ「まだ受信なし」。
    public var silentText: String?
    public var batteryText: String?
    public var health: RoverHealth
    /// 例「灰色」「FIX 喪失」「通信断」。問題が無ければ nil。
    public var healthText: String?
    public var points: [DeviceAssignedPoint]
    public var assignedCount: Int
    public var doneCount: Int
    public var remainingCount: Int
    /// 例「3 / 10 点済み（残り 7）」
    public var progressText: String
    /// 担当の点が無い子機。例「担当なし」。
    public var idleText: String?
    /// `/board` の割当・済みと、下書きの担当点が食い違うとき。
    public var mismatchText: String?
    public var isIdle: Bool
    /// 灰色・FIX 喪失・通信断。
    public var isProblem: Bool
    public var hasRemaining: Bool
    public var id: String {
        switch kind {
        case .rover: return roverNo ?? "rover"
        case .unassigned: return "unassigned"
        case .orphaned: return "orphaned"
        }
    }
    public var title: String {
        switch kind {
        case .rover: return roverNo ?? ""
        case .unassigned: return "未割当"
        case .orphaned: return "外れた子機の点"
        }
    }
}

/// 接続状況一覧の見え方。
public struct DeviceOverviewModel: Equatable, Sendable {
    public var filter: DeviceOverviewFilter
    /// 絞り込みの後の子機の行（R番号の数の順）。
    public var deviceRows: [DeviceAssignmentRow]
    public var unassignedRow: DeviceAssignmentRow?
    public var orphanedRow: DeviceAssignmentRow?
    public var isDirty: Bool
    public var isBehindServer: Bool
    public var needsReload: Bool
    /// 下書きが保存済みと違うとき「未保存」。
    public var dirtyText: String?
    /// ボードの割り振りの版が基準より新しいとき。
    public var behindText: String?
    public var summaryText: String
    public var emptyText: String?

    /// 画面に出す行。子機のあと、点がある未割当・外れた子機の点。
    public var visibleRows: [DeviceAssignmentRow] {
        var rows = deviceRows
        if let u = unassignedRow, !u.points.isEmpty { rows.append(u) }
        if let o = orphanedRow, !o.points.isEmpty { rows.append(o) }
        return rows
    }
}

public enum DeviceOverview {
    /// ボード・割り振りの下書き・点の進みから一覧を作る。通信しない。
    public static func make(
        board: BoardState?,
        draft: [String: String],
        pointNames: [String: String],
        plan: [PlannedPoint],
        progress: PointProgress,
        rovers: Set<String>,
        isDirty: Bool,
        isBehindServer: Bool,
        needsReload: Bool,
        filter: DeviceOverviewFilter = .all
    ) -> DeviceOverviewModel {
        let tiles = board?.rovers ?? []
        let known = rovers.isEmpty ? Set(tiles.map(\.roverNo)) : rovers
        let deviceRowsAll = tiles.map { tile in
            roverRow(tile, names: assignedNames(of: tile.roverNo, draft: draft, pointNames: pointNames), progress: progress)
        }
        let deviceRows = deviceRowsAll.filter { row in
            switch filter {
            case .all: return true
            case .problem: return row.isProblem
            case .remaining: return row.hasRemaining
            }
        }
        let unassignedNames = plan.map(\.name).filter { draft[PointName.key($0)] == nil }
            .sorted { PointName.areInIncreasingOrder($0, $1) }
        let orphanedPairs = draft.filter { !known.contains($0.value) }
        let orphanedNames = orphanedPairs.map { pointNames[$0.key] ?? $0.key }
            .sorted { PointName.areInIncreasingOrder($0, $1) }
        let unassignedRow = specialRow(kind: .unassigned, names: unassignedNames, progress: progress, tone: .other)
        let orphanedRow = specialRow(kind: .orphaned, names: orphanedNames, progress: progress, tone: .gray)
        let dirtyText = isDirty ? "未保存" : nil
        let behindText: String? = (isBehindServer || needsReload) ? "サーバーの割り振りが新しい" : nil
        let summary = "子機 \(tiles.count) 台、未割当 \(unassignedNames.count) 点、外れた子機の点 \(orphanedNames.count) 点"
        let empty: String?
        if tiles.isEmpty && unassignedNames.isEmpty && orphanedNames.isEmpty {
            empty = "子機も点もありません"
        } else if deviceRows.isEmpty && unassignedNames.isEmpty && orphanedNames.isEmpty {
            empty = "該当する端末がありません"
        } else {
            empty = nil
        }
        return DeviceOverviewModel(
            filter: filter, deviceRows: deviceRows, unassignedRow: unassignedRow, orphanedRow: orphanedRow,
            isDirty: isDirty, isBehindServer: isBehindServer, needsReload: needsReload,
            dirtyText: dirtyText, behindText: behindText, summaryText: summary, emptyText: empty)
    }

    /// `AssignmentStore.points(of:)` と同じ担当点。
    public static func assignedNames(of rover: String, draft: [String: String], pointNames: [String: String]) -> [String] {
        let r = PointName.key(rover)
        return draft.filter { $0.value == r }.map { pointNames[$0.key] ?? $0.key }
            .sorted { PointName.areInIncreasingOrder($0, $1) }
    }

    static func roverRow(_ t: RoverTile, names: [String], progress: PointProgress) -> DeviceAssignmentRow {
        let points = names.map { assignedPoint($0, progress: progress) }
        let done = points.filter(\.isDone).count
        let assigned = points.count
        let remaining = max(0, assigned - done)
        let silent: String? = t.isGray ? (t.lastReceivedAt == nil ? "まだ受信なし" : "\(Int(t.silentSeconds))秒 受信なし") : nil
        let healthText = healthLabel(health: t.health, isGray: t.isGray)
        let mismatch: String? = (t.assigned != assigned || t.done != done)
            ? "ボード \(t.done) / \(t.assigned) 点、下書き \(done) / \(assigned) 点" : nil
        return DeviceAssignmentRow(
            kind: .rover, roverNo: t.roverNo, deviceID: t.deviceID, tone: t.tone, solutionText: t.solution.label,
            correctionText: t.correctionLabel, silentText: silent, batteryText: t.battery.map { "電池 \($0)%" },
            health: t.health, healthText: healthText, points: points, assignedCount: assigned, doneCount: done,
            remainingCount: remaining, progressText: "\(done) / \(assigned) 点済み（残り \(remaining)）",
            idleText: assigned == 0 ? "担当なし" : nil, mismatchText: mismatch, isIdle: assigned == 0,
            isProblem: t.isGray || t.health != .ok, hasRemaining: remaining > 0)
    }

    static func specialRow(kind: DeviceAssignmentKind, names: [String], progress: PointProgress, tone: BoardTone) -> DeviceAssignmentRow {
        let points = names.map { assignedPoint($0, progress: progress) }
        let done = points.filter(\.isDone).count
        let assigned = points.count
        let remaining = max(0, assigned - done)
        return DeviceAssignmentRow(
            kind: kind, roverNo: nil, deviceID: nil, tone: tone, solutionText: "", correctionText: "",
            silentText: nil, batteryText: nil, health: .ok, healthText: nil, points: points,
            assignedCount: assigned, doneCount: done, remainingCount: remaining,
            progressText: assigned == 0 ? "0 点" : "\(done) / \(assigned) 点済み（残り \(remaining)）",
            idleText: nil, mismatchText: nil, isIdle: false, isProblem: kind == .orphaned && assigned > 0,
            hasRemaining: remaining > 0)
    }

    static func assignedPoint(_ name: String, progress: PointProgress) -> DeviceAssignedPoint {
        DeviceAssignedPoint(name: name, isDone: progress.row(named: name)?.isDone ?? false)
    }

    static func healthLabel(health: RoverHealth, isGray: Bool) -> String? {
        switch health {
        case .commLost: return "通信断"
        case .fixLost: return "FIX 喪失"
        case .ok: return isGray ? "灰色" : nil
        }
    }
}

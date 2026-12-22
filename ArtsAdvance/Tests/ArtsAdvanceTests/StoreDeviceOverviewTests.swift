import XCTest
import Foundation
@testable import ArtsAdvance

/// 機能2：複数端末の接続状況一覧。担当点・未割当・外れた点・灰色／切断を一覧の型で確かめる。
@MainActor
final class StoreDeviceOverviewTests: XCTestCase {
    final class Field: @unchecked Sendable {
        let lock = NSLock()
        var rovers: [[String: Any]] = [Synth.rover("R01", assigned: 2, done: 1), Synth.rover("R02", fix: "FLOAT", assigned: 1, done: 0)]
        var assigned: [String: String] = ["P1": "R01", "P2": "R01", "P3": "R02"]
        var version = 1
        func setRovers(_ r: [[String: Any]]) { lock.lock(); rovers = r; lock.unlock() }
        func setVersion(_ v: Int) { lock.lock(); version = v; lock.unlock() }
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"):
                return (200, Synth.board(rovers, version: version))
            case ("GET", "/v1/sites/S-1/points"):
                return (200, ["assign_version": version,
                              "points": assigned.sorted { $0.key < $1.key }.map { ["pid": $0.key, "name": $0.key, "rover_no": $0.value] }])
            case ("PUT", "/v1/sites/S-1/assignments"):
                let body = b?["assign"] as? [String: [String]] ?? [:]
                assigned = [:]; for (r, ps) in body { for pt in ps { assigned[pt] = r } }
                version += 1
                return (200, ["version": version])
            default: return (404, ["error": "no_route"])
            }
        }
    }

    func make(_ field: Field, plan: Int = 6, observations: [ObservedMark] = [Synth.obs("P1")]) async -> AdvanceStore {
        StubServer.set(field.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(),
                             plan: Synth.plan(plan), observations: observations)
        await s.open(siteID: "S-1")
        return s
    }

    func testAssignedPointsMatchStoreAndDoneMarks() async throws {
        let s = await make(Field())
        let overview = s.deviceOverview
        XCTAssertEqual(overview.deviceRows.map(\.roverNo), ["R01", "R02"])
        XCTAssertEqual(overview.deviceRows[0].points.map(\.name), s.assignment.points(of: "R01"))
        XCTAssertEqual(overview.deviceRows[1].points.map(\.name), s.assignment.points(of: "R02"))
        XCTAssertEqual(overview.deviceRows[0].points.map(\.name), ["P1", "P2"])
        XCTAssertEqual(overview.deviceRows[0].points.map(\.isDone), [true, false], "済み●／残り◇")
        XCTAssertEqual(overview.deviceRows[0].progressText, "1 / 2 点済み（残り 1）")
        XCTAssertEqual(overview.deviceRows[0].deviceID, "dev-R01")
        XCTAssertEqual(overview.deviceRows[0].solutionText, "FIX")
        XCTAssertEqual(overview.deviceRows[0].correctionText, "NTRIP 1.2秒")
        XCTAssertEqual(overview.deviceRows[0].batteryText, "電池 77%")
        XCTAssertEqual(overview.unassignedRow?.points.map(\.name), ["P4", "P5", "P6"])
        XCTAssertNil(overview.dirtyText)
        XCTAssertEqual(overview.summaryText, "子機 2 台、未割当 3 点、外れた子機の点 0 点")
    }

    func testMultipleDevicesStayInRoverNumberOrder() async throws {
        let field = Field()
        field.rovers = [Synth.rover("R10"), Synth.rover("R02"), Synth.rover("R01")]
        field.assigned = ["P1": "R10", "P2": "R02", "P10": "R01"]
        let s = await make(field, plan: 10)
        XCTAssertEqual(s.deviceOverview.deviceRows.map(\.roverNo), ["R01", "R02", "R10"], "R番号の数の順")
        XCTAssertEqual(s.deviceOverview.deviceRows[0].points.map(\.name), ["P10"])
        XCTAssertEqual(s.deviceOverview.deviceRows[2].points.map(\.name), ["P1"])
        XCTAssertEqual(DeviceOverview.assignedNames(of: "r02", draft: s.assignment.draft, pointNames: s.assignment.pointNames),
                       s.assignment.points(of: "R02"))
    }

    func testIdleDeviceAndUnassignedPoints() async throws {
        let field = Field()
        field.rovers = [Synth.rover("R01"), Synth.rover("R02")]
        field.assigned = ["P1": "R01"]
        let s = await make(field)
        let rows = s.deviceOverview.deviceRows
        XCTAssertEqual(rows[0].points.map(\.name), ["P1"])
        XCTAssertFalse(rows[0].isIdle)
        XCTAssertTrue(rows[1].isIdle, "担当の無い子機")
        XCTAssertEqual(rows[1].idleText, "担当なし")
        XCTAssertEqual(rows[1].progressText, "0 / 0 点済み（残り 0）")
        XCTAssertEqual(s.deviceOverview.unassignedRow?.points.map(\.name), ["P2", "P3", "P4", "P5", "P6"])
        XCTAssertTrue(s.deviceOverview.visibleRows.contains { $0.kind == .unassigned })
    }

    func testOrphanedPointsAppearOnTheirOwnRow() async throws {
        let field = Field()
        let s = await make(field)
        try s.assignment.assign(["P4"], to: "R02")
        field.setRovers([Synth.rover("R01", assigned: 2, done: 1)])
        (s.clock as! ManualClock).advance(3); await s.tick()
        XCTAssertEqual(s.assignment.orphaned, ["P3": "R02", "P4": "R02"])
        let overview = s.deviceOverview
        XCTAssertEqual(overview.deviceRows.map(\.roverNo), ["R01"])
        XCTAssertEqual(overview.orphanedRow?.points.map(\.name), ["P3", "P4"])
        XCTAssertEqual(overview.orphanedRow?.title, "外れた子機の点")
        XCTAssertTrue(overview.visibleRows.contains { $0.id == "orphaned" })
        XCTAssertFalse(overview.unassignedRow?.points.map(\.name).contains("P3") ?? true, "外れた点は未割当に混ぜない")
        XCTAssertEqual(overview.summaryText, "子機 1 台、未割当 2 点、外れた子機の点 2 点")
    }

    func testDraftChangeShowsImmediatelyAndSaveClearsDirty() async throws {
        let field = Field()
        let s = await make(field)
        XCTAssertNil(s.deviceOverview.dirtyText)
        try s.assignment.assign(["P4"], to: "R01")
        XCTAssertEqual(s.deviceOverview.dirtyText, "未保存")
        XCTAssertEqual(s.deviceOverview.deviceRows[0].points.map(\.name), ["P1", "P2", "P4"], "保存前の下書きを見せる")
        XCTAssertEqual(s.assignment.points(of: "R01"), ["P1", "P2", "P4"])
        await s.saveAssignment()
        XCTAssertNil(s.deviceOverview.dirtyText)
        XCTAssertEqual(s.deviceOverview.deviceRows[0].points.map(\.name), ["P1", "P2", "P4"])
        XCTAssertFalse(s.assignment.isDirty)
    }

    func testSplitAndUnassignRefreshOverview() async throws {
        let field = Field()
        field.assigned = [:]
        let s = await make(field, observations: [])
        XCTAssertTrue(s.deviceOverview.deviceRows.allSatisfy(\.isIdle))
        XCTAssertEqual(s.splitRemaining(), 6)
        XCTAssertEqual(s.deviceOverview.deviceRows[0].points.map(\.name), s.assignment.points(of: "R01"))
        XCTAssertEqual(s.deviceOverview.deviceRows[1].points.map(\.name), s.assignment.points(of: "R02"))
        XCTAssertTrue(s.deviceOverview.unassignedRow?.points.isEmpty ?? false)
        s.assignment.unassign(["P1"])
        XCTAssertNil(s.assignment.rover(of: "P1"))
        XCTAssertTrue(s.deviceOverview.unassignedRow?.points.map(\.name).contains("P1") ?? false)
        XCTAssertFalse(s.deviceOverview.deviceRows[0].points.map(\.name).contains("P1"))
    }

    func testStaleAndNeverReceivedRovers() async throws {
        let field = Field()
        field.rovers = [Synth.rover("R01"), Synth.rover("R03", fix: nil)]
        field.assigned = ["P1": "R01"]
        let s = await make(field)
        XCTAssertEqual(s.deviceOverview.deviceRows.map(\.tone), [.fix, .gray])
        XCTAssertEqual(s.deviceOverview.deviceRows[1].silentText, "まだ受信なし")
        XCTAssertEqual(s.deviceOverview.deviceRows[1].healthText, "灰色")
        XCTAssertTrue(s.deviceOverview.deviceRows[1].isProblem)
        XCTAssertNil(s.deviceOverview.deviceRows[1].batteryText, "状態が無い子機は電池を出さない")

        let clock = s.clock as! ManualClock
        for i in 1...30 {
            clock.advance(1)
            field.setRovers([Synth.rover("R01", at: "t\(i)"), Synth.rover("R03", fix: nil)])
            await s.tick()
        }
        XCTAssertEqual(s.deviceOverview.deviceRows[0].tone, .fix)
        // R03 は最初から状態なし。R01 は新しい時刻で届いている。
        XCTAssertEqual(s.deviceOverview.deviceRows[1].tone, .gray)

        field.setRovers([Synth.rover("R01", stale: true), Synth.rover("R02", fix: "FLOAT")])
        clock.advance(3); await s.tick()
        let stale = s.deviceOverview.deviceRows.first { $0.roverNo == "R01" }
        XCTAssertEqual(stale?.tone, .gray, "サーバの stale は灰色")
        XCTAssertEqual(stale?.healthText, "灰色")
        XCTAssertNotNil(stale?.silentText)
        XCTAssertEqual(stale?.batteryText, "電池 77%")
    }

    func testFixLostAndCommLostFilters() async throws {
        let field = Field()
        field.rovers = [Synth.rover("R01", assigned: 2, done: 0), Synth.rover("R02", assigned: 1, done: 0)]
        field.assigned = ["P1": "R01", "P2": "R01", "P3": "R02"]
        let s = await make(field, observations: [])
        let clock = s.clock as! ManualClock

        // R01 は FLOAT のまま状態が届き、R02 は FIX のまま届く
        for i in 1...61 {
            clock.advance(1)
            field.setRovers([Synth.rover("R01", fix: "FLOAT", at: "f\(i)", assigned: 2, done: 0),
                             Synth.rover("R02", at: "k\(i)", assigned: 1, done: 0)])
            await s.tick()
        }
        let r01 = s.deviceOverview.deviceRows.first { $0.roverNo == "R01" }
        XCTAssertEqual(r01?.health, .fixLost)
        XCTAssertEqual(r01?.healthText, "FIX 喪失")
        XCTAssertEqual(r01?.tone, .float, "状態は届いているので灰色ではない")
        s.deviceOverviewFilter = .problem
        XCTAssertEqual(s.deviceOverview.deviceRows.map(\.roverNo), ["R01"])
        s.deviceOverviewFilter = .remaining
        XCTAssertEqual(Set(s.deviceOverview.deviceRows.map(\.roverNo)), ["R01", "R02"])

        // 最後に取り込んだ時刻のまま止め、180 秒進めると通信断
        field.setRovers([Synth.rover("R01", fix: "FLOAT", at: "f60", assigned: 2, done: 0),
                         Synth.rover("R02", at: "k60", assigned: 1, done: 0)])
        clock.advance(180)
        await s.tick()
        XCTAssertEqual(s.board?.rovers.map(\.health), [.commLost, .commLost])
        s.deviceOverviewFilter = .problem
        XCTAssertEqual(s.deviceOverview.deviceRows.map(\.healthText), ["通信断", "通信断"])
        XCTAssertEqual(s.deviceOverview.deviceRows.map(\.tone), [.gray, .gray])
        s.deviceOverviewFilter = .all
        XCTAssertEqual(s.deviceOverview.deviceRows.count, 2)
    }

    func testRemainingFilterHidesIdleAndDoneOnly() async throws {
        let field = Field()
        field.rovers = [Synth.rover("R01"), Synth.rover("R02"), Synth.rover("R03")]
        field.assigned = ["P1": "R01", "P2": "R02"]
        let s = await make(field, observations: [Synth.obs("P1")])
        s.deviceOverviewFilter = .remaining
        XCTAssertEqual(s.deviceOverview.deviceRows.map(\.roverNo), ["R02"], "済みだけの R01 と空きの R03 は出さない")
        XCTAssertEqual(s.deviceOverview.emptyText, nil)
        s.deviceOverviewFilter = .problem
        XCTAssertTrue(s.deviceOverview.deviceRows.isEmpty)
        XCTAssertNil(s.deviceOverview.emptyText, "未割当の点が残っていれば一覧は空ではない")
        XCTAssertEqual(s.deviceOverview.unassignedRow?.points.map(\.name), ["P3", "P4", "P5", "P6"])
    }

    func testZeroRoversAndZeroPoints() async throws {
        let field = Field()
        field.rovers = []
        field.assigned = [:]
        StubServer.set(field.handle)
        let empty = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock())
        await empty.open(siteID: "S-1")
        XCTAssertTrue(empty.deviceOverview.deviceRows.isEmpty)
        XCTAssertEqual(empty.deviceOverview.emptyText, "子機も点もありません")
        XCTAssertEqual(empty.deviceOverview.summaryText, "子機 0 台、未割当 0 点、外れた子機の点 0 点")

        field.rovers = []
        field.assigned = [:]
        let pointsOnly = await make(field, plan: 3, observations: [])
        XCTAssertTrue(pointsOnly.deviceOverview.deviceRows.isEmpty)
        XCTAssertEqual(pointsOnly.deviceOverview.unassignedRow?.points.map(\.name), ["P1", "P2", "P3"])
        XCTAssertNil(pointsOnly.deviceOverview.emptyText, "点が残っていれば空ではない")
    }

    func testBoardAndDraftMismatchIsLabeled() async throws {
        let field = Field()
        field.rovers = [Synth.rover("R01", assigned: 5, done: 4)]
        field.assigned = ["P1": "R01"]
        let s = await make(field, observations: [])
        XCTAssertEqual(s.deviceOverview.deviceRows[0].mismatchText, "ボード 4 / 5 点、下書き 0 / 1 点")
    }

    func testBehindServerBanner() async throws {
        let field = Field()
        let s = await make(field)
        XCTAssertNil(s.deviceOverview.behindText)
        field.setVersion(4)
        (s.clock as! ManualClock).advance(3); await s.tick()
        XCTAssertTrue(s.assignment.isBehindServer)
        XCTAssertEqual(s.deviceOverview.behindText, "サーバーの割り振りが新しい")
    }

    func testShowDevicesAndSelectFromOverview() async throws {
        let s = await make(Field())
        s.show(.devices)
        XCTAssertEqual(s.detail, .devices)
        s.selectRover("R02")
        XCTAssertEqual(s.detail, .rover("R02"))
        s.show(.devices)
        s.selectPoint("P4")
        XCTAssertEqual(s.detail, .point("P4"))
        s.show(.devices)
        XCTAssertEqual(s.detail, .devices)
    }

    func testRemovedSelectedRoverKeepsDevicesPane() async throws {
        let field = Field()
        let s = await make(field)
        s.selectRover("R02")
        s.show(.devices)
        field.setRovers([Synth.rover("R01")])
        (s.clock as! ManualClock).advance(3); await s.tick()
        XCTAssertNil(s.selectedRover)
        XCTAssertEqual(s.detail, .devices, "一覧を見ているあいだは採否へ戻さない")
    }
}

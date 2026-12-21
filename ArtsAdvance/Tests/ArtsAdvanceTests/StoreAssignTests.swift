import XCTest
import Foundation
@testable import ArtsAdvance

/// 段4：割り振り。二重割り当ての禁止・版の食い違い（409 で止まり取り直しを促す）。間違えば落ちる。
@MainActor
final class StoreAssignTests: XCTestCase {
    final class Srv: @unchecked Sendable {
        let lock = NSLock()
        var version = 1
        /// 何回 409 を返すか（他の画面で直され続けた）。
        var conflicts = 0
        var saved: [String: [String]] = [:]
        var rovers = ["R01", "R02"]
        /// サーバにある今の割り振り（点名 → R番号）。
        var assigned: [String: String] = [:]
        /// /points の返事に assign_version を載せるか。
        var pointsHaveVersion = false
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"): return (200, Synth.board(rovers.map { Synth.rover($0) }, version: version))
            case ("GET", "/v1/sites/S-1/points"):
                var j: [String: Any] = ["points": assigned.sorted { $0.key < $1.key }.map { ["pid": $0.key, "state": "assigned", "rover_no": $0.value] }, "rovers": []]
                if pointsHaveVersion { j["assign_version"] = version }
                return (200, j)
            case ("PUT", "/v1/sites/S-1/assignments"):
                if conflicts > 0 { conflicts -= 1; version += 1; return (409, ["error": "version_mismatch", "current": version]) }
                guard (b?["base_version"] as? Int) == version else { return (409, ["error": "version_mismatch", "current": version]) }
                saved = b?["assign"] as? [String: [String]] ?? [:]; version += 1
                assigned = [:]; for (r, ps) in saved { for p in ps { assigned[p] = r } }
                return (200, ["version": version])
            default: return (404, ["error": "no_route"])
            }
        }
    }
    func make(_ srv: Srv) async -> AdvanceStore {
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(), plan: Synth.plan(10))
        await s.open(siteID: "S-1")
        return s
    }

    func testNoDoubleAssignment() async throws {
        let s = await make(Srv()); let a = s.assignment
        try a.assign(["P1", "P2", "p3"], to: "R01")
        XCTAssertThrowsError(try a.assign(["P4", "P2"], to: "R02")) { e in
            XCTAssertEqual(e as? AdvanceStoreError, .alreadyAssigned(point: "P2", rover: "R01"))
        }
        XCTAssertNil(a.rover(of: "P4"), "1点でも断ったら、どれも付けない")
        XCTAssertEqual(a.rover(of: "P2"), "R01", "前の割り振りを黙って上書きしない")
        try a.assign(["P2"], to: "R01")                 // 同じ子機へは何も変わらない
        try a.move(["P2"], to: "R02")
        XCTAssertEqual(a.points(of: "R01"), ["P1", "P3"])
        XCTAssertEqual(a.points(of: "R02"), ["P2"])
        let body = try a.payload()
        let all = body.values.flatMap { $0 }
        XCTAssertEqual(all.count, Set(all).count, "1つの点は1台だけ")
        XCTAssertThrowsError(try a.assign(["P5"], to: "R07"), "参加していない子機には付けない")
        XCTAssertThrowsError(try a.assign(["Q1"], to: "R01"), "計画に無い点は付けない")
        XCTAssertEqual(s.planMarks.first { $0.name == "P2" }?.roverNo, "R02")
        XCTAssertEqual(s.planMarks.first { $0.name == "P2" }?.colorIndex, 1)
    }

    func testSaveSendsVersionedPayload() async throws {
        let srv = Srv(); let s = await make(srv); let a = s.assignment
        try a.assign(["P10", "P2"], to: "R01"); try a.assign(["P3"], to: "R02")
        XCTAssertTrue(a.isDirty)
        await s.saveAssignment()
        XCTAssertEqual(srv.saved, ["R01": ["P2", "P10"], "R02": ["P3"]])
        XCTAssertEqual(StubServer.hits.last { $0.method == "PUT" }?.body?["base_version"] as? Int, 1, "ボードの版で送る")
        XCTAssertFalse(a.isDirty); XCTAssertNil(a.message)
    }

    /// 箱166-1：409 では自動で取り直さない。人が読み込み直すと、他で直された中身と版が入る。開いた時も今の割り振りを読み込む。
    func testStaleVersionStopsThenExplicitReload() async throws {
        let srv = Srv(); srv.assigned = ["P5": "R02"]
        let s = await make(srv); let a = s.assignment
        XCTAssertEqual(a.rover(of: "P5"), "R02", "開いた時に今の割り振りを読み込む（開き直して保存しても既存を消さない）")
        XCTAssertFalse(a.isDirty)
        try a.assign(["P1"], to: "R01")
        srv.conflicts = 1                                  // 他の画面で直された
        do { let v = await a.save(); XCTAssertFalse(v, "版が古いままでは保存できない") }
        XCTAssertEqual(StubServer.count("PUT", "/v1/sites/S-1/assignments"), 1, "自動で送り直さない")
        XCTAssertTrue(a.needsReload)
        XCTAssertEqual(a.message, "割り振りが他で直されました。取り直してください")
        XCTAssertEqual(a.rover(of: "P1"), "R01", "下書きは消さない")
        do { let v = await a.load(); XCTAssertTrue(v) }
        XCTAssertFalse(a.needsReload); XCTAssertEqual(a.baseVersion, 2)
        XCTAssertEqual(a.rover(of: "P5"), "R02"); XCTAssertNil(a.rover(of: "P1"), "読み込み直すとサーバの中身になる")
        try a.assign(["P1"], to: "R01")
        do { let v = await a.save(); XCTAssertTrue(v) }
        XCTAssertEqual(srv.saved, ["R01": ["P1"], "R02": ["P5"]], "他で入れた割り振りを消さずに足す")
        XCTAssertEqual(a.baseVersion, 3)
    }

    /// /points に版があればそれを使う。読み込まずに保存はしない。
    func testLoadUsesPointsVersionAndSaveNeedsLoad() async throws {
        let srv = Srv(); srv.version = 7; srv.pointsHaveVersion = true; srv.assigned = ["P2": "R01"]
        StubServer.set(srv.handle)
        let cmd = StubServer.commander()
        try await cmd.adoptSite("S-1")
        do { try await cmd.assign(["R01": ["P1"]]); XCTFail("読み込む前は送らない") } catch { XCTAssertEqual(error as? AdvanceStoreError, .assignmentNotLoaded) }
        XCTAssertEqual(StubServer.count("PUT", "/v1/sites/S-1/assignments"), 0)
        let r = try await cmd.loadAssignments()
        XCTAssertEqual(r.version, 7); XCTAssertEqual(r.points.map(\.pid), ["P2"])
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/board"), 2, "版が /points にあれば後のボードは取らない（開く時の1回＋読み込み前の1回）")
    }

    /// 箱166-1：3秒ごとのボードで割り振りの基準の版が上書きされない。下書きの基準 版3・ボード 版5 → 版3 で送って 409・取り直しを促す（自動で上書きしない）。
    func testBoardPollDoesNotMoveAssignBaseVersion() async throws {
        let srv = Srv(); srv.version = 3
        let s = await make(srv); let a = s.assignment
        try a.assign(["P1"], to: "R01")
        srv.lock.lock(); srv.version = 5; srv.lock.unlock()          // 他の画面で2回直された
        let clock = s.clock as! ManualClock
        for _ in 0..<3 { clock.advance(3); await s.tick() }
        XCTAssertEqual(s.board?.assignVersion, 5, "ボードには新しい版が見える")
        let ok = await a.save()
        XCTAssertFalse(ok, "古い基準のまま保存しない")
        XCTAssertEqual(StubServer.count("PUT", "/v1/sites/S-1/assignments"), 1, "自動で取り直して送り直さない")
        XCTAssertEqual(StubServer.hits.last { $0.method == "PUT" }?.body?["base_version"] as? Int, 3, "下書きの基準の版で送る")
        XCTAssertTrue(a.needsReload)
        XCTAssertEqual(a.rover(of: "P1"), "R01", "下書きは消さない")
    }

    func testRemovedRoverBlocksSave() async throws {
        let srv = Srv(); let s = await make(srv); let a = s.assignment
        try a.assign(["P1"], to: "R02")
        srv.rovers = ["R01"]; (s.clock as! ManualClock).advance(3); await s.tick()
        XCTAssertEqual(a.orphaned, ["P1": "R02"])
        let before = StubServer.count("PUT", "/v1/sites/S-1/assignments")
        do { let v = await a.save(); XCTAssertFalse(v, "外された子機に付いた点があれば送らない") }
        XCTAssertEqual(StubServer.count("PUT", "/v1/sites/S-1/assignments"), before)
        XCTAssertNotNil(a.message)
    }
}

/// まとめ割り：残りの点を参加中の子機へ均等に。地図の上で受け持ちがまとまる。
@MainActor
final class StoreSplitTests: XCTestCase {
    func make(_ srv: StoreAssignTests.Srv) async -> AdvanceStore {
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(), plan: Synth.plan(10))
        await s.open(siteID: "S-1")
        return s
    }

    func testSplitsRemainingEvenlyInContiguousBlocks() async throws {
        let srv = StoreAssignTests.Srv()
        let s = await make(srv); let a = s.assignment
        let n = s.splitRemaining()
        XCTAssertEqual(n, 10)
        XCTAssertEqual(a.points(of: "R01"), ["P1", "P2", "P3", "P4", "P5"], "北の並びで続いた塊を1台へ")
        XCTAssertEqual(a.points(of: "R02"), ["P6", "P7", "P8", "P9", "P10"])
        XCTAssertTrue(a.isDirty, "下書きだけ。送るのは保存")
        XCTAssertEqual(StubServer.count("PUT", "/v1/sites/S-1/assignments"), 0)
    }

    func testKeepsExistingAndBalancesTotals() async throws {
        let srv = StoreAssignTests.Srv(); srv.assigned = ["P1": "R01", "P2": "R01", "P3": "R01", "P4": "R01"]
        let s = await make(srv); let a = s.assignment
        XCTAssertEqual(s.splitRemaining(), 6)
        XCTAssertEqual(a.points(of: "R01").count, 5, "今の受け持ちが多い子機には少なく渡す")
        XCTAssertEqual(a.points(of: "R02").count, 5)
        XCTAssertEqual(a.rover(of: "P1"), "R01", "既にある割り振りは動かさない")
        let all = try a.payload().values.flatMap { $0 }
        XCTAssertEqual(all.count, Set(all).count, "1つの点は1台だけ")
    }

    func testNothingLeftOrNoRovers() async throws {
        let srv = StoreAssignTests.Srv(); srv.rovers = []
        let s = await make(srv)
        XCTAssertEqual(s.splitRemaining(), 0)
        XCTAssertEqual(s.assignment.message, "参加している子機がいません")
        let srv2 = StoreAssignTests.Srv()
        let s2 = await make(srv2)
        XCTAssertEqual(s2.splitRemaining(), 10)
        XCTAssertEqual(s2.splitRemaining(), 0)
        XCTAssertEqual(s2.assignment.message, "割り振っていない残りの点がありません")
    }
}

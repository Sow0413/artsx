import XCTest
import Foundation
@testable import ArtsAdvance

/// 箱166-3：採用の未送信が落ちても残る・帳面を保存できなければ決めない・送信中に決め直させない・二度押しで二重に送らない。間違えば落ちる。
@MainActor
final class StoreRaceTests: XCTestCase {
    final class Srv: @unchecked Sendable {
        let lock = NSLock()
        var down = false
        /// 返事を遅らせる秒（遅い艦）。
        var delay: TimeInterval = 0
        var stored: [String: [String: Any]] = [:]
        var version = 1
        func setDown(_ d: Bool) { lock.lock(); down = d; lock.unlock() }
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); let wait = delay; lock.unlock()
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"): return (200, Synth.board([Synth.rover("R01")], version: version))
            case ("GET", "/v1/sites/S-1/points"): return (200, ["points": [Any](), "rovers": [Any](), "assign_version": version])
            case ("GET", "/v1/sites/S-1/requests"): return (200, ["requests": [["rid": "rq1", "device_id": "dev-a"]], "children": 1, "cap": 10])
            case ("POST", "/v1/sites/S-1/requests/rq1/approve"): return (200, ["rover_no": "R02"])
            case ("PUT", "/v1/sites/S-1/assignments"): version += 1; return (200, ["version": version])
            case ("POST", "/v1/sites/S-1/changesets"):
                if down { return (503, ["error": "upstream"]) }
                let k = b?["idem_key"] as? String ?? ""
                if stored[k] == nil { stored[k] = b }
                return (200, ["ok": true])
            default: return (404, ["error": "no_route"])
            }
        }
    }
    func cand(_ id: String, _ sol: SolutionKind = .fix) -> ReviewCandidate {
        ReviewCandidate(obsID: id, pointUUID: "u-\(id)", pointName: "P\(id)", roverNo: "R01", solution: sol, horizontalAccuracyMeters: 0.02, northing: 1, easting: 2)
    }
    func make(_ srv: Srv, file: URL? = nil) async -> AdvanceStore {
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv-A", clock: ManualClock(), plan: Synth.plan(5), ledgerFile: file)
        await s.open(siteID: "S-1")
        return s
    }
    func tmp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("adv-race-\(UUID().uuidString).json") }
    /// 偽サーバに path が届くまで待つ（送っている最中を作る）。
    func waitHit(_ m: String, _ p: String) async {
        for _ in 0..<200 where StubServer.count(m, p) == 0 { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testUnsentAdoptSurvivesRestart() async {
        let f = tmp(); defer { try? FileManager.default.removeItem(at: f); try? FileManager.default.removeItem(at: ReviewQueueStore.unsentFile(for: f)) }
        let srv = Srv(); let s = await make(srv, file: f)
        s.review.receive(cand("9"))
        srv.setDown(true)
        do { let v = await s.review.decide("9", .adopt); XCTAssertTrue(v) }
        XCTAssertEqual(s.review.unsent, ["9"])
        // アプリを落として開き直す（受け箱は空から）
        srv.setDown(false)
        let again = await make(srv, file: f)
        XCTAssertEqual(again.review.unsent, ["9"], "未送信の採用は開き直しても残る")
        await again.review.retryUnsent()
        XCTAssertTrue(again.review.unsent.isEmpty)
        XCTAssertEqual(Array(srv.stored.keys), ["adopt-9"], "開き直した後に送れる")
        let third = await make(srv, file: f)
        XCTAssertTrue(third.review.unsent.isEmpty, "送れた物は次に開いても未送信に出ない")
    }

    func testLedgerSaveFailureDoesNotDecide() async {
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-dir-\(UUID().uuidString)/ledger.json")
        let srv = Srv(); let s = await make(srv, file: bad); let q = s.review
        q.receive(cand("1"))
        do { let v = await q.decide("1", .adopt); XCTAssertFalse(v, "帳面を保存できなければ決めない") }
        XCTAssertNil(q.ledger.current("1"), "保存できなかった決定を画面の帳面にも入れない")
        XCTAssertEqual(q.rows.map(\.id), ["1"], "列に残る")
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/changesets"), 0, "送らない")
        XCTAssertEqual(q.message, "帳面を保存できません")
    }

    func testCannotRejectWhileAdoptIsSending() async {
        let srv = Srv(); let s = await make(srv); let q = s.review
        q.receive(cand("1"))
        srv.lock.lock(); srv.delay = 0.3; srv.lock.unlock()
        let t = Task { await q.decide("1", .adopt) }
        await waitHit("POST", "/v1/sites/S-1/changesets")
        q.setReason("やはり違う", for: "1")
        do { let v = await q.decide("1", .reject); XCTAssertFalse(v, "採用を送っている間は決め直させない") }
        let adopted = await t.value
        XCTAssertTrue(adopted)
        XCTAssertEqual(q.ledger.current("1")?.decision, .adopt, "帳面は送った決定のまま（サーバと食い違わない）")
        XCTAssertEqual(q.ledger.history("1").count, 1)
        XCTAssertTrue(q.unsent.isEmpty)
    }

    func testDoubleTapApproveSendsOnce() async {
        let srv = Srv(); let s = await make(srv)
        await s.requests.refresh()
        srv.lock.lock(); srv.delay = 0.2; srv.lock.unlock()
        let t = Task { await s.requests.approve("rq1") }
        await waitHit("POST", "/v1/sites/S-1/requests/rq1/approve")
        let second = await s.requests.approve("rq1")
        XCTAssertNil(second, "承認中の二度押しは弾く")
        let first = await t.value
        XCTAssertEqual(first, "R02")
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/requests/rq1/approve"), 1)
    }

    func testDoubleTapSaveAssignmentSendsOnce() async throws {
        let srv = Srv(); let s = await make(srv); let a = s.assignment
        try a.assign(["P1"], to: "R01")
        srv.lock.lock(); srv.delay = 0.2; srv.lock.unlock()
        let t = Task { await a.save() }
        await waitHit("PUT", "/v1/sites/S-1/assignments")
        let second = await a.save()
        XCTAssertFalse(second, "保存中の二度押しは弾く")
        let first = await t.value
        XCTAssertTrue(first)
        XCTAssertEqual(StubServer.count("PUT", "/v1/sites/S-1/assignments"), 1)
        XCTAssertNil(a.message, "二度押しで 409 の知らせを出さない")
    }
}

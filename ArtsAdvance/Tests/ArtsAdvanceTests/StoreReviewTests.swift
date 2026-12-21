import XCTest
import Foundation
@testable import ArtsAdvance

/// 段5 G を画面の中身（ReviewQueueStore）で：FLOAT は理由まで採用を押せない・理由が帳面に残る・再送で二重にならない・送れなくても消えない。
@MainActor
final class StoreReviewTests: XCTestCase {
    final class Srv: @unchecked Sendable {
        let lock = NSLock()
        var down = false
        var stored: [String: [String: Any]] = [:]
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            if p == "/v1/sites/S-1/board" { return (200, Synth.board([Synth.rover("R01")])) }
            if m == "POST", p == "/v1/sites/S-1/changesets" {
                if down { return (503, ["error": "upstream"]) }
                let k = b?["idem_key"] as? String ?? ""
                if stored[k] == nil { stored[k] = b }
                return (200, ["ok": true])
            }
            return (404, ["error": "no_route"])
        }
    }
    func cand(_ id: String, _ sol: SolutionKind, n: Double = 1) -> ReviewCandidate {
        ReviewCandidate(obsID: id, pointUUID: "u-\(id)", pointName: "P\(id)", roverNo: "R01", solution: sol, horizontalAccuracyMeters: 0.02, northing: n, easting: 2)
    }
    func make(_ srv: Srv, file: URL? = nil) async -> AdvanceStore {
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv-A", clock: ManualClock(), ledgerFile: file)
        await s.open(siteID: "S-1")
        return s
    }

    func testFloatNeedsReasonThenAdoptsAndRecords() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("adv-review-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f); try? FileManager.default.removeItem(at: ReviewQueueStore.unsentFile(for: f)) }
        let srv = Srv(); let s = await make(srv, file: f); let q = s.review
        q.receive(cand("1", .float)); q.receive(cand("2", .fix))
        XCTAssertEqual(s.reviewBadge, 2)
        let row = q.rows.first { $0.id == "1" }!
        XCTAssertFalse(row.canAdopt, "FLOAT は理由が無いと採用を押せない")
        XCTAssertEqual(row.adoptHint, "FLOAT の観測は、理由を書かないと採用できません")
        XCTAssertTrue(q.rows.first { $0.id == "2" }!.canAdopt, "FIX は押せる")
        XCTAssertFalse(row.canReject, "却下も理由が要る")
        // 押しても通らない（帳面にも書かない・送らない）
        do { let v = await q.decide("1", .adopt); XCTAssertFalse(v) }
        XCTAssertTrue(q.ledger.records.isEmpty)
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/changesets"), 0)
        q.setReason("   ", for: "1")
        XCTAssertFalse(q.rows.first { $0.id == "1" }!.canAdopt, "空白だけは理由でない")
        q.setReason("樹木下。2回の観測が 1cm で一致", for: "1")
        XCTAssertTrue(q.rows.first { $0.id == "1" }!.canAdopt, "理由を書くと押せる")
        do { let v = await q.decide("1", .adopt); XCTAssertTrue(v) }
        XCTAssertEqual(q.ledger.current("1")?.reason, "樹木下。2回の観測が 1cm で一致")
        XCTAssertEqual(q.ledger.current("1")?.by, "sv-A")
        XCTAssertEqual(ReviewLedger.load(f).current("1")?.reason, "樹木下。2回の観測が 1cm で一致", "帳面のファイルに理由が残る")
        XCTAssertEqual(Array(srv.stored.keys), ["adopt-1"])
        XCTAssertEqual(q.rows.map(\.id), ["2"], "採用した物は列から消える")
        XCTAssertTrue(q.unsent.isEmpty)
        // 開き直しても帳面は残る
        let again = await make(srv, file: f)
        again.review.receive(cand("1", .float))
        XCTAssertEqual(again.review.pendingCount, 0, "決めた観測は開き直しても列に戻らない")
    }

    func testResendDoesNotDuplicateRow() async {
        let s = await make(Srv()); let q = s.review
        XCTAssertEqual(q.receive(cand("1", .fix)), .added)
        XCTAssertEqual(q.receive(cand("1", .fix)), .duplicate)
        XCTAssertEqual(q.rows.count, 1, "同じ観測を2回流しても列は1行")
        XCTAssertEqual(q.receive(cand("1", .fix, n: 5)), .mismatch)
        XCTAssertEqual(q.rows.count, 1)
        XCTAssertEqual(q.mismatched.count, 1, "中身の違う再送は食い違いとして別に出す")
    }

    func testHoldStaysAndRejectNeedsReason() async {
        let s = await make(Srv()); let q = s.review
        q.receive(cand("1", .standalone))
        do { let v = await q.decide("1", .hold); XCTAssertTrue(v, "保留は理由なしで押せる") }
        XCTAssertEqual(q.rows.map(\.id), ["1"], "保留は列に残る")
        XCTAssertEqual(q.rows.first?.current, .hold)
        do { let v = await q.decide("1", .reject); XCTAssertFalse(v) }
        q.setReason("R02 と 8cm 違う", for: "1")
        do { let v = await q.decide("1", .reject); XCTAssertTrue(v) }
        XCTAssertEqual(q.ledger.history("1").map(\.decision), [.hold, .reject])
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/changesets"), 0, "却下・保留は送らない")
    }

    func testUnsentAdoptIsKeptAndResentOnce() async {
        let srv = Srv(); let s = await make(srv); let q = s.review
        q.receive(cand("9", .fix))
        srv.down = true
        do { let v = await q.decide("9", .adopt); XCTAssertTrue(v, "帳面には書ける") }
        XCTAssertEqual(q.unsent, ["9"], "送れなかった採用は未送信に残る（消えない）")
        XCTAssertNotNil(q.message)
        srv.down = false
        await q.retryUnsent(); await q.retryUnsent()
        XCTAssertTrue(q.unsent.isEmpty)
        XCTAssertEqual(srv.stored.count, 1, "送り直しても1件")
        XCTAssertEqual(StubServer.hits.filter { $0.path.hasSuffix("/changesets") }.compactMap { $0.body?["idem_key"] as? String }, ["adopt-9", "adopt-9"])
    }

    func testNoSurveyorCannotDecide() async {
        let s = await make(Srv()); let q = s.review
        q.surveyor = ""
        q.receive(cand("1", .fix))
        do { let v = await q.decide("1", .adopt); XCTAssertFalse(v) }
        XCTAssertEqual(q.message, "測量士のログインが要ります")
    }
}

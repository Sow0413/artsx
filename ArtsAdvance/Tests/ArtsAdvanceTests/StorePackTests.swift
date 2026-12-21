import XCTest
import Foundation
@testable import ArtsAdvance

/// 箱166-4：パックの版番号と全体ハッシュを司令塔が覚え、観測と採用に付ける。版の違う観測は受け箱で食い違いにし、採用させない。
@MainActor
final class StorePackTests: XCTestCase {
    final class Srv: @unchecked Sendable {
        let lock = NSLock()
        var packVersion = 2
        var stored: [String: [String: Any]] = [:]
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"): return (200, Synth.board([Synth.rover("R01")]))
            case ("GET", "/v1/sites/S-1/points"): return (200, ["points": [Any](), "rovers": [Any](), "assign_version": 1])
            case ("POST", "/v1/sites/S-1/manifest"):
                guard (b?["base_version"] as? Int) == packVersion else { return (409, ["error": "version_mismatch"]) }
                packVersion += 1
                return (200, ["version": packVersion, "manifest_sha256": String(repeating: packVersion == 3 ? "a" : "b", count: 64)])
            case ("POST", "/v1/sites/S-1/changesets"):
                let k = b?["idem_key"] as? String ?? ""
                if stored[k] == nil { stored[k] = b }
                return (200, ["ok": true])
            default: return (404, ["error": "no_route"])
            }
        }
    }
    static let shaA = String(repeating: "a", count: 64), shaB = String(repeating: "b", count: 64)
    func cand(_ id: String, pv: Int?, sha: String?) -> ReviewCandidate {
        ReviewCandidate(obsID: id, pointUUID: "u-\(id)", pointName: "P\(id)", roverNo: "R01", solution: .fix, horizontalAccuracyMeters: 0.01,
                        northing: 1, easting: 2, packVersion: pv, packSHA256: sha)
    }

    func testInboxSeparatesOtherPackVersions() {
        var box = ObservationInbox()
        let cur = PackRef(version: 3, sha256: Self.shaA)
        XCTAssertEqual(box.receive(cand("1", pv: 3, sha: Self.shaA), pack: cur), .added)
        XCTAssertEqual(box.receive(cand("2", pv: 2, sha: Self.shaB), pack: cur), .packMismatch, "版番号の違う観測")
        XCTAssertEqual(box.receive(cand("3", pv: 3, sha: Self.shaB), pack: cur), .packMismatch, "版番号が同じでも全体ハッシュが違えば食い違い")
        XCTAssertEqual(box.receive(cand("4", pv: nil, sha: nil), pack: cur), .packMismatch, "版の無い観測は今の版と確かめられない")
        XCTAssertEqual(box.pending(ReviewLedger()).map(\.obsID), ["1"], "採否の列には今の版の物だけ")
        XCTAssertEqual(box.packMismatched.map(\.obsID), ["2", "3", "4"], "食い違いは消さずに別に残す（人が見る）")
        XCTAssertEqual(box.receive(cand("2", pv: 2, sha: Self.shaB), pack: cur), .packMismatch)
        XCTAssertEqual(box.packMismatched.count, 3, "同じ物は重ねない")
    }

    func testAdoptCarriesPackAndRefusesAfterNewVersion() async throws {
        let srv = Srv(); StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv-A", clock: ManualClock())
        await s.open(siteID: "S-1")
        _ = try await s.commander.publishManifest(baseVersion: 2, points: [])
        XCTAssertEqual(s.commander.pack, PackRef(version: 3, sha256: Self.shaA), "出した版を覚える")
        let q = s.review
        XCTAssertEqual(q.receive(cand("1", pv: 3, sha: Self.shaA)), .added)
        XCTAssertEqual(q.receive(cand("2", pv: 3, sha: Self.shaA)), .added)
        XCTAssertEqual(q.receive(cand("9", pv: 1, sha: Self.shaB)), .packMismatch)
        XCTAssertEqual(q.rows.map(\.id), ["1", "2"])
        do { let v = await q.decide("1", .adopt); XCTAssertTrue(v) }
        let body = srv.stored["adopt-1"]
        XCTAssertEqual(body?["pack_version"] as? Int, 3, "採用に版番号を付ける")
        XCTAssertEqual(body?["pack_sha256"] as? String, Self.shaA, "採用に全体ハッシュを付ける")
        // 新しい版が出た後は、前の版で測った観測を採用させない
        _ = try await s.commander.publishManifest(baseVersion: 3, points: [])
        do { let v = await q.decide("2", .adopt); XCTAssertFalse(v, "版が違えば採用しない") }
        XCTAssertNil(q.ledger.current("2"), "帳面にも書かない")
        XCTAssertNil(srv.stored["adopt-2"], "送らない")
        XCTAssertEqual(q.message, AdvanceStoreError.packMismatch("P2").message)
        // 送る口でも断る（画面を通らない呼び出し）
        var l = ReviewLedger(); try l.decide(cand("2", pv: 3, sha: Self.shaA), .adopt, reason: nil, by: "sv-A")
        do { _ = try await s.commander.adoptReviewed(cand("2", pv: 3, sha: Self.shaA), ledger: l, baseVersion: 0); XCTFail() }
        catch { XCTAssertEqual(error as? AdvanceStoreError, .packMismatch("P2")) }
    }
}

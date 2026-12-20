import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

/// 段5 G：採否の目安・理由の記録・再送で二重にならない。間違えば落ちる。
final class ReviewTests: XCTestCase {
    func cand(_ id: String = "obs-1", _ sol: SolutionKind = .fix, n: Double = 1.0) -> ReviewCandidate {
        ReviewCandidate(obsID: id, pointUUID: "u-\(id)", pointName: "P1", roverNo: "R01", solution: sol, horizontalAccuracyMeters: 0.01, northing: n, easting: 2.0)
    }

    func testGate() {
        XCTAssertEqual(ReviewPolicy.gate(cand("a", .fix), decision: .adopt, reason: nil), .ok)
        for s in [SolutionKind.float, .standalone, .other] {
            if case .needsReason = ReviewPolicy.gate(cand("a", s), decision: .adopt, reason: nil) {} else { XCTFail("\(s) は理由なしで採用できない") }
            if case .needsReason = ReviewPolicy.gate(cand("a", s), decision: .adopt, reason: "  \n") {} else { XCTFail("\(s) 空白だけの理由は理由でない") }
            XCTAssertEqual(ReviewPolicy.gate(cand("a", s), decision: .adopt, reason: "樹木下で FIX せず、2回の観測が 1cm で一致"), .ok)
        }
        if case .needsReason = ReviewPolicy.gate(cand(), decision: .reject, reason: nil) {} else { XCTFail("却下は理由が要る") }
        XCTAssertEqual(ReviewPolicy.gate(cand("a", .float), decision: .hold, reason: nil), .ok, "保留は理由なしで押せる")
    }

    func testLedgerRefusesAndRecordsReason() throws {
        var L = ReviewLedger()
        XCTAssertThrowsError(try L.decide(cand("o1", .float), .adopt, reason: nil, by: "sv-A")) { e in
            guard case ReviewError.reasonRequired = e else { return XCTFail("\(e)") }
        }
        XCTAssertTrue(L.records.isEmpty, "通らなかった決定は記録しない")
        XCTAssertThrowsError(try L.decide(cand("o1"), .adopt, reason: nil, by: " ")) { XCTAssertEqual($0 as? ReviewError, .surveyorRequired) }
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(try L.decide(cand("o1", .float), .adopt, reason: "  上空が狭い。2回一致  ", by: "sv-A", at: at), .recorded)
        let r = try XCTUnwrap(L.current("o1"))
        XCTAssertEqual(r.reason, "上空が狭い。2回一致", "理由は記録に残る（前後の空白は除く）")
        XCTAssertEqual(r.solution, .float); XCTAssertEqual(r.by, "sv-A"); XCTAssertEqual(r.at, at); XCTAssertEqual(r.decision, .adopt)
        // ファイルに残して読み戻しても理由が残る
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f) }
        try L.save(f)
        XCTAssertEqual(ReviewLedger.load(f), L)
    }

    func testLedgerNoDoubleAndAppendOnly() throws {
        var L = ReviewLedger()
        try L.decide(cand("o1"), .adopt, reason: nil, by: "sv-A")
        XCTAssertEqual(try L.decide(cand("o1"), .adopt, reason: nil, by: "sv-A"), .unchanged, "二度押し・再送で記録を増やさない")
        XCTAssertEqual(L.records.count, 1)
        try L.decide(cand("o1"), .reject, reason: "R02 の観測と 5cm 違う", by: "sv-A")
        XCTAssertEqual(L.history("o1").map(\.decision), [.adopt, .reject], "変えた時は前の決定を消さずに足す")
        XCTAssertEqual(L.current("o1")?.decision, .reject)
    }

    func testInboxDedupe() throws {
        var box = ObservationInbox()
        XCTAssertEqual(box.receive(cand("o1")), .added)
        XCTAssertEqual(box.receive(cand("o1")), .duplicate, "同じ観測の再送")
        XCTAssertEqual(box.receive(cand("o2", .float)), .added)
        XCTAssertEqual(box.receive(cand("o1", n: 9.9)), .mismatch, "同じ obs_id で中身が違う")
        XCTAssertEqual(box.items.count, 2)
        XCTAssertEqual(box.items[0].northing, 1.0, "先に来た方を上書きしない")
        XCTAssertEqual(box.mismatched.map(\.northing), [9.9])
        XCTAssertEqual(box.duplicateCount, 1)
        var L = ReviewLedger()
        XCTAssertEqual(box.pending(L).map(\.obsID), ["o1", "o2"])
        try L.decide(cand("o1"), .adopt, reason: nil, by: "sv")
        try L.decide(cand("o2", .float), .hold, reason: nil, by: "sv")
        XCTAssertEqual(box.pending(L).map(\.obsID), ["o2"], "採用した物は列から消え、保留は残る")
    }

    func testIdemAndBody() {
        XCTAssertEqual(ReviewPolicy.adoptIdemKey(obsID: "obs-9"), "adopt-obs-9")
        let b = ReviewPolicy.adoptPoint(cand("o1", n: 12.5))
        XCTAssertEqual(b["uuid"] as? String, "u-o1")
        XCTAssertEqual((b["adopt"] as? [String: Double])?["N"], 12.5)
        XCTAssertEqual((b["observations"] as? [Any])?.count, 0)
    }

    // ---- 手元の偽サーバ（URLProtocol。外へは出ない）で、送り直しても二重にならないことを見る ----
    func testResendDoesNotDoubleOnFakeServer() async throws {
        FakeGateway.reset()
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [FakeGateway.self]
        let session = URLSession(configuration: cfg)
        let base = URL(string: "http://fake.invalid/")!
        let cmd = Commander(client: GatewayClient(config: .init(baseURL: base, deviceID: "iA", token: { "t" }), session: session))
        try await cmd.adoptSite("S-1")
        XCTAssertEqual(cmd.crs, "JGD2011/6")

        // 採用：帳面に無い物は送らない
        var L = ReviewLedger()
        let c = cand("obs-77", .float)
        do { _ = try await cmd.adoptReviewed(c, ledger: L, baseVersion: 1); XCTFail("帳面に無い採用が送られた") } catch {}
        XCTAssertEqual(FakeGateway.posts(), 0)
        try L.decide(c, .adopt, reason: "2回一致", by: "sv")
        _ = try await cmd.adoptReviewed(c, ledger: L, baseVersion: 1)
        _ = try await cmd.adoptReviewed(c, ledger: L, baseVersion: 1)       // 返事が届かず送り直した
        XCTAssertEqual(FakeGateway.posts(), 2)
        XCTAssertEqual(FakeGateway.storedChangesets(), 1, "同じ冪等キー → サーバでは1件")
        XCTAssertEqual(FakeGateway.idemKeys(), ["adopt-obs-77"])

        // 子機：同じ観測を2回記録して送っても1件
        let child = Child(client: GatewayClient(config: .init(baseURL: base, deviceID: "c1", token: { "t" }), session: session))
        _ = try await child.assignment(site: "S-1")
        await child.recordObservation(site: "S-1", pointUUID: "u1", name: "P1", obsID: "obs-c1-1", fix: "FIX", n: 1, e: 2)
        await child.recordObservation(site: "S-1", pointUUID: "u1", name: "P1", obsID: "obs-c1-1", fix: "FIX", n: 1, e: 2)
        let r = await child.queue.flush(child.client)
        XCTAssertEqual(r.sent, 1, "端末の貯め置きで1件にまとまる")
        XCTAssertEqual(FakeGateway.storedChangesets(), 2)

        // ボード：生の返事 → 札
        var tr = BoardTracker()
        let s = tr.ingest(try await cmd.rawBoard())
        XCTAssertEqual(s.rovers.map(\.tone), [.fix, .gray])
        XCTAssertEqual(cmd.assignVersion, 4)
    }
}

/// 業務口のまね。changesets は idem_key で1件にまとめる（本物の sync と同じ約束）。
final class FakeGateway: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var postCount = 0
    nonisolated(unsafe) private static var stored: [String: Data] = [:]
    static func reset() { lock.lock(); postCount = 0; stored = [:]; lock.unlock() }
    static func posts() -> Int { lock.lock(); defer { lock.unlock() }; return postCount }
    static func storedChangesets() -> Int { lock.lock(); defer { lock.unlock() }; return stored.count }
    static func idemKeys() -> [String] { lock.lock(); defer { lock.unlock() }; return stored.keys.filter { $0.hasPrefix("adopt-") }.sorted() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let path = request.url?.path ?? "", method = request.httpMethod ?? "GET"
        var body = request.httpBody
        if body == nil, let s = request.httpBodyStream {
            s.open(); var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
            s.close(); body = d
        }
        var code = 200; var out: [String: Any] = [:]
        switch (method, path) {
        case ("GET", "/v1/sites/S-1/board"):
            out = ["site_id": "S-1", "site_no": "123456", "crs": "JGD2011/6", "assign_version": 4, "rovers": [
                ["rover_no": "R01", "device_id": "c1", "stale": false, "at": "2026-12-15T00:00:00Z", "assigned": 2, "done": 1, "adopted": 1,
                 "status": ["fix": "FIX", "lat": 30.0, "lon": 135.0, "correction": ["source": "NTRIP", "age_s": 1.0, "ok": true]]],
                ["rover_no": "R02", "device_id": "c2", "stale": true, "at": NSNull(), "status": NSNull(), "assigned": 1, "done": 0, "adopted": 0]]]
        case ("GET", "/v1/sites/S-1/assignment"):
            out = ["site_id": "S-1", "rover_no": "R01", "version": 4, "points": ["u1"], "crs": "JGD2011/6"]
        case ("POST", "/v1/sites/S-1/changesets"):
            let j = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            if let k = j["idem_key"] as? String {
                Self.lock.lock(); Self.postCount += 1; if Self.stored[k] == nil { Self.stored[k] = body }; Self.lock.unlock()
                out = ["ok": true, "idem_key": k]
            } else { code = 400; out = ["error": "bad_json"] }
        default: code = 404; out = ["error": "no_route"]
        }
        let data = try! JSONSerialization.data(withJSONObject: out)
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

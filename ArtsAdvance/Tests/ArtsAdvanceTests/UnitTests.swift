import XCTest
@testable import ArtsAdvance

/// 段D 単体：通信なしで、モード・QR・SHA256・貯め置きの決まりを確かめる。
final class UnitTests: XCTestCase {
    // ---- モード ----
    func testIPhoneNeverCommander() {
        let me: [String: Any] = ["mode": "commander", "surveyor": "u-x", "site_id": "S-1", "site_no": "123456"]
        XCTAssertEqual(ModePolicy.decide(me: me, error: nil, idiom: .phone), .standalone)
        XCTAssertEqual(ModePolicy.decide(me: me, error: nil, idiom: .pad), .commander(siteID: "S-1", siteNo: "123456", surveyor: "u-x"))
    }
    func testChildScreensOnlyThree() {
        let m = AppMode.child(siteID: "S", siteNo: "000001", roverNo: "R01")
        XCTAssertEqual(ModePolicy.screens(for: m), [.goToPoint, .observe, .confirm])
        XCTAssertFalse(ModePolicy.screens(for: m).contains(.export))
        XCTAssertFalse(ModePolicy.screens(for: m).contains(.otherSites))
    }
    func testErrorsToMode() {
        XCTAssertEqual(ModePolicy.decide(me: nil, error: .unauthorized, idiom: .pad), .locked("鍵が無いか止められている"))
        if case .locked = ModePolicy.decide(me: nil, error: .forbidden("no_seat"), idiom: .phone) {} else { XCTFail("no_seat は止める") }
        XCTAssertEqual(ModePolicy.decide(me: nil, error: .transport("x"), idiom: .phone), .standalone)
        XCTAssertEqual(ModePolicy.decide(me: nil, error: .upstreamDown, idiom: .pad), .standalone)
        XCTAssertEqual(ModePolicy.decide(me: ["mode": "child", "site_id": "S"], error: nil, idiom: .phone), .standalone, "欄が欠けた child は単独")
        XCTAssertEqual(ModePolicy.decide(me: ["mode": "commander"], error: nil, idiom: .pad), .standalone, "測量士の無い commander は単独")
    }
    // ---- 参加 QR ----
    func testJoinQRStrict() {
        let ok = "artsx-join:v1:123456:" + String(repeating: "a", count: 24)
        XCTAssertEqual(JoinQR.parse(ok)?.siteNo, "123456")
        XCTAssertEqual(JoinQR.parse(ok)?.payload, ok)
        for bad in [ok + ":extra", "artsx-join:v2:123456:" + String(repeating: "a", count: 24), "artsx-join:v1:12345:" + String(repeating: "a", count: 24),
                    "artsx-join:v1:１２３４５６:" + String(repeating: "a", count: 24), "artsx-join:v1:123456:short",
                    "artsx-join:v1:123456:" + String(repeating: "a", count: 65), "artsx-join:v1:123456:" + String(repeating: "a", count: 23) + "/",
                    "https://evil/?q=" + ok, ""] {
            XCTAssertNil(JoinQR.parse(bad), bad)
        }
    }
    func testLoginPayload() {
        let qid = String(repeating: "0123456789abcdef", count: 2), tok = "AbCdEfGhIjKlMnOpQrStUv"
        XCTAssertTrue(LoginPayload.isValid("login:v1:\(qid):\(tok)"))
        XCTAssertTrue(LoginPayload.isValid("/l/\(qid)#\(tok)"))
        XCTAssertFalse(LoginPayload.isValid("login:v1:\(qid.uppercased()):\(tok)"))
        XCTAssertFalse(LoginPayload.isValid("login:v1:\(qid):\(tok)\nx"))
        XCTAssertFalse(LoginPayload.isValid("https://x/l/\(qid)#\(tok)"))
    }
    // ---- SHA256（既知の値） ----
    func testSHA256Vectors() {
        XCTAssertEqual(SHA256Hex.of(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256Hex.of(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256Hex.of(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(SHA256Hex.of(Data(repeating: 0x61, count: 1_000_000)), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
        for n in [55, 56, 63, 64, 65] {   // 詰め物の境目
            let d = Data(repeating: 0x41, count: n)
            XCTAssertEqual(SHA256Hex.of(d).count, 64)
        }
    }
    // ---- 貯め置き ----
    func testQueueDedupeAndPersist() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("q-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f) }
        let q = OfflineQueue(file: f)
        let body = try JSONSerialization.data(withJSONObject: ["a": 1])
        await q.push(.init(path: "/x", body: body, idem: "o1"))
        await q.push(.init(path: "/x", body: body, idem: "o1"))
        await q.push(.init(path: "/x", body: body, idem: "o2"))
        let n = await q.count; XCTAssertEqual(n, 2, "同じ観測は二重に貯めない")
        let q2 = OfflineQueue(file: f); let n2 = await q2.count
        XCTAssertEqual(n2, 2, "アプリを落としても残る")
    }
    func testQueueKeepsOnTransportError() async throws {
        // 誰も聞いていない口 → 圏外と同じ。消さずに残す
        let c = GatewayClient(config: .init(baseURL: URL(string: "http://127.0.0.1:9")!, deviceID: "x", token: { "t" }))
        let q = OfflineQueue()
        await q.push(.init(path: "/v1/sites/S/changesets", body: try JSONSerialization.data(withJSONObject: ["idem_key": "o1"]), idem: "o1"))
        let r = await q.flush(c); let n = await q.count
        XCTAssertEqual(r.sent, 0); XCTAssertEqual(n, 1)
    }
    /// 箱166-2：flush が重なっても（送る await の間にもう1つ flush が来ても）各観測は1回だけ送られ、どれも消えない。
    func testConcurrentFlushSendsEachOnceAndLosesNothing() async throws {
        StubServer.set { _, _, _ in Thread.sleep(forTimeInterval: 0.15); return (200, ["ok": true]) }   // 遅い艦
        let c = StubServer.commander().client
        let q = OfflineQueue()
        for id in ["o1", "o2"] {
            await q.push(.init(path: "/v1/sites/S/changesets", body: try JSONSerialization.data(withJSONObject: ["idem_key": id]), idem: id))
        }
        async let a = q.flush(c)
        async let b = q.flush(c)
        let (ra, rb) = await (a, b)
        let sentIDs = StubServer.hits.compactMap { $0.body?["idem_key"] as? String }
        XCTAssertEqual(sentIDs.filter { $0 == "o1" }.count, 1, "o1 は1回だけ送る")
        XCTAssertEqual(sentIDs.filter { $0 == "o2" }.count, 1, "o2 は1回だけ送る（送らずに消さない）")
        XCTAssertEqual(ra.sent + rb.sent, 2)
        let n = await q.count; XCTAssertEqual(n, 0)
        let h = await q.held; XCTAssertTrue(h.isEmpty)
    }
    func testRetryable() {
        XCTAssertTrue(GatewayError.upstreamDown.isRetryable); XCTAssertTrue(GatewayError.transport("x").isRetryable)
        XCTAssertTrue(GatewayError.rateLimited.isRetryable)
        XCTAssertFalse(GatewayError.forbidden("x").isRetryable); XCTAssertFalse(GatewayError.unauthorized.isRetryable)
    }
}

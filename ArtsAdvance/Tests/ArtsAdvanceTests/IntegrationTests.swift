import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

/// 段D 通し：VPS の試験の口（gw 8131 を手元 18131 へ転送）に、司令塔 iPad と子機の部品で実際につなぐ。
/// ARTS_IT_BASE と ARTS_IT_TOK（試験の鍵 JSON、0600）が無ければ飛ばす。本番には向けない。
final class IntegrationTests: XCTestCase {
    var tok: [String: String] = [:]
    /// 冪等キー・観測番号は実行ごとに変える（前の実行の記録が「同じ物の再送」として返らないように）
    let run = UUID().uuidString.prefix(8).lowercased()
    var base: URL!
    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let b = env["ARTS_IT_BASE"], let f = env["ARTS_IT_TOK"] else { throw XCTSkip("試験の口が無い") }
        precondition(b.hasPrefix("http://127.0.0.1:"), "試験の口（手元の転送）だけに向ける")
        base = URL(string: b)!
        tok = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: f))) as! [String: String]
    }
    /// 前の試験が途中で落ちても次が巻き込まれないよう、iPad の開いている現場を閉じる。
    override func tearDown() async throws {
        guard base != nil, let t = tok["iA"] else { return }
        let c = GatewayClient(config: .init(baseURL: base, deviceID: "iA", token: { t })); c.surveyorToken = lastSurveyor
        if let me = try? await c.call("GET", "/v1/me"), let sid = me["site_id"] as? String { _ = try? await c.call("POST", "/v1/sites/\(sid)/close", json: [String: Any]()) }
    }
    var lastSurveyor: String?
    func client(_ dev: String) -> GatewayClient {
        let t = tok[dev]!; return GatewayClient(config: .init(baseURL: base, deviceID: dev, token: { t }))
    }
    func expectError(_ want: GatewayError, _ msg: String, _ f: () async throws -> Void) async {
        do { try await f(); XCTFail("\(msg): 通ってしまった") }
        catch let e as GatewayError { XCTAssertEqual(e, want, msg) }
        catch { XCTFail("\(msg): \(error)") }
    }
    /// 本人スマホ（ps＝測量士A）が iPad の QR を読んで承認する。
    func approveOnPhone(_ qr: String, phone: String = "ps") async throws {
        let p = client(phone)
        let s = try await p.call("POST", "/v1/login/qr/scan", json: ["payload": qr])
        XCTAssertEqual(s["can_approve"] as? Bool, true)
        let a = try await p.call("POST", "/v1/login/qr/approve", json: ["payload": qr, "approve": true])
        XCTAssertEqual(a["status"] as? String, "approved")
    }
    func surveyorLogin(_ cmd: Commander) async throws {
        let (qr, qid) = try await cmd.startSurveyorLogin()
        XCTAssertTrue(LoginPayload.isValid(qr), "iPad の出す QR が決まった形")
        let early = try await cmd.pollSurveyorLogin(qid: qid); XCTAssertFalse(early, "承認前は入れない")
        try await approveOnPhone(qr)
        let ok = try await cmd.pollSurveyorLogin(qid: qid); XCTAssertTrue(ok, "承認後は測量士セッションが入る"); lastSurveyor = cmd.client.surveyorToken
        await expectError(.conflict(""), "同じ QR で二度は入れない") { _ = try await cmd.pollSurveyorLogin(qid: qid) }
    }

    func test1_FullFlow() async throws {
        let iA = client("iA"), cmd = Commander(client: iA)
        // 起動：測量士ログイン前は単独
        let me0 = try await cmd.client.call("GET", "/v1/me"); XCTAssertEqual(ModePolicy.decide(me: me0, error: nil, idiom: .pad), .standalone)
        try await surveyorLogin(cmd)
        let meA = try await iA.call("GET", "/v1/me"); if case .commander = ModePolicy.decide(me: meA, error: nil, idiom: .pad) {} else { XCTFail("iPad＋測量士 → 司令塔") }
        // 同じ測量士の印を iPhone に付けても司令塔にならない（サーバも端末も）
        let p1 = client("p1"); p1.surveyorToken = iA.surveyorToken
        let meP = try await p1.call("GET", "/v1/me"); XCTAssertEqual(ModePolicy.decide(me: meP, error: nil, idiom: .phone), .standalone)

        try await cmd.createSite(caseCode: "TST-001", crs: "JGD2011/6", name: "段D 通し")
        let sid = try XCTUnwrap(cmd.siteID)
        let (qr, tid, _) = try await cmd.issueJoinQR()
        XCTAssertNotNil(JoinQR.parse(qr.payload))

        // 子機 c1..c10 が読む → 1台ずつ承認 → R01..R10
        var kids: [String: Child] = [:]
        for i in 1...10 {
            let k = Child(client: client("c\(i)")); kids["c\(i)"] = k
            _ = try await k.join(qr)
            let reqs = try await cmd.pendingRequests(); XCTAssertEqual(reqs.count, 1, "承認は1台ずつ")
            let r = try await cmd.approve(reqs[0].rid); XCTAssertEqual(r, String(format: "R%02d", i))
        }
        // 11台目：札は有効でも弾く（captain 決定 1現場10台）
        await expectError(.conflict("cap_reached"), "11台目の申請 → 409") { _ = try await Child(client: self.client("c11")).join(qr) }

        // 子機のモードと画面
        let me1 = try await kids["c1"]!.me()
        let m1 = ModePolicy.decide(me: me1, error: nil, idiom: .phone)
        XCTAssertEqual(m1, .child(siteID: sid, siteNo: cmd.siteNo!, roverNo: "R01"))
        XCTAssertEqual(ModePolicy.screens(for: m1).count, 3)

        // 計画点（採用値つき）を入れて割り振る。別の画面で同時に割り振られても1回やり直して通る
        let U = (1...3).map { _ in UUID().uuidString.lowercased() }
        let plan = try await cmd.adopt(points: U.enumerated().map { ["uuid": $1, "name": "D\($0 + 1)", "observations": [], "adopt": ["N": -150000.0 - Double($0), "E": -20000.0]] },
                                       idem: "d-plan-\(run)", baseVersion: 0)
        XCTAssertEqual(plan["new_points"] as? Int, 3)
        let other = Commander(client: iA); try await other.adoptSite(sid)   // 同じ iPad の別画面
        try await other.assign(["R01": [U[0]]])
        try await cmd.assign(["R01": [U[0], U[1]], "R02": [U[2]]])
        XCTAssertEqual(cmd.assignVersion, 2)
        let a1 = try await kids["c1"]!.assignment(site: sid); XCTAssertEqual(a1.points, [U[0], U[1]])
        _ = try await kids["c2"]!.assignment(site: sid)

        // パック（30MB の図面を含む）を全部取って sha を確かめる
        let pack = try await kids["c1"]!.fetchPack(site: sid)
        XCTAssertGreaterThanOrEqual(pack.count, 4)

        // 状態と観測
        try await kids["c1"]!.sendStatus(site: sid, lat: 30.2, lon: 135.2, fix: "FIX", hacc: 0.012, correctionSource: "NTRIP", correctionAge: 1.2, battery: 80)
        await kids["c1"]!.recordObservation(site: sid, pointUUID: U[0], name: "D1", obsID: "obs-c1-1-\(run)", fix: "FIX", n: -150000.004, e: -20000.0)
        await kids["c1"]!.recordObservation(site: sid, pointUUID: U[0], name: "D1", obsID: "obs-c1-1-\(run)", fix: "FIX", n: -150000.004, e: -20000.0)
        let f1 = await kids["c1"]!.queue.flush(kids["c1"]!.client)
        XCTAssertEqual(f1.sent, 1); XCTAssertEqual(f1.dropped, [])

        var b = try await cmd.board()
        let r1 = try XCTUnwrap(b.rovers.first { $0.roverNo == "R01" })
        XCTAssertEqual(r1.fix, "FIX"); XCTAssertEqual(r1.correctionSource, "NTRIP"); XCTAssertFalse(r1.stale)
        XCTAssertEqual(r1.assigned, 2); XCTAssertEqual(r1.done, 1); XCTAssertEqual(r1.adopted, 0)
        _ = try await cmd.adopt(points: [["uuid": U[0], "name": "D1", "observations": [], "adopt": ["N": -150000.004, "E": -20000.0]]], idem: "d-adopt1-\(run)", baseVersion: 1)
        b = try await cmd.board(); XCTAssertEqual(b.rovers.first { $0.roverNo == "R01" }?.adopted, 1)

        // 子機は採否を送れない
        await expectError(.forbidden("child_cannot_adopt"), "子機の採用 → 403") {
            try await kids["c2"]!.client.call("POST", "/v1/sites/\(sid)/changesets", json: ["idem_key": "x", "base_version": 0, "crs": "JGD2011/6",
                                                                                           "points": [["uuid": U[2], "name": "D3", "observations": [], "adopt": ["N": 1, "E": 2]]]])
        }
        // 札を取り消す → 以後読めない。閉じる → 子機は単独へ
        try await cmd.revokeTicket(tid)
        try await cmd.close()
        let after = try await kids["c1"]!.me()
        XCTAssertEqual(ModePolicy.decide(me: after, error: nil, idiom: .phone), .standalone, "閉じたら子機は単独へ")
        await expectError(.forbidden("not_member"), "閉じた現場には観測を送れない") {
            try await kids["c1"]!.client.call("POST", "/v1/sites/\(sid)/status", json: ["fix": "FIX"])
        }
        // 閉じた後に届いた観測は通らないが、黙って消さず止め置きに残る（BUG-D2）
        await kids["c2"]!.recordObservation(site: sid, pointUUID: U[2], name: "D3", obsID: "obs-c2-late-\(run)", fix: "FIX", n: 1, e: 2)
        _ = await kids["c2"]!.queue.flush(kids["c2"]!.client)
        let held = await kids["c2"]!.queue.held; let left = await kids["c2"]!.queue.count
        XCTAssertEqual(held.count, 1, "通らなかった観測は止め置きに残る"); XCTAssertEqual(left, 0)
    }

    /// 平面直角の系が 6 系でない現場（例：沖縄の 15 系）でも、子機の観測が届く。
    func test2_OtherZoneSite() async throws {
        let iA = client("iA"), cmd = Commander(client: iA)
        try await surveyorLogin(cmd)
        try await cmd.createSite(caseCode: "TST-001", crs: "JGD2011/15", name: "段D 15系")
        let sid = try XCTUnwrap(cmd.siteID)
        let (qr, _, _) = try await cmd.issueJoinQR()
        let k = Child(client: client("c1")); _ = try await k.join(qr)
        _ = try await cmd.approve(try await cmd.pendingRequests()[0].rid)
        let u = UUID().uuidString.lowercased()
        let plan = try await cmd.adopt(points: [["uuid": u, "name": "Z1", "observations": [], "adopt": ["N": 1.0, "E": 2.0]]], idem: "z-plan-\(run)", baseVersion: 0)
        XCTAssertEqual(plan["new_points"] as? Int, 1, "司令塔の計画点が 15 系の現場に入る")
        let before = await k.recordObservation(site: sid, pointUUID: u, name: "Z1", obsID: "obs-z-0-\(run)", fix: "FIX", n: 1.0, e: 2.0)
        XCTAssertFalse(before, "系を知る前は貯めない")
        _ = try await k.assignment(site: sid); XCTAssertEqual(k.crsBySite[sid], "JGD2011/15")
        await k.recordObservation(site: sid, pointUUID: u, name: "Z1", obsID: "obs-z-1-\(run)", fix: "FIX", n: 1.001, e: 2.0)
        let f = await k.queue.flush(k.client)
        XCTAssertEqual(f.sent, 1, "15 系の現場でも観測が届く"); XCTAssertEqual(f.dropped, [])
        try await cmd.close()
    }

    /// 圏外での参加は認めない（captain 決定）。参加の後で一時的に圏外になった観測は貯めて、つながったら送る。
    func test3_NoOfflineJoin() async throws {
        let iA = client("iA"), cmd = Commander(client: iA)
        try await surveyorLogin(cmd)
        try await cmd.createSite(caseCode: "TST-001", crs: "JGD2011/6", name: "段D 圏外")
        let sid = try XCTUnwrap(cmd.siteID)
        let (qr, _, _) = try await cmd.issueJoinQR()
        // 圏外の子機：参加の要求は届かず、貯めもしない。単独のまま
        let dead = GatewayClient(config: .init(baseURL: URL(string: "http://127.0.0.1:9")!, deviceID: "c3", token: { "x" }))
        let off = Child(client: dead)
        do { _ = try await off.join(qr); XCTFail("圏外で参加できてしまった") }
        catch let e as GatewayError { XCTAssertTrue(e.isRetryable); XCTAssertEqual(ModePolicy.decide(me: nil, error: e, idiom: .phone), .standalone) }
        let pushed = await off.queue.push(.init(path: "/v1/join", body: try JSONSerialization.data(withJSONObject: ["qr": qr.payload]), idem: "j1-\(run)"))
        XCTAssertFalse(pushed, "参加は貯め置きに入れない"); let n0 = await off.queue.count; XCTAssertEqual(n0, 0)
        // 圏外で作った「署名つき参加」などの別形式はサーバが読まない
        await expectError(.badResponse(400), "別形式の参加 QR → 400") {
            try await self.client("c3").call("POST", "/v1/join", json: ["qr": qr.payload + ":offline-sig-AAAA"])
        }
        await expectError(.badResponse(400), "参加の札なしで端末から現場番号だけ → 400") {
            try await self.client("c3").call("POST", "/v1/join", json: ["qr": "artsx-join:v1:\(cmd.siteNo!)"])
        }
        // 承認されていない子機は観測を送れない（圏外で勝手に参加したことにはできない）
        await expectError(.forbidden("not_member"), "未承認の子機の観測 → 403") {
            try await self.client("c3").call("POST", "/v1/sites/\(sid)/changesets", json: ["idem_key": "y", "base_version": 0, "crs": "JGD2011/6", "points": []])
        }
        // 参加した子機が一時的に圏外 → 貯める → つながったら送る（従来どおり）
        let k = Child(client: client("c3")); _ = try await k.join(qr)
        _ = try await cmd.approve(try await cmd.pendingRequests()[0].rid)
        let u = UUID().uuidString.lowercased()
        _ = try await cmd.adopt(points: [["uuid": u, "name": "Q1", "observations": [], "adopt": ["N": 1.0, "E": 2.0]]], idem: "q-plan-\(run)", baseVersion: 0)
        _ = try await k.assignment(site: sid)
        await k.recordObservation(site: sid, pointUUID: u, name: "Q1", obsID: "obs-q-1-\(run)", fix: "FIX", n: 1.0, e: 2.0)
        let r0 = await k.queue.flush(dead); let n1 = await k.queue.count
        XCTAssertEqual(r0.sent, 0); XCTAssertEqual(n1, 1, "圏外の間は残る")
        let r1 = await k.queue.flush(k.client); let n2 = await k.queue.count
        XCTAssertEqual(r1.sent, 1); XCTAssertEqual(n2, 0)
        try await cmd.close()
    }

    /// 艦（P510）へのトンネルを切った時だけ走らせる（ARTS_IT_DOWN=1）。パックは 503＝再送待ち、子機は単独で測り続ける。
    func test4_UpstreamDown() async throws {
        guard ProcessInfo.processInfo.environment["ARTS_IT_DOWN"] == "1" else { throw XCTSkip("トンネルを切った時だけ") }
        let iA = client("iA"), cmd = Commander(client: iA)
        try await surveyorLogin(cmd)                      // ログイン・現場は VPS だけで完結（艦が止まっても組める）
        try await cmd.createSite(caseCode: "TST-001", crs: "JGD2011/6", name: "段D 艦断")
        let sid = try XCTUnwrap(cmd.siteID)
        let (qr, _, _) = try await cmd.issueJoinQR()
        let k = Child(client: client("c4")); _ = try await k.join(qr)
        _ = try await cmd.approve(try await cmd.pendingRequests()[0].rid)
        do { _ = try await k.fetchPack(site: sid); XCTFail("艦断でパックが取れた") }
        catch let e as GatewayError { XCTAssertEqual(e, .upstreamDown); XCTAssertTrue(e.isRetryable) }
        try await cmd.close()
    }
}

import XCTest
import Foundation
@testable import ArtsAdvance

/// 右：参加 QR（段2）・測量士ログイン（段1）・現場の作成と終了（段7①・未採否の確認）。間違えば落ちる。
@MainActor
final class StoreRightTests: XCTestCase {
    final class Srv: @unchecked Sendable {
        let lock = NSLock()
        let clock: ManualClock
        var open = true
        var tickets: [String: Bool] = [:]      // tid → 失効したか
        var qrOverride: String?
        var loginApproved = false
        var created: [String: Any]?
        var n = 0
        init(_ c: ManualClock) { clock = c }
        func iso(_ d: Date) -> String { let f = ISO8601DateFormatter(); return f.string(from: d) }
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            if !open && p.hasPrefix("/v1/sites/S-1/") { return (403, ["error": "not_member"]) }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"): return (200, Synth.board([Synth.rover("R01")]))
            case ("GET", "/v1/sites/S-1/points"): return (200, ["points": [Any](), "rovers": [Any]()])
            case ("POST", "/v1/sites/S-1/tickets"):
                n += 1; let tid = "t\(n)"; tickets[tid] = false
                return (200, ["tid": tid, "qr": qrOverride ?? "artsx-join:v1:123456:abcdefghijklmnopqrstuvwx\(n)", "expires_at": iso(clock.now().addingTimeInterval(600))])
            case ("POST", "/v1/login/qr"): return (200, ["qr": "login:v1:" + String(repeating: "a", count: 32) + ":" + String(repeating: "B", count: 24), "qid": "q1"])
            case ("GET", "/v1/login/qr/q1"): return (200, loginApproved ? ["surveyor_token": "sv-new"] : ["status": "pending"])
            case ("GET", "/v1/cases"): return (200, ["cases": [["code": "000001", "name": "合成の案件"]]])
            case ("POST", "/v1/sites"): created = b; return (200, ["site_id": "S-1", "site_no": "123456", "cap": b?["cap"] ?? 10])
            case ("POST", "/v1/sites/S-1/close"): open = false; return (200, ["closed": true])
            default: break
            }
            if m == "DELETE", p.hasPrefix("/v1/sites/S-1/tickets/") {
                let tid = String(p.split(separator: "/").last!)
                guard tickets[tid] == false else { return (404, ["error": "no_ticket"]) }
                tickets[tid] = true; return (200, ["revoked": 1])
            }
            return (404, ["error": "no_route"])
        }
    }
    func make(_ srv: Srv, open: Bool = true) async -> AdvanceStore {
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: srv.clock)
        if open { await s.open(siteID: "S-1") }
        return s
    }

    func testJoinQRFormatExpiryRevokeReissue() async {
        let clock = ManualClock(), srv = Srv(clock); let s = await make(srv); let q = s.joinQR
        await q.issue()
        XCTAssertEqual(q.payload, "artsx-join:v1:123456:abcdefghijklmnopqrstuvwx1", "QR は artsx-join:v1:<番号>:<札> だけ")
        XCTAssertEqual(q.siteNoText, "123456")
        XCTAssertEqual(q.statusText, "残り 10:00")
        clock.advance(599); q.tick()
        XCTAssertEqual(q.statusText, "残り 0:01"); XCTAssertNotNil(q.payload)
        clock.advance(1); await s.tick()
        XCTAssertNil(q.payload, "10 分で QR を出さない")
        XCTAssertEqual(q.state, .expired(tid: "t1")); XCTAssertEqual(q.statusText, "期限切れ")
        await q.reissue()
        XCTAssertEqual(q.payload?.hasSuffix("x2"), true)
        await q.reissue()
        XCTAssertEqual(srv.tickets["t2"], true, "出し直しは前の札を失効させてから")
        XCTAssertEqual(q.payload?.hasSuffix("x3"), true)
        await q.revoke()
        XCTAssertEqual(q.state, .revoked); XCTAssertNil(q.payload); XCTAssertEqual(srv.tickets["t3"], true)
    }

    func testJoinQRWithExtraFieldIsRefused() async {
        let clock = ManualClock(), srv = Srv(clock); srv.qrOverride = "artsx-join:v1:123456:abcdefghijklmnopqrstuvwx:extra"
        let s = await make(srv)
        await s.joinQR.issue()
        XCTAssertNil(s.joinQR.payload, "他の欄がある QR は出さない")
        XCTAssertEqual(s.joinQR.state, .none)
        XCTAssertNotNil(s.joinQR.message)
    }

    func testSurveyorLoginQR60Seconds() async {
        let clock = ManualClock(), srv = Srv(clock)
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(surveyor: nil), surveyor: "sv", clock: clock)
        let L = s.login
        XCTAssertEqual(L.state, .loggedOut)
        await L.start()
        XCTAssertNotNil(L.payload)
        clock.advance(59); await L.poll()
        XCTAssertNotNil(L.payload, "59 秒ではまだ出す")
        clock.advance(1); await L.poll()
        XCTAssertEqual(L.state, .expired, "60 秒で期限切れ")
        XCTAssertNil(L.payload)
        let polls = StubServer.count("GET", "/v1/login/qr/q1")
        XCTAssertEqual(polls, 1, "期限切れの後は問い合わせない")
        await L.start(); srv.loginApproved = true; await L.poll()
        XCTAssertEqual(L.state, .loggedIn)
        XCTAssertEqual(s.commander.client.surveyorToken, "sv-new")
        L.logout()
        XCTAssertNil(s.commander.client.surveyorToken); XCTAssertEqual(L.state, .loggedOut)
    }

    func testCreateSiteValidation() async {
        let clock = ManualClock(), srv = Srv(clock); let s = await make(srv, open: false); let site = s.site
        XCTAssertEqual(site.phase, .noSite)
        await site.loadCases()
        XCTAssertEqual(site.cases.map(\.code), ["000001"])
        do { let v = await site.create(caseCode: "999999", crs: "JGD2011/6", name: "x"); XCTAssertFalse(v, "許可されていない案件は作れない") }
        do { let v = await site.create(caseCode: "000001", crs: " ", name: "x"); XCTAssertFalse(v) }
        do { let v = await site.create(caseCode: "000001", crs: "JGD2011/6", name: "x", cap: 11); XCTAssertFalse(v) }
        XCTAssertNil(srv.created, "確かめで落ちた物は送らない")
        do { let v = await site.create(caseCode: "000001", crs: "JGD2011/6", name: "x", cap: 4); XCTAssertTrue(v) }
        XCTAssertEqual(site.phase, .open(siteID: "S-1"))
        XCTAssertEqual(srv.created?["cap"] as? Int, 4)
    }

    func testCloseNeedsConfirmWhenUnreviewedThenStops() async {
        let clock = ManualClock(), srv = Srv(clock); let s = await make(srv)
        s.review.receive(ReviewCandidate(obsID: "o1", pointUUID: "u", pointName: "P1", roverNo: "R01", solution: .float, northing: 0, easting: 0))
        XCTAssertEqual(s.closeWarning, "採否の決まっていない観測が 1 件あります。閉じますか")
        do { let v = await s.closeSite(confirmed: false); XCTAssertFalse(v, "未決があれば確かめずに閉じない") }
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/close"), 0)
        await s.joinQR.issue()
        do { let v = await s.closeSite(confirmed: true); XCTAssertTrue(v) }
        XCTAssertEqual(s.site.phase, .closed)
        XCTAssertNil(s.joinQR.payload, "閉じたら参加 QR を出さない")
        let fetches = s.boardFetches
        clock.advance(10); await s.tick()
        XCTAssertEqual(s.boardFetches, fetches, "閉じた現場のボードは取りに行かない")
        clock.limit = clock.sleeps + 5; await s.run()                    // 閉じていればすぐ戻る
        // 閉じた後の書き込みはサーバが断る（403）→ 文で出す
        do { let v = await s.assignment.save(); XCTAssertFalse(v) }
        XCTAssertEqual(s.assignment.message, "この現場のメンバーではありません（閉じられた現場かもしれません）")
    }

    func testCloseWithNothingPending() async {
        let clock = ManualClock(), srv = Srv(clock); let s = await make(srv)
        XCTAssertNil(s.closeWarning)
        do { let v = await s.closeSite(confirmed: false); XCTAssertTrue(v, "未決が無ければ確かめは要らない") }
    }
}

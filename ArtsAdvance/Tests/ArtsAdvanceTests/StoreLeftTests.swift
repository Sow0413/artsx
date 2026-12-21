import XCTest
import Foundation
@testable import ArtsAdvance

/// 左：点の列と検索（設計書 §9 の落ちる検査）・申請の承認／却下（計画 段3）。
@MainActor
final class StoreLeftTests: XCTestCase {
    func testHundredPointsHeaderSearchSelect() async {
        StubServer.set { m, p, _ in p == "/v1/sites/S-1/board" ? (200, Synth.board([])) : (404, [:]) }
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(), plan: Synth.plan(100))
        await s.open(siteID: "S-1")
        XCTAssertEqual(s.points.rows.count, 100, "合成 100 点 → 100 行")
        XCTAssertEqual(s.header.summaryText, "全体 100 点のうち 0 点済み")
        for n in ["P3", "P50", "p99 "] { s.points.add(Synth.obs(n)) }
        XCTAssertEqual(s.header.summaryText, "全体 100 点のうち 3 点済み")
        s.points.query = "P1"
        XCTAssertEqual(s.points.rows.map(\.point.name), ["P1"] + (10...19).map { "P\($0)" } + ["P100"], "検索「P1」で 12 行")
        XCTAssertEqual(s.points.countText, "12 件")
        s.points.query = ""; s.points.filter = .done
        XCTAssertEqual(s.points.rows.map(\.point.name), ["P3", "P50", "P99"])
        s.points.filter = .remaining
        XCTAssertEqual(s.points.rows.count, 97)
        s.selectPoint("p15")
        XCTAssertEqual(s.detail, .point("P15"), "P15 を触ると右が点の詳しい所")
        XCTAssertEqual(s.points.selectedRow?.point.name, "P15")
        s.selectPoint("Q1")
        XCTAssertEqual(s.detail, .reviewQueue, "計画に無い点は選べない")
        let marks = s.planMarks
        XCTAssertEqual(marks.first { $0.name == "P3" }?.shape, .doneDot)
        XCTAssertEqual(marks.first { $0.name == "P4" }?.shape, .remainingDiamond, "済み●／残り◇ を形でも分ける")
    }

    /// 点の詳しい所に、一番新しい観測の開始・終了・秒を出す（開始・終了の無い古い観測は出さない）。
    func testPointDetailShowsStartEndSeconds() async {
        StubServer.set { m, p, _ in p == "/v1/sites/S-1/board" ? (200, Synth.board([])) : (404, [:]) }
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(), plan: Synth.plan(3))
        await s.open(siteID: "S-1")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        s.points.add(Synth.obs("P1"))
        s.selectPoint("P1")
        XCTAssertNil(s.points.selectedTiming, "開始・終了の無い観測しか無ければ出さない")
        var a = Synth.obs("P1"); a.startedAt = t0; a.endedAt = t0.addingTimeInterval(12); a.recordedAt = t0.addingTimeInterval(12)
        var b = Synth.obs("p1 "); b.startedAt = t0.addingTimeInterval(600); b.endedAt = t0.addingTimeInterval(630); b.recordedAt = t0.addingTimeInterval(630)
        s.points.add(b); s.points.add(a)
        let tm = s.points.selectedTiming
        XCTAssertEqual(tm?.startedAt, t0.addingTimeInterval(600), "一番新しい観測（終了が後の物）")
        XCTAssertEqual(tm?.seconds, 30)
        XCTAssertEqual(tm?.startedText, "2027-01-15 17:10:00"); XCTAssertEqual(tm?.endedText, "2027-01-15 17:10:30")
        XCTAssertEqual(tm?.secondsText, "30秒")
        s.selectPoint("P2")
        XCTAssertNil(s.points.selectedTiming, "観測の無い点")
        // 前からの記録（開始・終了の欄が無い JSON）も読める
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","name":"P3","workID":"w","solution":"fix","needsResurvey":false,"recordedAt":0}"#
        let m = try? JSONDecoder().decode(ObservedMark.self, from: Data(old.utf8))
        XCTAssertEqual(m?.name, "P3"); XCTAssertNil(m?.startedAt)
    }

    /// 申請の列のサーバ。上限・R番号の重複は本物（adv.py）と同じ返事。
    final class Reqs: @unchecked Sendable {
        let lock = NSLock()
        var pending: [String: String] = ["rq1": "dev-a", "rq2": "dev-b", "rq3": "dev-c"]
        var members: [String: String] = [:]   // R番号 → 端末
        var cap = 2
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"):
                return (200, Synth.board(members.keys.sorted().map { Synth.rover($0) }))
            case ("GET", "/v1/sites/S-1/requests"):
                return (200, ["requests": pending.keys.sorted().map { ["rid": $0, "device_id": pending[$0]!, "name": "端末\($0)", "at": "2026-12-15T00:00:00Z"] },
                              "children": members.count, "cap": cap])
            default: break
            }
            let parts = p.split(separator: "/").map(String.init)
            if m == "POST", parts.count == 6, parts[3] == "requests", parts[5] == "approve" {
                guard let dev = pending[parts[4]] else { return (404, ["error": "no_request"]) }
                if (b?["approve"] as? Bool) == false { pending[parts[4]] = nil; return (200, ["status": "denied"]) }
                if members.count >= cap { return (409, ["error": "cap_reached"]) }
                let want = b?["rover_no"] as? String
                if let want, members[want] != nil { return (409, ["error": "rover_no_taken"]) }
                let no = want ?? (1...10).map { String(format: "R%02d", $0) }.first { members[$0] == nil }!
                members[no] = dev; pending[parts[4]] = nil
                return (200, ["status": "approved", "device_id": dev, "rover_no": no])
            }
            if m == "POST", parts.count == 6, parts[3] == "members", parts[5] == "remove" {
                guard let k = members.first(where: { $0.value == parts[4] })?.key else { return (404, ["error": "not_member"]) }
                members[k] = nil; return (200, ["removed": 1])
            }
            return (404, ["error": "no_route"])
        }
    }

    func testApproveDenyCapAndRoverNo() async throws {
        let srv = Reqs(); srv.members = ["R01": "dev-z"]; srv.cap = 3
        StubServer.set(srv.handle)
        let clock = ManualClock()
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: clock)
        await s.open(siteID: "S-1")
        let r = s.requests
        await r.refresh()
        XCTAssertEqual(r.requests.map(\.rid), ["rq1", "rq2", "rq3"])
        XCTAssertEqual(r.requests.first?.deviceName, "端末rq1")
        XCTAssertEqual(r.roverNo(for: "rq1"), "R02", "次の空き（R01 は使用中）")
        XCTAssertThrowsError(try r.choose("R01", for: "rq1"), "使われている R番号は選べない")
        XCTAssertThrowsError(try r.choose("R11", for: "rq1"), "R01〜R10 だけ")
        try r.choose("r05", for: "rq1")
        XCTAssertThrowsError(try r.choose("R05", for: "rq2"), "別の申請で選んだ R番号も選べない")
        XCTAssertEqual(r.roverNo(for: "rq2"), "R02")
        await s.approve("rq1")
        XCTAssertEqual(StubServer.hits.last { $0.path.hasSuffix("/approve") }?.body?["rover_no"] as? String, "R05", "選んだ R番号で送る")
        XCTAssertEqual(r.requests.map(\.rid), ["rq2", "rq3"])
        await r.deny("rq3")
        XCTAssertEqual(StubServer.hits.last?.body?["approve"] as? Bool, false, "却下は approve:false")
        XCTAssertEqual(r.requests.map(\.rid), ["rq2"])
        await s.approve("rq2")                       // 3台目 → 上限
        XCTAssertTrue(r.isFull)
        XCTAssertEqual(r.approveBlockedText, "上限の 3 台に達しています")
        // 上限なのに押しても送らない
        srv.pending["rq4"] = "dev-d"; await r.refresh()
        let before = StubServer.hits.count
        await s.approve("rq4")
        XCTAssertEqual(StubServer.hits.count, before, "上限に達したら承認を送らない")
        XCTAssertEqual(r.message, "上限の 3 台に達しています")
    }

    func testServer409IsShownAsIs() async {
        let srv = Reqs(); srv.cap = 1; srv.members = [:]
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock())
        await s.open(siteID: "S-1")
        await s.requests.refresh()
        srv.members["R01"] = "other"                  // iPad が知らない間に他で埋まった
        await s.approve("rq1")
        XCTAssertEqual(s.requests.message, "上限の台数に達しています", "409 をそのまま出す")
        XCTAssertTrue(s.requests.isFull)
        XCTAssertEqual(s.requests.requests.count, 3, "上限で断られた申請は列に残す")
    }

    func testRemoveRover() async {
        let srv = Reqs(); srv.members = ["R01": "dev-R01"]
        StubServer.set(srv.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock())
        await s.open(siteID: "S-1")
        s.selectRover("R01")
        await s.removeSelectedRover()
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/members/dev-R01/remove"), 1)
        XCTAssertNil(s.selectedRover)
        XCTAssertEqual(s.schedule.lastBoardAttempt, nil, "外したら次の1秒で取り直す")
    }
}

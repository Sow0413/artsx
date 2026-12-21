import XCTest
@testable import ArtsAdvance

/// 段5 F：集約ボードの状態。間違えば落ちる。
final class BoardTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func rover(_ no: String, fix: String?, at: String?, stale: Bool = false, src: String? = "NTRIP", age: Double? = 1.2, ok: Bool? = nil,
               assigned: Int = 0, done: Int = 0, adopted: Int = 0) -> [String: Any] {
        var r: [String: Any] = ["rover_no": no, "device_id": "dev-\(no)", "stale": stale, "assigned": assigned, "done": done, "adopted": adopted]
        if let fix {
            var cor: [String: Any] = [:]
            if let src { cor["source"] = src }
            if let age { cor["age_s"] = age }
            if let ok { cor["ok"] = ok }
            r["status"] = ["lat": 30.1, "lon": 135.7, "fix": fix, "hacc": 0.012, "battery": 80, "heading": 45, "correction": cor]
            r["at"] = at ?? NSNull()
        } else { r["status"] = NSNull(); r["at"] = NSNull() }
        return r
    }
    func board(_ rs: [[String: Any]], version: Int = 3) -> [String: Any] {
        ["site_id": "S-1", "site_no": "123456", "crs": "JGD2011/6", "cap": 10, "assign_version": version, "rovers": rs]
    }

    func testSolutionParse() {
        XCTAssertEqual(SolutionKind.parse("FIX"), .fix)
        XCTAssertEqual(SolutionKind.parse("rtkFix"), .fix, "SurveyCore の FixQuality.rawValue")
        XCTAssertEqual(SolutionKind.parse("RTK_FIX"), .fix)
        XCTAssertEqual(SolutionKind.parse("float"), .float)
        XCTAssertEqual(SolutionKind.parse("単独"), .standalone)
        XCTAssertEqual(SolutionKind.parse("standalone"), .standalone)
        XCTAssertEqual(SolutionKind.parse("none"), .standalone, "FixQualityLabel は none を単独と書く")
        XCTAssertEqual(SolutionKind.parse("CLAS"), .other)
        XCTAssertEqual(SolutionKind.parse("dgps"), .other)
        XCTAssertEqual(SolutionKind.parse(""), .other)
        XCTAssertEqual(SolutionKind.parse(nil), .other)
        XCTAssertEqual(SolutionKind.float.label, "FLOAT")
    }

    func testTilesAndTones() {
        var tr = BoardTracker()
        let s = tr.ingest(board([rover("R10", fix: "FIX", at: "a"), rover("R02", fix: "FLOAT", at: "a"), rover("R01", fix: "単独", at: "a"),
                                 rover("R03", fix: nil, at: nil)]), now: t0)
        XCTAssertEqual(s.rovers.map(\.roverNo), ["R01", "R02", "R03", "R10"], "R番号の順（数の順）")
        XCTAssertEqual(s.rovers.map(\.tone), [.standalone, .float, .gray, .fix])
        XCTAssertTrue(s.rovers[2].isGray, "状態がまだ無い子機は灰色")
        XCTAssertEqual(s.rovers[3].latitude, 30.1)
        XCTAssertEqual(s.rovers[3].heading, 45)
        XCTAssertEqual(s.rovers[3].battery, 80)
        XCTAssertEqual(s.siteNo, "123456"); XCTAssertEqual(s.crs, "JGD2011/6"); XCTAssertEqual(s.assignVersion, 3)
        XCTAssertEqual(s.grayCount, 1)
    }

    func testGrayAfter30sWithoutNewStatus() {
        var tr = BoardTracker()
        tr.ingest(board([rover("R01", fix: "FIX", at: "2026-12-15T00:00:00Z")]), now: t0)
        // 同じ at のまま取り直し（子機が黙っている）
        var s = tr.ingest(board([rover("R01", fix: "FIX", at: "2026-12-15T00:00:00Z")]), now: t0 + 29.9)
        XCTAssertFalse(s.rovers[0].isGray, "29.9 秒はまだ灰色にしない")
        XCTAssertEqual(s.rovers[0].silentSeconds, 29.9, accuracy: 1e-6)
        s = tr.ingest(board([rover("R01", fix: "FIX", at: "2026-12-15T00:00:00Z")]), now: t0 + 30)
        XCTAssertTrue(s.rovers[0].isGray, "30 秒新しい状態が無ければ灰色")
        XCTAssertEqual(s.rovers[0].tone, .gray)
        XCTAssertEqual(s.rovers[0].solution, .fix, "解の種類は覚えておく（色だけ灰色）")
        // 新しい状態が届けば戻る
        s = tr.ingest(board([rover("R01", fix: "FIX", at: "2026-12-15T00:00:31Z")]), now: t0 + 31)
        XCTAssertFalse(s.rovers[0].isGray); XCTAssertEqual(s.rovers[0].silentSeconds, 0)
    }

    func testGrayWhenIPadCannotFetch() {
        var tr = BoardTracker()
        XCTAssertNil(tr.view(now: t0), "一度も取れていなければ出す物が無い")
        tr.ingest(board([rover("R01", fix: "FIX", at: "x")]), now: t0)
        XCTAssertFalse(tr.view(now: t0 + 10)!.rovers[0].isGray)
        XCTAssertTrue(tr.view(now: t0 + 30)!.rovers[0].isGray, "iPad が取り直せない間も時間で灰色になる（古い緑を見せない）")
    }

    /// 箱166-5：FIX を失って 60 秒で「FIX 喪失」。状態は届き続けている（灰色ではない）。偽時計 59/61 秒。
    func testFixLossAt60s() {
        var tr = BoardTracker()
        tr.ingest(board([rover("R01", fix: "FIX", at: "s0", assigned: 5, done: 1)]), now: t0)
        var s = tr.ingest(board([rover("R01", fix: "FLOAT", at: "s1", assigned: 5, done: 1)]), now: t0 + 1)
        XCTAssertEqual(s.rovers[0].health, .ok)
        s = tr.ingest(board([rover("R01", fix: "FLOAT", at: "s59", assigned: 5, done: 1)]), now: t0 + 59)
        XCTAssertEqual(s.rovers[0].health, .ok, "最後の FIX から 59 秒はまだ")
        XCTAssertFalse(s.rovers[0].isGray)
        XCTAssertTrue(s.reassignCandidates.isEmpty)
        s = tr.ingest(board([rover("R01", fix: "単独", at: "s61", assigned: 5, done: 1)]), now: t0 + 61)
        XCTAssertEqual(s.rovers[0].health, .fixLost, "最後の FIX から 61 秒で FIX 喪失")
        XCTAssertFalse(s.rovers[0].isGray, "30秒灰色とは別（状態は届いている）")
        XCTAssertEqual(s.reassignCandidates, ["R01"], "残りのある子機は再割当の候補に出す")
        s = tr.ingest(board([rover("R01", fix: "FIX", at: "s62", assigned: 5, done: 1)]), now: t0 + 62)
        XCTAssertEqual(s.rovers[0].health, .ok, "FIX に戻れば解ける")
        XCTAssertTrue(s.reassignCandidates.isEmpty)
    }

    /// 箱166-5：新しい状態が 180 秒来なければ「通信断」。30 秒の灰色は表示用にそのまま。偽時計 179/181 秒。
    func testCommLossAt180s() {
        var tr = BoardTracker()
        tr.ingest(board([rover("R01", fix: "FIX", at: "s0", assigned: 4, done: 0), rover("R02", fix: "FIX", at: "s0", assigned: 3, done: 3)]), now: t0)
        var s = tr.view(now: t0 + 179)!
        XCTAssertTrue(s.rovers[0].isGray, "30 秒で灰色（表示）")
        XCTAssertEqual(s.rovers[0].health, .ok, "179 秒はまだ通信断にしない")
        XCTAssertTrue(s.reassignCandidates.isEmpty)
        s = tr.view(now: t0 + 181)!
        XCTAssertEqual(s.rovers.map(\.health), [.commLost, .commLost], "181 秒で通信断")
        XCTAssertEqual(s.reassignCandidates, ["R01"], "残りが無い子機（R02）は候補に出さない")
        XCTAssertEqual(BoardTracker.fixLossLimit, 60); XCTAssertEqual(BoardTracker.commLossLimit, 180); XCTAssertEqual(BoardTracker.silentLimit, 30)
    }

    /// 秒は現場パックの設定（fix_loss_s・comm_loss_s）で変えられる。
    func testLossLimitsFromSettings() {
        var tr = BoardTracker(fixLossLimit: 20, commLossLimit: 40)
        tr.ingest(board([rover("R01", fix: "FLOAT", at: "s0", assigned: 1)]), now: t0)
        XCTAssertEqual(tr.view(now: t0 + 21)!.rovers[0].health, .fixLost, "FIX を一度も見ていなければ最初に見た時から数える")
        XCTAssertEqual(tr.view(now: t0 + 41)!.rovers[0].health, .commLost, "通信断を先に出す")
    }

    func testServerStaleIsGray() {
        var tr = BoardTracker()
        let s = tr.ingest(board([rover("R01", fix: "FIX", at: "x", stale: true)]), now: t0)
        XCTAssertTrue(s.rovers[0].isGray, "サーバの時計で 30 秒受けていなければ灰色")
    }

    func testCorrectionLabel() {
        var tr = BoardTracker()
        let s = tr.ingest(board([rover("R01", fix: "FIX", at: "x", src: "VRS-A", age: 1.25),
                                 rover("R02", fix: "FLOAT", at: "x", src: "VRS-A", age: 14),
                                 rover("R03", fix: "FLOAT", at: "x", src: "BASE", age: 3, ok: false),
                                 rover("R04", fix: "単独", at: "x", src: nil, age: nil)]), now: t0)
        XCTAssertEqual(s.rovers[0].correctionLabel, "VRS-A 1.2秒")
        XCTAssertTrue(s.rovers[0].correctionOK)
        XCTAssertEqual(s.rovers[1].correctionLabel, "VRS-A 遅れ 14.0秒", "ok が無ければ 10 秒以上で遅れ")
        XCTAssertFalse(s.rovers[2].correctionOK, "子機の ok=false を優先")
        XCTAssertEqual(s.rovers[3].correctionLabel, "補正なし")
    }

    func testProgressAndRemoval() {
        var tr = BoardTracker()
        var s = tr.ingest(board([rover("R01", fix: "FIX", at: "x", assigned: 10, done: 3, adopted: 1), rover("R02", fix: "FIX", at: "x", assigned: 5, done: 5)]), now: t0)
        XCTAssertEqual(s.rovers[0].remaining, 7)
        XCTAssertEqual(s.rovers[0].progressLabel, "3 / 10 点済み（残り 7）")
        XCTAssertEqual(s.summaryText, "全体 15 点のうち 8 点済み")
        s = tr.ingest(board([rover("R02", fix: "FIX", at: "x", assigned: 5, done: 5)]), now: t0 + 1)
        XCTAssertEqual(s.rovers.map(\.roverNo), ["R02"], "外した子機は札から消える")
    }
}

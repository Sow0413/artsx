import XCTest
@testable import ArtsAdvance

/// 第1段 残タスク2：済み判定・「全体 n 点のうち m 点済み」・点名検索。間違えば落ちる。
final class ProgressTests: XCTestCase {
    let plan100 = (1...100).map { PlannedPoint(name: "P\($0)", northing: Double($0), easting: 0) }
    func obs(_ name: String, work: String = "W1", n: Double? = nil, e: Double? = nil, resurvey: Bool = false, sol: SolutionKind = .fix) -> ObservedMark {
        ObservedMark(name: name, workID: work, solution: sol, northing: n, easting: e, needsResurvey: resurvey)
    }

    func test100PointsThreeDone() {
        let p = PointProgress(plan: plan100, observations: [obs("P3"), obs("P50"), obs("P100"), obs("P3")])
        XCTAssertEqual(p.total, 100)
        XCTAssertEqual(p.done, 3, "同じ点を2回測っても1点")
        XCTAssertEqual(p.remaining, 97)
        XCTAssertEqual(p.summaryText, "全体 100 点のうち 3 点済み")
        XCTAssertEqual(p.row(named: "P3")?.observationCount, 2)
        XCTAssertEqual(p.row(named: "P4")?.isDone, false)
    }
    func testNameKeyLikeCoordinateBook() {
        let p = PointProgress(plan: plan100, observations: [obs("  p7 ")])
        XCTAssertEqual(p.row(named: "P7")?.isDone, true, "大文字・小文字と前後の空白は同じ点（座標簿の name_key と同じ）")
        XCTAssertEqual(p.done, 1)
    }
    func testResurveyAndOtherWorkNotCounted() {
        let p = PointProgress(plan: plan100, observations: [obs("P1", resurvey: true), obs("P2", work: "W-old"), obs("P3")], workID: "W1")
        XCTAssertEqual(p.done, 1, "要再測と別の作業の観測は済みにしない")
        XCTAssertEqual(p.row(named: "P3")?.isDone, true)
        let all = PointProgress(plan: plan100, observations: [obs("P2", work: "W-old")])
        XCTAssertEqual(all.done, 1, "作業を指定しなければ数える")
    }
    func testDuplicatePlanAndUnplanned() {
        let plan = [PlannedPoint(name: "A1"), PlannedPoint(name: "a1 "), PlannedPoint(name: "A2"), PlannedPoint(name: "  ")]
        let p = PointProgress(plan: plan, observations: [obs("A1"), obs("Z9")])
        XCTAssertEqual(p.total, 2, "同じ名前は1点、空の名前は数えない")
        XCTAssertEqual(p.duplicatePlanNames, ["a1 "])
        XCTAssertEqual(p.unplannedObservationNames, ["Z9"])
        XCTAssertEqual(p.summaryText, "全体 2 点のうち 1 点済み")
    }
    func testWithinTolerance() {
        let plan = [PlannedPoint(name: "K1", northing: 100, easting: 200), PlannedPoint(name: "K2", northing: 100, easting: 200),
                    PlannedPoint(name: "K3", northing: 100, easting: 200), PlannedPoint(name: "K4")]
        let o = [obs("K1", n: 100.006, e: 200.008),   // 0.010 m
                 obs("K2", n: 100.05, e: 200),          // 0.050 m
                 obs("K2", n: 100.03, e: 200),          // 0.030 m（一番小さいのを採る）
                 obs("K3"), obs("K4", n: 1, e: 1)]      // 座標が無い
        let p = PointProgress(plan: plan, observations: o, rule: .withinTolerance(meters: 0.02))
        XCTAssertEqual(p.row(named: "K1")!.bestDeltaMeters!, 0.010, accuracy: 1e-9)
        XCTAssertTrue(p.row(named: "K1")!.isDone)
        XCTAssertEqual(p.row(named: "K2")!.bestDeltaMeters!, 0.030, accuracy: 1e-9)
        XCTAssertFalse(p.row(named: "K2")!.isDone, "許容 0.02 を超える")
        XCTAssertFalse(p.row(named: "K3")!.isDone, "観測に座標が無ければ較差を見られない")
        XCTAssertFalse(p.row(named: "K4")!.isDone, "計画に座標が無ければ較差を見られない")
        XCTAssertEqual(p.done, 1)
        let loose = PointProgress(plan: plan, observations: o)   // 既定＝観測が1件でもあれば済み
        XCTAssertEqual(loose.done, 4)
    }
    func testNumericOrder() {
        let p = PointProgress(plan: plan100.shuffled(), observations: [])
        XCTAssertEqual(p.rows.prefix(3).map(\.point.name), ["P1", "P2", "P3"])
        XCTAssertEqual(p.rows.last?.point.name, "P100")
    }
    func testSearch() {
        let p = PointProgress(plan: plan100, observations: [obs("P10"), obs("P15")])
        XCTAssertEqual(p.search("P1").map(\.point.name), ["P1"] + (10...19).map { "P\($0)" } + ["P100"])
        XCTAssertEqual(p.search(" p1").count, 12, "小文字・空白でも同じ")
        XCTAssertEqual(p.search("12").map(\.point.name), ["P12"], "途中一致も拾う")
        XCTAssertEqual(p.search("P1", filter: .remaining).map(\.point.name), ["P1"] + [11, 12, 13, 14, 16, 17, 18, 19].map { "P\($0)" } + ["P100"])
        XCTAssertEqual(p.search("P1", filter: .done).map(\.point.name), ["P10", "P15"])
        XCTAssertEqual(p.search("").count, 100)
        XCTAssertEqual(p.search("Q").count, 0)
        // 前方一致が先、途中一致が後
        let q = PointProgress(plan: [PlannedPoint(name: "X5"), PlannedPoint(name: "5A"), PlannedPoint(name: "B5")], observations: [])
        XCTAssertEqual(q.search("5").map(\.point.name), ["5A", "B5", "X5"])
    }
}

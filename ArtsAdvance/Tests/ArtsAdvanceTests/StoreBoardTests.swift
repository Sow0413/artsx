import XCTest
import Foundation
@testable import ArtsAdvance

/// 段5 F（集約ボード）を画面の中身（AdvanceStore）で。3秒ごとの取り込み・1秒ごとの灰色・数秒以内に出る・30秒で灰色。間違えば落ちる。
@MainActor
final class StoreBoardTests: XCTestCase {
    /// 子機の状態をサーバ側で書き換えられる偽サーバ。
    final class Field: @unchecked Sendable {
        let lock = NSLock()
        var rovers: [[String: Any]] = [Synth.rover("R01"), Synth.rover("R02", fix: "FLOAT")]
        var down = false
        func set(_ r: [[String: Any]]) { lock.lock(); rovers = r; lock.unlock() }
        func setDown(_ d: Bool) { lock.lock(); down = d; lock.unlock() }
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            if down { return (-1, [:]) }
            if m == "GET" && p == "/v1/sites/S-1/board" { return (200, Synth.board(rovers)) }
            return (404, ["error": "no_route"])
        }
    }

    func makeStore(_ f: Field, clock: ManualClock) async -> AdvanceStore {
        StubServer.set(f.handle)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv-A", clock: clock)
        await s.open(siteID: "S-1")
        return s
    }

    func testFetchEvery3SecondsGrayEverySecond() async {
        let f = Field(), clock = ManualClock()
        let s = await makeStore(f, clock: clock)
        let afterOpen = StubServer.count("GET", "/v1/sites/S-1/board")     // adoptSite の1回＋割り振りの読み込みの1回＋最初の取り込み1回
        XCTAssertEqual(afterOpen, 3)
        for _ in 0..<9 { clock.advance(1); await s.tick() }                 // t=1..9 → 3,6,9 で取る
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/board") - afterOpen, 3, "3秒ごとに1回だけ取る（毎秒は叩かない）")
        XCTAssertEqual(s.boardFetches, 4)
    }

    func testNewStatusShowsWithin3Seconds() async {
        let f = Field(), clock = ManualClock()
        let s = await makeStore(f, clock: clock)
        XCTAssertEqual(s.roverRows.map(\.solutionText), ["FIX", "FLOAT"])
        f.set([Synth.rover("R01", fix: "FLOAT", at: "2026-12-15T00:00:05Z"), Synth.rover("R02", fix: "FLOAT")])
        for _ in 0..<3 { clock.advance(1); await s.tick() }
        XCTAssertEqual(s.roverRows.first?.solutionText, "FLOAT", "子機の状態が 3 秒以内にボードに出る")
        XCTAssertEqual(s.roverRows.first?.tone, .float)
    }

    func testFrozenRoverTurnsGrayAt30Seconds() async {
        let f = Field(), clock = ManualClock()
        let s = await makeStore(f, clock: clock)
        // R01 は毎回新しい時刻で届く、R02 は止まったまま
        for i in 1...29 {
            clock.advance(1); f.set([Synth.rover("R01", at: "t\(i)"), Synth.rover("R02", fix: "FLOAT")]); await s.tick()
        }
        XCTAssertEqual(s.roverRows.map(\.tone), [.fix, .float], "29 秒ではまだ灰色にしない")
        clock.advance(1); f.set([Synth.rover("R01", at: "t30"), Synth.rover("R02", fix: "FLOAT")]); await s.tick()
        XCTAssertEqual(s.roverRows.map(\.tone), [.fix, .gray], "30 秒変わらない子機は灰色")
        XCTAssertEqual(s.roverRows[1].silentText, "30秒 受信なし")
        XCTAssertEqual(s.roverMarks.first { $0.roverNo == "R02" }?.tone, .gray, "地図の印も灰色")
        XCTAssertEqual(s.header.grayText, "灰色 1 台")
        XCTAssertNil(s.roverRows[0].silentText)
    }

    func testGrayAdvancesWhileBoardUnreachable() async {
        let f = Field(), clock = ManualClock()
        let s = await makeStore(f, clock: clock)
        f.setDown(true)
        for _ in 0..<29 { clock.advance(1); await s.tick() }
        XCTAssertEqual(s.roverRows.map(\.tone), [.fix, .float], "取れなくても 29 秒ではまだ")
        XCTAssertNotNil(s.header.connectionText)
        XCTAssertTrue(s.header.connectionText!.contains("29秒"), s.header.connectionText!)
        clock.advance(1); await s.tick()
        XCTAssertEqual(s.roverRows.map(\.tone), [.gray, .gray], "iPad が圏外でも古い札を緑のまま見せない")
        f.setDown(false)
        for _ in 0..<3 { clock.advance(1); await s.tick() }
        XCTAssertNil(s.header.connectionText, "つながったら知らせは消える")
    }

    func testNeverReceivedIsGray() async {
        let f = Field(); f.set([Synth.rover("R03", fix: nil)])
        let s = await makeStore(f, clock: ManualClock())
        XCTAssertEqual(s.roverRows.first?.tone, .gray)
        XCTAssertEqual(s.roverRows.first?.silentText, "まだ受信なし")
        XCTAssertTrue(s.roverMarks.isEmpty, "位置の無い子機は地図に出さない")
    }

    func testRunLoopUsesInjectedClock() async {
        let f = Field(), clock = ManualClock(); clock.limit = 12
        let s = await makeStore(f, clock: clock)
        let before = s.boardFetches
        await s.run()                                                       // 12 回眠ったら止まる（本物の時間は待たない）
        XCTAssertEqual(clock.sleeps, 13)
        XCTAssertEqual(s.boardFetches - before, 4, "12 秒で 4 回（t=3,6,9,12）")
    }

    func testRoverRowTextsAndSelection() async {
        let f = Field(); f.set([Synth.rover("R10"), Synth.rover("R02", assigned: 10, done: 3)])
        let s = await makeStore(f, clock: ManualClock())
        XCTAssertEqual(s.roverRows.map(\.roverNo), ["R02", "R10"], "R番号の数の順")
        XCTAssertEqual(s.roverRows[0].progressText, "3 / 10 点済み（残り 7）")
        XCTAssertEqual(s.roverRows[0].correctionText, "NTRIP 1.2秒")
        XCTAssertEqual(s.roverRows[0].batteryText, "電池 77%")
        s.selectRover("R02")
        XCTAssertEqual(s.detail, .rover("R02"))
        XCTAssertEqual(s.roverRows.filter(\.isSelected).map(\.roverNo), ["R02"])
        XCTAssertEqual(MapMarks.colorIndex("R10"), 9)
        // 選んだ子機が外されたら選択を外す
        f.set([Synth.rover("R10")]); (s.clock as! ManualClock).advance(3); await s.tick()
        XCTAssertNil(s.selectedRover); XCTAssertEqual(s.detail, .reviewQueue)
    }
}

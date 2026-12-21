import XCTest
@testable import SurveyCore

final class ObservationBeatTests: XCTestCase {
    func testTicksOncePerSecondThenDoneOnce() {
        var beat = ObservationBeat(requiredSeconds: 10)
        var events: [ObservationBeatEvent] = []
        for tenth in 0...130 {
            if let e = beat.update(fix: true, fixSeconds: Double(tenth) / 10) { events.append(e) }
        }
        XCTAssertEqual(events.filter { if case .tick = $0 { return true } else { return false } }.count, 10)
        XCTAssertEqual(events.first, .tick(second: 0))
        XCTAssertEqual(events.last, .done)
        XCTAssertEqual(events.filter { $0 == .done }.count, 1)
    }

    func testLostWhileCountingThenRestarts() {
        var beat = ObservationBeat(requiredSeconds: 10)
        XCTAssertEqual(beat.update(fix: true, fixSeconds: 0), .tick(second: 0))
        XCTAssertEqual(beat.update(fix: true, fixSeconds: 3.2), .tick(second: 3))
        XCTAssertEqual(beat.update(fix: false, fixSeconds: nil), .lost)
        XCTAssertNil(beat.update(fix: false, fixSeconds: nil), "切れたのは一度だけ知らせる")
        XCTAssertEqual(beat.update(fix: true, fixSeconds: 0), .tick(second: 0), "次の FIX から数え直す")
    }

    func testNoLostAfterDone() {
        var beat = ObservationBeat(requiredSeconds: 5)
        XCTAssertEqual(beat.update(fix: true, fixSeconds: 6), .done)
        XCTAssertNil(beat.update(fix: true, fixSeconds: 7))
        XCTAssertNil(beat.update(fix: false, fixSeconds: nil), "満ちた後の FIX 切れでは鳴らさない")
    }

    func testNoEventWithoutFix() {
        var beat = ObservationBeat(requiredSeconds: 10)
        XCTAssertNil(beat.update(fix: false, fixSeconds: nil))
        XCTAssertNil(beat.update(fix: true, fixSeconds: nil))
    }
}

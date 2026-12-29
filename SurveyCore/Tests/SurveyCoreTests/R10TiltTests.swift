import XCTest
@testable import SurveyCore

final class R10TiltTests: XCTestCase {
    func testOnlyTheTwoFlagsCountAsActive() {
        for status in [0x0, 0x10, 0x1, 0x4, 0x8, 0x20, 0x10000, 0x40000] {
            XCTAssertFalse(R10TiltState.active(status), String(format: "0x%X", status))
        }
        for status in [0x2, 0x12, 0x20000, 0x20010, 0xA0002] {
            XCTAssertTrue(R10TiltState.active(status), String(format: "0x%X", status))
        }
    }

    func testStateFollowsTheFramesBetweenPositions() {
        let watch = R10TiltWatch()
        watch.linked(at: 10)
        XCTAssertEqual(watch.position(at: 10.1), R10Tilt(state: .unknown, link: 1, change: 0), "まだ1つも来ていない")
        var t = 10.1
        func second(_ status: Int...) -> R10Tilt {
            for value in status {
                t += 0.5 / Double(status.count)
                watch.heard(value, at: t)
            }
            t = floor(t) + 1.1
            return watch.position(at: t)
        }
        let off = second(0x0, 0x10, 0x0)
        XCTAssertEqual(off, R10Tilt(state: .off, link: 1, change: 0), "最初の「まだ」からは数えない")
        XCTAssertEqual(off, second(0x10, 0x10))
        XCTAssertEqual(second(0x10, 0x20010, 0x10), R10Tilt(state: .maybe, link: 1, change: 1), "間に一度でも立てば")
        XCTAssertEqual(second(0x10), R10Tilt(state: .off, link: 1, change: 2))
        t += 1
        XCTAssertEqual(watch.position(at: t), R10Tilt(state: .unknown, link: 1, change: 3), "途切れた")
        XCTAssertEqual(second(0x0).state, .off)
        let before = second(0x0)
        watch.linked(at: t)
        let after = second(0x10)
        XCTAssertEqual(after.link, before.link + 1)
        XCTAssertFalse(after.differs(from: before), "効いていないままのつなぎ直し")
        XCTAssertTrue(R10Tilt(state: .maybe, link: 2, change: 1).differs(from: R10Tilt(state: .maybe, link: 1, change: 1)))
    }

    func testHeightDropAddsAntennaUnlessTiltIsUsed() {
        XCTAssertEqual(R10Height.dropMeters(poleMeters: 1.8, poleConfirmed: true, tiltUsed: false), 1.949)
        XCTAssertEqual(R10Height.dropMeters(poleMeters: 1.8, poleConfirmed: true, tiltUsed: true), 0)
        XCTAssertNil(R10Height.dropMeters(poleMeters: 1.8, poleConfirmed: false, tiltUsed: false))
        XCTAssertEqual(R10Height.dropMeters(poleMeters: 1.8, poleConfirmed: true, antennaMeters: 0.150, tiltUsed: false), 1.950)
    }
}

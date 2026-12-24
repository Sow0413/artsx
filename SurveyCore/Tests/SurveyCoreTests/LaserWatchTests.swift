import XCTest
@testable import SurveyCore

final class LaserWatchTests: XCTestCase {
    func testResetWithoutOffDoesNotClaimOff() {
        var watch = LaserWatch()
        let on = ViDocProtocol.lightOn(down: true, trailed: true)!
        watch.noteWritten(on)
        XCTAssertTrue(watch.mightBeOn)
        // 手順を作り直すと plan.lamp は消灯になる。書いた命令は残る。
        XCTAssertEqual(watch.shownLamp(plan: .off), .lower)
        XCTAssertNotEqual(watch.shownLamp(plan: .off), .off)
    }

    func testOffIsShownOnlyAfterTheOffCommandIsWritten() {
        var watch = LaserWatch()
        watch.noteWritten(ViDocProtocol.lightOn(down: false, trailed: true)!)
        XCTAssertEqual(watch.shownLamp(plan: .off), .front)
        watch.noteWritten(ViDocProtocol.lightOff(trailed: true)!)
        XCTAssertFalse(watch.mightBeOn)
        XCTAssertTrue(watch.offWasWritten)
        XCTAssertEqual(watch.shownLamp(plan: .off), .off)
    }

    func testDeviceStatusZeroConfirmsOff() {
        var watch = LaserWatch()
        watch.noteWritten(ViDocProtocol.lightOn(down: true, trailed: false)!)
        watch.noteStatus(0)
        XCTAssertTrue(watch.offWasConfirmed)
        XCTAssertEqual(watch.shownLamp(plan: .off), .off)
    }

    func testNeverLitMayShowOff() {
        let watch = LaserWatch()
        XCTAssertEqual(watch.shownLamp(plan: .off), .off)
    }

    func testRangeAndCorrectionBytesDoNotChangeTheWatch() {
        var watch = LaserWatch()
        watch.noteWritten(Data([0xD3, 0x00, 0x13]))
        watch.noteWritten(ViDocProtocol.range(down: true, speed: .auto, seconds: 5, trailed: true)!)
        XCTAssertFalse(watch.mightBeOn)
        XCTAssertEqual(watch.shownLamp(plan: .off), .off)
    }
}

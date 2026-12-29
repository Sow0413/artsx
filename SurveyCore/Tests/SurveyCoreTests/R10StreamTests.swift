import XCTest
@testable import SurveyCore

final class R10StreamTests: XCTestCase {
    func testTiltFramesAreRecognised() {
        let stream = R10Stream()
        let lines = (0..<100).filter { $0 % 10 != 0 }.flatMap { stream.feed(FakeR10.tick($0, hms: "000000.00", quality: 1, age: "")) }
        XCTAssertEqual(lines, [])
        XCTAssertEqual(stream.tilts, 90)
        XCTAssertEqual(stream.dropped, 0)
    }

    func testSplitNotificationsStillYieldNMEA() {
        for piece in [1, 7, 20, 64, 100, 180, 244] {
            let stream = R10Stream()
            var lines: [String] = []
            let all = FakeR10.tick(0, hms: "012300.00", quality: 1, age: "")
            var at = 0
            while at < all.count {
                let end = min(at + piece, all.count)
                lines += stream.feed(all.subdata(in: at..<end))
                at = end
            }
            XCTAssertTrue(lines.contains { $0.contains("GGA") }, "切れ目=\(piece)")
            XCTAssertEqual(stream.tilts, 1, "切れ目=\(piece)")
        }
    }

    func testBrokenTiltFramesAreDropped() {
        var frame = FakeR10.fmin(1, status: 0x10)
        frame[50] = frame[50] &+ 1
        let stream = R10Stream()
        XCTAssertEqual(stream.feed(frame), [])
        XCTAssertEqual(stream.tilts, 0)
        XCTAssertGreaterThan(stream.dropped, 0)
    }

    func testUnicoreBinaryDoesNotSplitOnInnerDollar() {
        let stream = R10Stream()
        XCTAssertEqual(stream.feed(FakeR10.unicore(3)), [])
        XCTAssertEqual(stream.binaries, 1)
        XCTAssertEqual(stream.dropped, 0)
    }
}

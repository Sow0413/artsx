import XCTest
@testable import SurveyCore

final class R10IdentityTests: XCTestCase {
    func testPairlinkDragonProceeds() {
        XCTAssertNil(R10IdentityGate.notR10(maker: "Pairlink", model: "Dragon-1"))
        XCTAssertNil(R10IdentityGate.notR10(maker: "pairlink", model: nil))
    }

    func testForeignReceiverIsNamed() {
        XCTAssertEqual(R10IdentityGate.notR10(maker: "Minew", model: "ViDoc"), "Minew ViDoc")
        XCTAssertEqual(R10IdentityGate.notR10(maker: "Pairlink", model: "Other"), "Pairlink Other")
    }

    func testUnreadIdentityIsUnreadable() {
        XCTAssertEqual(R10IdentityGate.notR10(maker: nil, model: nil), R10IdentityGate.unreadable)
        XCTAssertEqual(R10IdentityGate.notR10(maker: nil, model: "Dragon-1"), R10IdentityGate.unreadable)
    }

    func testGateReadsMakerThenModelAndWritesNothing() {
        var asked: [R10IdentityGate.Field] = []
        var outcome: String?
        var proceeded = false
        var pending: (() -> Void)?
        let gate = R10IdentityGate(
            later: { _, work in pending = work },
            read: { field in asked.append(field); return true },
            proceed: { proceeded = true },
            refuse: { outcome = $0 }
        )
        gate.start()
        XCTAssertEqual(asked, [.maker])
        gate.got(.maker, "Pairlink")
        XCTAssertEqual(asked, [.maker, .model])
        gate.got(.model, "Dragon-R10")
        XCTAssertTrue(proceeded)
        XCTAssertNil(outcome)
        pending?()
        XCTAssertTrue(proceeded)
    }

    func testTimeoutWithoutIdentityAsksToReconnect() {
        var refused: String?
        var work: (() -> Void)?
        let gate = R10IdentityGate(
            later: { _, later in work = later },
            read: { _ in false },
            proceed: { XCTFail("読めない相手へ進んだ") },
            refuse: { refused = $0 }
        )
        gate.start()
        work?()
        XCTAssertEqual(refused, R10IdentityGate.unreadable)
    }

    func testReconnectGapDoublesUntilTheLimit() {
        var gap = R10ReconnectGap()
        XCTAssertEqual(gap.delay(at: 10), 0)
        gap.closed(at: 10, notified: false)
        XCTAssertEqual(gap.failures, 1)
        XCTAssertEqual(gap.delay(at: 10.2), 1.2, accuracy: 1e-9)
        gap.closed(at: 12, notified: false)
        XCTAssertEqual(gap.failures, 2)
        XCTAssertEqual(gap.delay(at: 12.1), 2.7, accuracy: 1e-9)
        for _ in 0..<8 { gap.closed(at: 20, notified: false) }
        XCTAssertEqual(gap.delay(at: 20), 8, accuracy: 1e-9)
        gap.closed(at: 40, notified: true)
        XCTAssertEqual(gap.failures, 0)
        XCTAssertEqual(gap.delay(at: 40.7), 0, accuracy: 1e-9)
    }

    func testOnlyRTCMMayBeWritten() {
        XCTAssertTrue(R10WritePolicy.permits(Data([0xD3, 0x00, 0x01, 0x00, 0x00, 0x00])))
        XCTAssertFalse(R10WritePolicy.permits(Data("start\r\n".utf8)))
        XCTAssertFalse(R10WritePolicy.permits(Data([0x02, 0x6E, 0x6D, 0x65, 0x61, 0x03])))
        XCTAssertFalse(R10WritePolicy.permits(Data([0x55, 0x04, 0x00, 0x59])))
        XCTAssertFalse(R10WritePolicy.permits(Data()))
    }
}

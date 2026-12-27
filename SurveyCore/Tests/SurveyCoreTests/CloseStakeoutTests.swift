import XCTest
@testable import SurveyCore

final class CloseStakeoutTests: XCTestCase {
    func testGateEntersUnderOneMeterAndLeavesPastOneAndAHalf() {
        XCTAssertFalse(CloseStakeout.engage(false, distanceMeters: 1.0))
        XCTAssertTrue(CloseStakeout.engage(false, distanceMeters: 0.99))
        XCTAssertTrue(CloseStakeout.engage(true, distanceMeters: 1.2))
        XCTAssertTrue(CloseStakeout.engage(true, distanceMeters: 1.5))
        XCTAssertFalse(CloseStakeout.engage(true, distanceMeters: 1.51))
        XCTAssertFalse(CloseStakeout.engage(true, distanceMeters: .nan))
    }

    func testCourseBeatsHeadingAndNorthIsOnlyTheFallback() {
        let moving = CloseStakeout.readout(
            northMeters: 0.30,
            eastMeters: 0,
            heightMeters: -0.30,
            azimuthDegrees: 0,
            distanceMeters: 0.30,
            courseDegrees: 90,
            headingDegrees: 0
        )
        XCTAssertEqual(moving?.forwardText, "前へ 0 cm")
        XCTAssertEqual(moving?.rightText, "左へ 30 cm")
        XCTAssertEqual(moving?.northUp, false)
        XCTAssertEqual(moving?.facingDegrees, 90)

        let stopped = CloseStakeout.readout(
            northMeters: 0.30,
            eastMeters: 0,
            heightMeters: nil,
            azimuthDegrees: 0,
            distanceMeters: 0.30,
            courseDegrees: nil,
            headingDegrees: 0
        )
        XCTAssertEqual(stopped?.forwardText, "前へ 30 cm")
        XCTAssertEqual(stopped?.rightText, "右へ 0 cm")
        XCTAssertEqual(stopped?.northUp, false)

        let plain = CloseStakeout.readout(
            northMeters: 0.30,
            eastMeters: 0.02,
            heightMeters: 0.12,
            azimuthDegrees: 0,
            distanceMeters: 0.30,
            courseDegrees: nil,
            headingDegrees: nil
        )
        XCTAssertEqual(plain?.northUp, true)
        XCTAssertEqual(plain?.facingDegrees, 0)
        XCTAssertEqual(plain?.forwardText, "前へ 30 cm")
        XCTAssertEqual(plain?.deltaXText, "ΔX 30 cm")
        XCTAssertEqual(plain?.deltaYText, "ΔY 2 cm")
        XCTAssertEqual(plain?.rightText, "右へ 2 cm")
        XCTAssertEqual(plain?.deltaZText, "ΔZ 切り 12 cm")
        let body = plain?.bodyLines.joined(separator: " ") ?? ""
        XCTAssertFalse(body.contains("北"))
        XCTAssertFalse(body.contains("南"))
        XCTAssertFalse(body.contains("東"))
        XCTAssertFalse(body.contains("西"))
    }

    func testThirtyCentimetersNorthFacesForward() {
        let here = IPhonePosition.make(
            latitudeDegrees: 34.6,
            longitudeDegrees: 135.8,
            ellipsoidalHeightMeters: 45.2,
            horizontalAccuracyMeters: 1,
            verticalAccuracyMeters: nil,
            timestamp: Date(timeIntervalSince1970: 1_800_000_000),
            courseDegrees: 0
        )
        let target = CoordinateBookEntry(
            name: "丁張",
            latitudeDegrees: 34.6000027,
            longitudeDegrees: 135.8,
            ellipsoidalHeightMeters: 45.5,
            horizontalAccuracyMeters: 0,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: "設計",
            poleHeightApplied: true
        )
        let guide = BasicStakeout.guide(from: here, to: target, zone: 6, currentGroundReady: true)
        XCTAssertNotNil(guide)
        XCTAssertLessThan(guide?.distanceMeters ?? 10, 1)
        let readout = guide.flatMap {
            CloseStakeout.readout(
                northMeters: $0.northMeters,
                eastMeters: $0.eastMeters,
                heightMeters: $0.heightMeters,
                azimuthDegrees: $0.azimuthDegrees,
                distanceMeters: $0.distanceMeters,
                courseDegrees: 0,
                headingDegrees: nil
            )
        }
        XCTAssertEqual(readout?.forwardCentimeters, 30)
        XCTAssertLessThanOrEqual(abs(readout?.rightCentimeters ?? 99), 2)
        XCTAssertEqual(readout?.forwardText.hasPrefix("前へ"), true)
        XCTAssertEqual(readout?.deltaZText, "ΔZ 盛り 30 cm")
        XCTAssertEqual(readout?.northUp, false)
        let body = readout?.bodyLines.joined(separator: " ") ?? ""
        XCTAssertFalse(body.contains("北"))
        XCTAssertFalse(body.contains("東"))
    }

    func testSideStepAndDeltaYUseTheSameCentimeter() {
        let east = CloseStakeout.readout(
            northMeters: 0.30,
            eastMeters: 0.009,
            heightMeters: nil,
            azimuthDegrees: 0,
            distanceMeters: 0.301,
            courseDegrees: 0,
            headingDegrees: nil
        )
        XCTAssertEqual(east?.rightText, "右へ 1 cm")
        XCTAssertEqual(east?.deltaYText, "ΔY 1 cm")
        XCTAssertEqual(east?.rightCentimeters, east?.deltaYCentimeters)
        let west = CloseStakeout.readout(
            northMeters: 0.30,
            eastMeters: -0.009,
            heightMeters: nil,
            azimuthDegrees: 0,
            distanceMeters: 0.301,
            courseDegrees: 0,
            headingDegrees: nil
        )
        XCTAssertEqual(west?.rightText, "左へ 1 cm")
        XCTAssertEqual(west?.deltaYText, "ΔY −1 cm")
        XCTAssertEqual(west?.rightCentimeters, west?.deltaYCentimeters)
    }

    func testDialUsesTheSmallestRingThatHoldsTheOffset() {
        XCTAssertEqual(CloseStakeout.dialMeters(offsetMeters: 0.30), 0.50)
        XCTAssertEqual(CloseStakeout.dialMeters(offsetMeters: 0.04), 0.10)
        XCTAssertEqual(CloseStakeout.dialMeters(offsetMeters: 0.80), 1)
        XCTAssertEqual(CloseStakeout.ringLabel(0.02), "2cm")
        XCTAssertEqual(CloseStakeout.ringLabel(1), "1m")
    }
}

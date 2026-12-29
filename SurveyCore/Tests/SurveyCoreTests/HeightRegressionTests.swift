import XCTest
@testable import SurveyCore

final class HeightRegressionTests: XCTestCase {
    func testUnconfirmedDefaultPoleIsNotSubtracted() {
        let instrument = SiteInstrument(poleMeters: 2, poleHeightConfirmed: false)
        XCTAssertNil(instrument.antennaToGroundMeters)
        XCTAssertNil(instrument.groundMarkMeters(ellipsoidal: 40))

        let setup = SiteDeliverySetup.make(instrument: instrument, localization: nil, zone: 9)
        XCTAssertNil(setup.antennaDropMeters)
        let delivered = InstrumentDelivery.apply(position(height: 40), setup: setup)
        XCTAssertEqual(delivered.ellipsoidalHeightMeters ?? 0, 40, accuracy: 1e-9)
    }

    func testConfirmedTwoMeterPoleIsSubtracted() {
        var instrument = SiteInstrument(poleMeters: 2, poleHeightConfirmed: false)
        instrument.confirmEnteredPole(2)
        XCTAssertTrue(instrument.poleHeightConfirmed)
        XCTAssertEqual(instrument.antennaToGroundMeters ?? 0, 2, accuracy: 1e-12)

        let setup = SiteDeliverySetup.make(instrument: instrument, localization: nil, zone: 9)
        XCTAssertEqual(setup.antennaDropMeters ?? 0, 2, accuracy: 1e-12)
        let delivered = InstrumentDelivery.apply(position(height: 40), setup: setup)
        XCTAssertEqual(delivered.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)
    }

    func testSavingOtherInstrumentFieldsDoesNotConfirmPoleHeight() {
        var instrument = SiteInstrument(poleMeters: 2, poleHeightConfirmed: false)
        instrument.kbmSource = "BM1"
        instrument.cameraKind = "custom"
        instrument.complianceEnabled = true
        XCTAssertFalse(instrument.poleHeightConfirmed)
        XCTAssertNil(instrument.antennaToGroundMeters)

        instrument.confirmEnteredPole(1.8)
        XCTAssertTrue(instrument.poleHeightConfirmed)
        XCTAssertEqual(instrument.poleMeters, 1.8, accuracy: 1e-12)
    }

    func testKBMOrthometricIsNotSubtractedFromEllipsoidalHeight() {
        let difference = CoordinateText.stakeoutDifference(
            currentEllipsoidal: 56.40,
            currentOrthometric: nil,
            designEllipsoidal: nil,
            designOrthometric: 20.00,
            currentGroundReady: true,
            designGroundApplied: true
        )
        XCTAssertNil(difference)
        XCTAssertNil(CoordinateText.cutFill(current: difference, design: 0))

        let guide = BasicStakeout.guide(
            from: position(height: 56.40),
            to: book(ellipsoidal: nil, orthometric: 20, applied: true),
            zone: 6,
            currentGroundReady: true
        )
        XCTAssertNil(guide?.heightMeters)
        XCTAssertTrue(guide?.line.contains("高さは未確認") == true)
    }

    func testMatchingHeightDatumsProduceCutAndFill() {
        let orthometric = CoordinateText.stakeoutDifference(
            currentEllipsoidal: 56.40,
            currentOrthometric: 20.40,
            designEllipsoidal: nil,
            designOrthometric: 20.00,
            currentOrthometricSource: "kbm",
            designOrthometricSource: "kbm",
            currentGroundReady: true,
            designGroundApplied: true
        )
        XCTAssertEqual(orthometric ?? 0, 0.40, accuracy: 1e-9)
        XCTAssertEqual(CoordinateText.cutFill(current: orthometric, design: 0), "切り 0.40 m")

        let ellipsoidal = CoordinateText.stakeoutDifference(
            currentEllipsoidal: 45.20,
            currentOrthometric: nil,
            designEllipsoidal: 50.00,
            designOrthometric: nil,
            currentGroundReady: true,
            designGroundApplied: true
        )
        XCTAssertEqual(ellipsoidal ?? 0, -4.80, accuracy: 1e-9)
        XCTAssertEqual(CoordinateText.cutFill(current: ellipsoidal, design: 0), "盛り 4.80 m")

        let guide = BasicStakeout.guide(
            from: position(height: 38),
            to: book(ellipsoidal: 38, orthometric: 37.59, applied: true),
            zone: 6,
            currentOrthometric: 37.59,
            designOrthometric: 37.59,
            currentOrthometricSource: "kbm",
            designOrthometricSource: "kbm",
            currentGroundReady: true
        )
        XCTAssertEqual(guide?.heightMeters ?? 1, 0, accuracy: 1e-9)
    }

    func testCSVKeepsOrthometricHeightBesideEllipsoidalHeight() {
        let entry = book(ellipsoidal: 38, orthometric: 37.59)
        let parsed = CoordinateExchange.parse(
            data: Data(CoordinateDelivery.csv([entry], zone: 6).utf8),
            filename: "座標一覧.csv",
            zone: 6
        )
        XCTAssertEqual(parsed.first?.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-6)
        XCTAssertEqual(parsed.first?.orthometricHeightMeters ?? 0, 37.59, accuracy: 1e-6)
    }

    func testUnmarkedBookPointDoesNotShowCutOrFill() throws {
        let unmarked = book(ellipsoidal: 38, orthometric: 37.59, applied: nil)
        let guide = BasicStakeout.guide(
            from: position(height: 38),
            to: unmarked,
            zone: 6,
            currentGroundReady: true
        )
        XCTAssertNil(guide?.heightMeters)
        XCTAssertTrue(guide?.line.contains("高さは未確認") == true)

        let json = try JSONEncoder().encode(unmarked)
        let decoded = try JSONDecoder().decode(CoordinateBookEntry.self, from: json)
        XCTAssertNil(decoded.poleHeightApplied)

        let legacy = #"{"name":"OLD","latitudeDegrees":34.68,"longitudeDegrees":135.8,"horizontalAccuracyMeters":0.02,"fixDurationSeconds":0,"recordedAt":0}"#
        let old = try JSONDecoder().decode(CoordinateBookEntry.self, from: Data(legacy.utf8))
        XCTAssertNil(old.poleHeightApplied)

        var marked = book(ellipsoidal: 38, orthometric: nil, applied: true)
        let csv = CoordinateExchange.parse(
            data: Data(CoordinateDelivery.csv([marked], zone: 6).utf8),
            filename: "座標一覧.csv",
            zone: 6
        )
        XCTAssertEqual(csv.first?.poleHeightApplied, true)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        marked.poleHeightApplied = true
        try CoordinateBookStore.upsert([marked], projectDirectory: root)
        XCTAssertEqual(CoordinateBookStore.entries(projectDirectory: root).first?.poleHeightApplied, true)
    }

    func testUnconfirmedPoleHidesStakeoutCutAndFill() {
        let instrument = SiteInstrument(poleMeters: 2, poleHeightConfirmed: false)
        XCTAssertNil(instrument.antennaToGroundMeters)
        let difference = CoordinateText.stakeoutDifference(
            currentEllipsoidal: 40,
            currentOrthometric: nil,
            designEllipsoidal: 38,
            designOrthometric: nil,
            currentGroundReady: instrument.antennaToGroundMeters != nil,
            designGroundApplied: true
        )
        XCTAssertNil(difference)

        var laser = SiteInstrument(antennaMethod: "laser", laserMeters: 1.5, poleHeightConfirmed: false)
        XCTAssertEqual(laser.antennaToGroundMeters ?? 0, 0.1877 + 1.5, accuracy: 1e-9)
        let laserDifference = CoordinateText.stakeoutDifference(
            currentEllipsoidal: 38.3,
            currentOrthometric: nil,
            designEllipsoidal: 38,
            designOrthometric: nil,
            currentGroundReady: laser.antennaToGroundMeters != nil,
            designGroundApplied: true
        )
        XCTAssertEqual(laserDifference ?? 0, 0.3, accuracy: 1e-9)
        laser.laserMeters = nil
        XCTAssertNil(laser.antennaToGroundMeters)
    }

    func testKBMAndGeoidOrthometricAreNotSubtracted() {
        let mixed = CoordinateText.stakeoutDifference(
            currentEllipsoidal: nil,
            currentOrthometric: 20.40,
            designEllipsoidal: nil,
            designOrthometric: 20.00,
            currentOrthometricSource: "kbm",
            designOrthometricSource: "geoid",
            currentGroundReady: true,
            designGroundApplied: true
        )
        XCTAssertNil(mixed)

        let ellipsoidalWins = CoordinateText.stakeoutDifference(
            currentEllipsoidal: 56.40,
            currentOrthometric: 20.40,
            designEllipsoidal: 56.10,
            designOrthometric: 19.00,
            currentOrthometricSource: "kbm",
            designOrthometricSource: "geoid",
            currentGroundReady: true,
            designGroundApplied: true
        )
        XCTAssertEqual(ellipsoidalWins ?? 0, 0.30, accuracy: 1e-9)
    }

    func testConfirmedRecordMarksPoleHeightApplied() {
        let observation = FieldObservation(
            name: "T1",
            workID: "boundary",
            captured: position(height: 40),
            condition: ObservationCondition.snapshot(
                position: position(height: 40),
                stage: .rtk,
                durationSeconds: 10,
                epochCount: 10
            )
        )
        let unconfirmed = SiteDeliverySetup.make(
            instrument: SiteInstrument(poleMeters: 2, poleHeightConfirmed: false),
            localization: nil,
            zone: 6
        )
        XCTAssertEqual(CoordinateBookIndex.entry(from: observation, setup: unconfirmed).poleHeightApplied, false)

        var confirmed = SiteInstrument(poleMeters: 2, poleHeightConfirmed: false)
        confirmed.confirmEnteredPole(2)
        let setup = SiteDeliverySetup.make(instrument: confirmed, localization: nil, zone: 6)
        let entry = CoordinateBookIndex.entry(from: observation, setup: setup)
        XCTAssertEqual(entry.poleHeightApplied, true)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)
    }

    func testPreviousHeightConfirmedFlagIsNotRead() throws {
        let json = #"{"poleMeters":2,"heightConfirmed":true,"antennaMethod":"pole"}"#
        let instrument = try JSONDecoder().decode(SiteInstrument.self, from: Data(json.utf8))
        XCTAssertFalse(instrument.poleHeightConfirmed)
        XCTAssertNil(instrument.antennaToGroundMeters)
        XCTAssertEqual(instrument.poleMeters, 2, accuracy: 1e-12)

        var confirmed = instrument
        confirmed.confirmEnteredPole(2)
        let saved = try JSONEncoder().encode(confirmed)
        let text = String(decoding: saved, as: UTF8.self)
        XCTAssertTrue(text.contains("poleHeightConfirmed"))
        XCTAssertFalse(text.contains("\"heightConfirmed\""))
        let again = try JSONDecoder().decode(SiteInstrument.self, from: saved)
        XCTAssertTrue(again.poleHeightConfirmed)
    }

    func testLegacyGroundHeightTwoMetersKeepsAntennaHeight() {
        let entry = legacyEntry(antenna: 40, ground: 38)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 40, accuracy: 1e-9)
        XCTAssertNil(entry.poleHeightApplied)
        let guide = BasicStakeout.guide(
            from: position(height: 40),
            to: entry,
            zone: 6,
            currentGroundReady: true
        )
        XCTAssertNil(guide?.heightMeters)
        XCTAssertTrue(guide?.line.contains("高さは未確認") == true)
    }

    func testLegacyGroundHeightOtherThanTwoMetersIsKept() {
        let entry = legacyEntry(antenna: 40, ground: 38.4)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 38.4, accuracy: 1e-9)
        XCTAssertEqual(entry.poleHeightApplied, true)
    }

    func testConfirmedGroundHeightMarkUsesTheStoredGround() {
        var condition = ObservationCondition.snapshot(
            position: position(height: 40),
            stage: .rtk,
            durationSeconds: 10,
            epochCount: 10
        )
        condition.groundHeightMeters = 38
        condition.groundHeightConfirmed = true
        let observation = FieldObservation(
            name: "NEW",
            workID: "boundary",
            captured: position(height: 40),
            condition: condition
        )
        let setup = SiteDeliverySetup(antennaHeightMeters: 1.5, zone: 6)
        let entry = CoordinateBookIndex.entry(from: observation, setup: setup)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)
        XCTAssertEqual(entry.poleHeightApplied, true)
    }

    private func legacyEntry(antenna: Double, ground: Double) -> CoordinateBookEntry {
        var condition = ObservationCondition.snapshot(
            position: position(height: antenna),
            stage: .rtk,
            durationSeconds: 10,
            epochCount: 10
        )
        condition.groundHeightMeters = ground
        let observation = FieldObservation(
            name: "OLD",
            workID: "boundary",
            captured: position(height: antenna),
            condition: condition
        )
        let setup = SiteDeliverySetup.make(
            instrument: SiteInstrument(poleMeters: 2, poleHeightConfirmed: false),
            localization: nil,
            zone: 6
        )
        return CoordinateBookIndex.entry(from: observation, setup: setup)
    }

    private func position(height: Double) -> GeodeticPosition {
        GeodeticPosition(
            latitudeDegrees: 34.68,
            longitudeDegrees: 135.80,
            ellipsoidalHeightMeters: height,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            stage: .rtk,
            fixQuality: .rtkFix,
            receiver: .rtk
        )
    }

    private func book(ellipsoidal: Double?, orthometric: Double?, applied: Bool? = nil) -> CoordinateBookEntry {
        CoordinateBookEntry(
            name: "KBM1",
            latitudeDegrees: 34.68,
            longitudeDegrees: 135.80,
            ellipsoidalHeightMeters: ellipsoidal,
            orthometricHeightMeters: orthometric,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            satelliteCount: 12,
            fixDurationSeconds: 12,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            poleHeightApplied: applied
        )
    }
}

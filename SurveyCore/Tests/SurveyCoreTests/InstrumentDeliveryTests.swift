import XCTest
@testable import SurveyCore

final class InstrumentDeliveryTests: XCTestCase {
    func testZeroAndUnsetAntennaKeepTheCapturedHeight() {
        let observation = observation(height: 40, receiverLabel: "RWS.DC03")
        let plain = CoordinateBookIndex.entry(from: observation, kind: "基準点")
        XCTAssertEqual(plain.ellipsoidalHeightMeters ?? 0, 40, accuracy: 1e-9)
        XCTAssertNil(plain.orthometricHeightMeters)

        let zero = SiteDeliverySetup(antennaHeightMeters: 0, zone: 9)
        let kept = CoordinateBookIndex.entry(from: observation, kind: "基準点", setup: zero)
        XCTAssertEqual(kept.ellipsoidalHeightMeters ?? 0, 40, accuracy: 1e-9)
        XCTAssertEqual(kept.latitudeDegrees, observation.captured.latitudeDegrees, accuracy: 1e-12)

        let missing = SiteDeliverySetup(antennaHeightMeters: nil, zone: 9)
        XCTAssertEqual(
            CoordinateBookIndex.entry(from: observation, setup: missing).ellipsoidalHeightMeters ?? 0,
            40,
            accuracy: 1e-9
        )
    }

    func testPositivePoleHeightIsSubtractedOnceOnBookAndExport() {
        let observation = observation(height: 40, receiverLabel: ReceiverCatalog.viDoc.name)
        let setup = SiteDeliverySetup(antennaHeightMeters: 2, zone: 9)
        let entry = CoordinateBookIndex.entry(from: observation, kind: "基準点", setup: setup)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)

        let csv = CoordinateDelivery.csv([entry], zone: 9)
        let sima = CoordinateDelivery.sima([entry], zone: 9)
        XCTAssertTrue(csv.contains("38.000"), csv)
        XCTAssertTrue(sima.contains("38.000"), sima)
        XCTAssertFalse(csv.contains("40.000"), csv)
    }

    func testRecordedGroundHeightWinsAfterThePoleChanges() {
        var condition = ObservationCondition.snapshot(
            position: position(height: 40),
            stage: .rtk,
            durationSeconds: 10,
            epochCount: 10
        )
        condition.groundHeightMeters = 38
        condition.groundHeightConfirmed = true
        condition.antennaMethod = "ポール高"
        let observation = FieldObservation(
            name: "T1",
            workID: "boundary",
            captured: position(height: 40),
            condition: condition
        )
        let later = SiteDeliverySetup(antennaHeightMeters: 1.5, zone: 9)
        let entry = CoordinateBookIndex.entry(from: observation, setup: later)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)
    }

    func testKBMAppliesOnlyWhenAcceptedAndCanBeCleared() {
        let first = Date(timeIntervalSince1970: 10)
        let second = Date(timeIntervalSince1970: 40)
        var instrument = SiteInstrument(poleMeters: 2, poleHeightConfirmed: true)
        instrument.kbmFirstN = 0.40
        instrument.kbmFirstAt = first
        instrument.kbmSecondN = 0.42
        instrument.kbmSecondAt = second
        let active = SiteDeliverySetup.make(instrument: instrument, localization: nil, zone: 9)
        XCTAssertEqual(active.kbmN ?? 0, 0.41, accuracy: 1e-9)

        let observation = observation(height: 40, receiverLabel: "RWS")
        let entry = CoordinateBookIndex.entry(from: observation, setup: active)
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)
        XCTAssertEqual(entry.orthometricHeightMeters ?? 0, 37.59, accuracy: 1e-9)
        let csv = CoordinateDelivery.csv([entry], zone: 9)
        XCTAssertTrue(csv.contains("37.590"), csv)

        instrument.kbmSecondN = 0.50
        let rejected = SiteDeliverySetup.make(instrument: instrument, localization: nil, zone: 9)
        XCTAssertNil(rejected.kbmN)
        let plain = CoordinateBookIndex.entry(from: observation, setup: rejected)
        XCTAssertNil(plain.orthometricHeightMeters)
        XCTAssertEqual(plain.ellipsoidalHeightMeters ?? 0, 38, accuracy: 1e-9)

        instrument.kbmFirstN = nil
        instrument.kbmSecondN = nil
        instrument.kbmFirstAt = nil
        instrument.kbmSecondAt = nil
        XCTAssertNil(SiteDeliverySetup.make(instrument: instrument, localization: nil, zone: 9).kbmN)

        instrument.kbmFirstN = 0.10
        instrument.kbmFirstAt = first
        instrument.kbmSecondN = 0.11
        instrument.kbmSecondAt = second
        let again = SiteDeliverySetup.make(instrument: instrument, localization: nil, zone: 9)
        let reapplied = CoordinateBookIndex.entry(from: observation, setup: again)
        XCTAssertEqual(reapplied.orthometricHeightMeters ?? 0, 37.895, accuracy: 1e-9)
    }

    func testLocalizationMovesTheBookAndStakeoutOnce() throws {
        let fit = try XCTUnwrap(SiteLocalize.fit([
            (source: PlanarPoint(x: 0, y: 0), target: PlanarPoint(x: 10, y: 20)),
            (source: PlanarPoint(x: 100, y: 0), target: PlanarPoint(x: 110, y: 20)),
            (source: PlanarPoint(x: 0, y: 100), target: PlanarPoint(x: 10, y: 120)),
            (source: PlanarPoint(x: 40, y: 60), target: PlanarPoint(x: 50, y: 80))
        ]))
        let setup = SiteDeliverySetup(localization: fit.transform, zone: 9)
        let observation = observation(height: 40, latitude: 35.68, longitude: 139.76, receiverLabel: "その他（標準NMEA）")
        let entry = CoordinateBookIndex.entry(from: observation, setup: setup)
        XCTAssertNotEqual(entry.latitudeDegrees, observation.captured.latitudeDegrees, accuracy: 1e-8)

        let saved = CoordinateBookIndex.collect(book: [entry], observations: [observation], known: [], setup: setup)
        XCTAssertEqual(saved.first?.latitudeDegrees ?? 0, entry.latitudeDegrees, accuracy: 1e-12)
        XCTAssertEqual(saved.first?.longitudeDegrees ?? 0, entry.longitudeDegrees, accuracy: 1e-12)

        let live = InstrumentDelivery.apply(observation.captured, setup: setup)
        let guide = try XCTUnwrap(BasicStakeout.guide(from: live, to: entry, zone: 9))
        XCTAssertEqual(guide.distanceMeters, 0, accuracy: 0.02)

        let disabled = CoordinateBookIndex.entry(from: observation, setup: SiteDeliverySetup(zone: 9))
        XCTAssertEqual(disabled.latitudeDegrees, observation.captured.latitudeDegrees, accuracy: 1e-12)
    }

    func testCombinedCorrectionsKeepOneOrderAndDoNotStackAntenna() {
        var condition = ObservationCondition.snapshot(
            position: position(height: 50),
            stage: .rtk,
            durationSeconds: 12,
            epochCount: 12
        )
        condition.groundHeightMeters = 48
        condition.groundHeightConfirmed = true
        let observation = FieldObservation(
            name: "T8",
            workID: "boundary",
            captured: position(height: 50),
            condition: condition
        )
        let setup = SiteDeliverySetup(antennaHeightMeters: 2, kbmN: 0.25, localization: nil, zone: 9)
        let once = CoordinateBookIndex.entry(from: observation, setup: setup)
        XCTAssertEqual(once.ellipsoidalHeightMeters ?? 0, 48, accuracy: 1e-9)
        XCTAssertEqual(once.orthometricHeightMeters ?? 0, 47.75, accuracy: 1e-9)

        let collected = CoordinateBookIndex.collect(book: [once], observations: [observation], known: [], setup: setup)
        XCTAssertEqual(collected.first?.ellipsoidalHeightMeters ?? 0, 48, accuracy: 1e-9)
        XCTAssertEqual(collected.first?.orthometricHeightMeters ?? 0, 47.75, accuracy: 1e-9)

        let live = InstrumentDelivery.apply(position(height: 50), setup: setup)
        let guide = BasicStakeout.guide(
            from: live,
            to: CoordinateBookEntry(
                name: "T8",
                latitudeDegrees: live.latitudeDegrees,
                longitudeDegrees: live.longitudeDegrees,
                ellipsoidalHeightMeters: once.ellipsoidalHeightMeters,
                orthometricHeightMeters: once.orthometricHeightMeters,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                satelliteCount: 12,
                fixDurationSeconds: 12,
                recordedAt: Date(timeIntervalSince1970: 0),
                poleHeightApplied: true
            ),
            zone: 9,
            currentGroundReady: true
        )
        XCTAssertEqual(guide?.heightMeters ?? 1, 0, accuracy: 1e-9)
    }

    func testLegacyObservationWithoutSetupFieldsStaysUnchanged() {
        let observation = FieldObservation(
            name: "OLD",
            workID: "preview",
            captured: position(height: 12.4),
            condition: nil
        )
        let entry = CoordinateBookIndex.entry(from: observation, kind: "下見")
        XCTAssertEqual(entry.ellipsoidalHeightMeters ?? 0, 12.4, accuracy: 1e-12)
        XCTAssertNil(entry.orthometricHeightMeters)
        XCTAssertEqual(entry.latitudeDegrees, 35, accuracy: 1e-12)
    }

    func testEdgeValuesDoNotInventAHeight() {
        let missing = observation(height: nil, receiverLabel: "ViDoc")
        let setup = SiteDeliverySetup(antennaHeightMeters: 2, kbmN: 0.2, zone: 9)
        let entry = CoordinateBookIndex.entry(from: missing, setup: setup)
        XCTAssertNil(entry.ellipsoidalHeightMeters)
        XCTAssertNil(entry.orthometricHeightMeters)

        let negative = SiteDeliverySetup(antennaHeightMeters: -1, kbmN: .nan, zone: 9)
        XCTAssertNil(negative.antennaDropMeters)
        XCTAssertNil(negative.acceptedKBM)
        let raw = CoordinateBookIndex.entry(from: observation(height: 40, receiverLabel: "ViDoc"), setup: negative)
        XCTAssertEqual(raw.ellipsoidalHeightMeters ?? 0, 40, accuracy: 1e-9)
        XCTAssertNil(raw.orthometricHeightMeters)
    }

    func testLaserButtonsStayHiddenAndDC03KeepsItsName() {
        XCTAssertFalse(InstrumentDelivery.showsLaserControlButtons)
        XCTAssertEqual(ReceiverCatalog.bundledModels.first { $0.id == "drogger-rws-dc03" }?.name, "RWS.DC03")
        XCTAssertFalse(ReceiverCatalog.viDoc.profile.capabilities.contains(.laser) && InstrumentDelivery.showsLaserControlButtons)
        XCTAssertFalse(ReceiverProfile.droggerBLE.capabilities.contains(.laser))
        XCTAssertFalse(ReceiverProfile.genericNMEA.capabilities.contains(.laser))
    }

    private func observation(
        height: Double?,
        latitude: Double = 35,
        longitude: Double = 139,
        receiverLabel: String
    ) -> FieldObservation {
        var captured = position(height: height, latitude: latitude, longitude: longitude)
        captured.correctionSource = receiverLabel
        return FieldObservation(
            name: "T1",
            workID: "boundary",
            captured: captured,
            condition: ObservationCondition.snapshot(
                position: captured,
                stage: .rtk,
                durationSeconds: 10,
                epochCount: 10
            )
        )
    }

    private func position(
        height: Double?,
        latitude: Double = 35,
        longitude: Double = 139
    ) -> GeodeticPosition {
        GeodeticPosition(
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            ellipsoidalHeightMeters: height,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            stage: .rtk,
            fixQuality: .rtkFix,
            receiver: .rtk
        )
    }
}

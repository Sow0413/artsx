import XCTest
@testable import SurveyCore

final class BubbleLevelTests: XCTestCase {
    func testTiltNeverBlocksRecording() {
        XCTAssertTrue(PrecisionGate.tiltAllowsStart(degrees: 0.6))
        XCTAssertTrue(PrecisionGate.tiltAllowsStart(degrees: 5))
        XCTAssertTrue(PrecisionGate.tiltAllowsStart(degrees: 15))
        XCTAssertTrue(PrecisionGate.tiltAllowsStart(degrees: nil))
    }

    func testMeanAndMaxStayEmptyWithoutReceiverTilt() {
        XCTAssertNil(BubbleLevel.stats([]))
        let samples = [
            BubbleLevel.Sample(at: 10, degrees: 0.4),
            BubbleLevel.Sample(at: 11, degrees: 1.2),
            BubbleLevel.Sample(at: 12, degrees: 0.8)
        ]
        let stats = BubbleLevel.stats(samples, from: 10.5)
        XCTAssertEqual(stats?.mean ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(stats?.maximum ?? 0, 1.2, accuracy: 1e-9)
    }

    func testBubbleCentersNearOneDegreeAndIgnoresPhoneSensor() {
        XCTAssertFalse(BubbleLevel.usesPhoneSensor)
        XCTAssertTrue(BubbleLevel.isCentered(pitchDegrees: 0.4, rollDegrees: 0.3))
        XCTAssertFalse(BubbleLevel.isCentered(pitchDegrees: 1.2, rollDegrees: 0))
        XCTAssertFalse(BubbleLevel.isCentered(pitchDegrees: nil, rollDegrees: nil))
        XCTAssertEqual(BubbleLevel.offsetCentimeters(tiltDegrees: 1) , 2.53, accuracy: 0.05)
    }

    func testReceiverCompensationIsNotAppliedTwice() {
        XCTAssertFalse(TiltCompensation.appAppliesCorrection(receiverCompensates: true))
        XCTAssertFalse(TiltCompensation.appAppliesCorrection(receiverCompensates: false))
        XCTAssertEqual(
            TiltCompensation.correctedHeight(ellipsoidal: 40, tiltDegrees: 8, receiverCompensates: true),
            40,
            accuracy: 1e-12
        )
    }

    func testPoleHeightUnsetCatalogFillAndViDocProvisional() {
        XCTAssertEqual(
            AntennaHeightGuide.state(modelID: "drogger-rws-dc03", poleMeters: 2, heightConfirmed: false),
            .unset
        )
        XCTAssertEqual(
            AntennaHeightGuide.state(modelID: "generic-nmea", poleMeters: 1.8, heightConfirmed: true),
            .set(meters: 1.8)
        )
        XCTAssertEqual(
            AntennaHeightGuide.state(modelID: "catalog-demo", poleMeters: 2, heightConfirmed: false, catalogMeters: 0.084),
            .set(meters: 0.084)
        )
        XCTAssertEqual(
            AntennaHeightGuide.state(modelID: "vidoc", poleMeters: 2, heightConfirmed: false),
            .provisional(meters: 0.150)
        )
        XCTAssertEqual(AntennaHeightGuide.provisionalLabel, "確認中")
        XCTAssertNil(AntennaHeightGuide.catalogMeters(modelID: "vidoc"))
        XCTAssertEqual(ReceiverCatalog.bundledModels.first { $0.id == "drogger-rws-dc03" }?.name, "RWS.DC03")
        XCTAssertTrue(AntennaHeightGuide.needsAttention(.unset))
        XCTAssertTrue(AntennaHeightGuide.needsAttention(.provisional(meters: 0.150)))
        XCTAssertFalse(AntennaHeightGuide.needsAttention(.set(meters: 2)))
    }

    func testOldInstrumentWithoutConfirmFlagDoesNotTreatPoleAsEntered() throws {
        let json = #"{"complianceEnabled":false,"cameraKind":"spcPlus","cameraX":0.022,"cameraY":0.056,"cameraZ":0.017,"antennaMethod":"pole","poleMeters":2,"kbmSource":"","kbmVersion":"","kbmDate":""}"#
        let instrument = try JSONDecoder().decode(SiteInstrument.self, from: Data(json.utf8))
        XCTAssertFalse(instrument.poleHeightConfirmed)
        XCTAssertEqual(instrument.poleMeters, 2, accuracy: 1e-12)
        XCTAssertNil(instrument.antennaToGroundMeters)
    }

    func testIPhoneIsPortraitOnlyAndIPadKeepsLandscape() throws {
        let root = repoRoot()
        let plist = try String(contentsOf: root.appendingPathComponent("SurveyApp/Info.plist"), encoding: .utf8)
        let phone = try section(plist, key: "UISupportedInterfaceOrientations")
        XCTAssertTrue(phone.contains("UIInterfaceOrientationPortrait"))
        XCTAssertFalse(phone.contains("Landscape"))
        let pad = try section(plist, key: "UISupportedInterfaceOrientations~ipad")
        XCTAssertTrue(pad.contains("UIInterfaceOrientationPortrait"))
        XCTAssertTrue(pad.contains("UIInterfaceOrientationLandscapeLeft"))
        XCTAssertTrue(pad.contains("UIInterfaceOrientationLandscapeRight"))
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(project.contains("UISupportedInterfaceOrientations: UIInterfaceOrientationPortrait"))
        XCTAssertTrue(project.contains("UIInterfaceOrientationLandscapeLeft"))
    }

    private func repoRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("project.yml").path) {
                return url
            }
            url.deleteLastPathComponent()
        }
        return url
    }

    private func section(_ plist: String, key: String) throws -> String {
        guard let start = plist.range(of: "<key>\(key)</key>") else {
            throw NSError(domain: "plist", code: 1)
        }
        let rest = plist[start.upperBound...]
        guard let end = rest.range(of: "</array>") else {
            throw NSError(domain: "plist", code: 2)
        }
        return String(rest[..<end.lowerBound])
    }
}

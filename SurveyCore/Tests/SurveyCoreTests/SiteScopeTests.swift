import XCTest
@testable import SurveyCore

final class SiteScopeTests: XCTestCase {
    private func point(_ name: String, _ project: String?, _ seconds: TimeInterval) -> FieldObservation {
        FieldObservation(
            name: name,
            workID: "preview",
            captured: GeodeticPosition(
                latitudeDegrees: 35.6,
                longitudeDegrees: 139.7,
                ellipsoidalHeightMeters: 40,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                timestamp: Date(timeIntervalSince1970: 1_800_000_000 + seconds),
                stage: .rtk,
                fixQuality: .rtkFix,
                receiver: .rtk
            ),
            projectName: project
        )
    }

    func testProjectNameSurvivesSavingAndOldRecordsStillRead() throws {
        let saved = point("T1", "北工区", 0)
        let data = try JSONEncoder().encode(saved)
        XCTAssertEqual(try JSONDecoder().decode(FieldObservation.self, from: data).projectName, "北工区")

        var old = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        old.removeValue(forKey: "projectName")
        let legacy = try JSONDecoder().decode(FieldObservation.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(legacy.projectName)
        XCTAssertEqual(legacy.name, "T1")
    }

    func testStagedShowsOnlyTheOpenSiteAndKeepsUnmarkedOldRecords() {
        let all = [point("A1", "北工区", 0), point("B1", "南工区", 1), point("X1", nil, 2), point("A2", "北工区", 3)]
        let north = SiteScope.staged(all, project: "北工区", booked: [], dismissed: [])
        XCTAssertEqual(north.map(\.name), ["A1", "X1", "A2"])
        let south = SiteScope.staged(all, project: "南工区", booked: [], dismissed: [])
        XCTAssertEqual(south.map(\.name), ["B1", "X1"])
    }

    func testUnmarkedOldRecordsShowOnlyNearTheSite() {
        var far = point("N1", nil, 0)
        far.captured.latitudeDegrees = 34.6                     // 約110km 離れた別の現場
        let close = point("N2", nil, 1)
        let anchors = [(latitude: 35.601, longitude: 139.701)]
        let staged = SiteScope.staged([far, close], project: "北工区", booked: [], dismissed: [], anchors: anchors)
        XCTAssertEqual(staged.map(\.name), ["N2"])
        XCTAssertEqual(SiteScope.staged([far, close], project: "北工区", booked: [], dismissed: []).count, 2, "台帳が空なら分からないので出す")
    }

    func testStagedLeavesOutBookedDismissedAndOlderRetakes() {
        let first = point("A1", "北工区", 0)
        let retake = point("A1", "北工区", 10)
        let dismissed = point("A2", "北工区", 20)
        let booked = point("A3", "北工区", 30)
        let staged = SiteScope.staged([first, retake, dismissed, booked], project: "北工区", booked: ["A3"], dismissed: [dismissed.id])
        XCTAssertEqual(staged.map(\.id), [retake.id])
    }

    func testStagedHasNoEightyPointCeiling() {
        let many = (0..<250).map { point("P\($0)", "北工区", TimeInterval($0)) }
        XCTAssertEqual(SiteScope.staged(many, project: "北工区", booked: [], dismissed: []).count, 250)
    }

    func testFileAndFolderNamesCarrySiteDateAndZone() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)     // 2027-01-15 UTC
        let name = SiteScope.exportFileName(project: "北/工区", date: date, zone: 6, base: "座標.sima", timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertEqual(name, "北_工区_20270115_6系_座標.sima")
        XCTAssertEqual(SiteScope.safeName(nil), "現場なし")
        XCTAssertEqual(SiteScope.safeName("  "), "現場なし")
        XCTAssertEqual(SiteScope.safeName("../a"), "_._a")
        let documents = URL(fileURLWithPath: "/tmp/docs", isDirectory: true)
        XCTAssertEqual(SiteScope.rawFolder(documents: documents, project: "北工区").path, "/tmp/docs/raw/北工区")
    }

    func testRawFilesPairSidecarsWithTheirUBXOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for file in ["T1_a.ubx", "T1_a.json", "T2_b.ubx", "orphan.json", "note.txt"] {
            try Data([1]).write(to: folder.appendingPathComponent(file))
        }
        let found = SiteScope.rawFiles(in: folder)
        XCTAssertEqual(found.ubx.map(\.lastPathComponent), ["T1_a.ubx", "T2_b.ubx"])
        XCTAssertEqual(found.sidecars.map(\.lastPathComponent), ["T1_a.json"])
    }

    func testWarningOnlyWhenSomethingIsLeftOut() {
        XCTAssertNil(SiteScope.stagedWarning(0))
        XCTAssertTrue(SiteScope.stagedWarning(3)!.contains("3 件"))
    }
}

final class RecordSetupTests: XCTestCase {
    func testUnsavedInstrumentWarnsThatThePoleIsStillTheDefault() {
        let line = RecordSetup.line(site: "北工区", zone: 6, receiver: .rtk, instrumentSaved: false, instrument: SiteInstrument())
        XCTAssertTrue(line.caution)
        XCTAssertTrue(line.text.contains("北工区"))
        XCTAssertTrue(line.text.contains("第VI系"))
        XCTAssertTrue(line.text.contains("2.000"))
        XCTAssertTrue(line.text.contains("まだ"))
    }

    func testSavedLaserIsCalm() {
        var instrument = SiteInstrument()
        instrument.antennaMethod = "laser"
        let line = RecordSetup.line(site: "北工区", zone: 7, receiver: .rtk, instrumentSaved: true, instrument: instrument)
        XCTAssertFalse(line.caution)
        XCTAssertEqual(line.text, "北工区・第VII系・RTK・高さ: 下レーザー（記録のたびに測る）")
    }

    func testNoSiteOrPhoneReceiverIsACaution() {
        XCTAssertTrue(RecordSetup.line(site: nil, zone: nil, receiver: .rtk, instrumentSaved: true, instrument: SiteInstrument()).caution)
        XCTAssertTrue(RecordSetup.line(site: "a", zone: 6, receiver: .iphoneGPS, instrumentSaved: true, instrument: SiteInstrument()).caution)
    }
}

import XCTest
@testable import SurveyCore

final class FullBackupTests: XCTestCase {
    private func observation(_ name: String, _ project: String?) -> FieldObservation {
        FieldObservation(
            name: name,
            workID: "preview",
            captured: GeodeticPosition(
                latitudeDegrees: 35.1,
                longitudeDegrees: 136.9,
                ellipsoidalHeightMeters: 50,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                timestamp: Date(timeIntervalSince1970: 1_800_000_000),
                stage: .rtk,
                fixQuality: .rtkFix,
                receiver: .rtk
            ),
            projectName: project
        )
    }

    func testEverythingGoesIntoANewFolderWithAManifestThatChecks() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("projects", isDirectory: true)
        let documents = base.appendingPathComponent("docs", isDirectory: true)
        let out = base.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let project = try ProjectStore.create(name: "現場A", at: root)
        var instrument = SiteInstrument()
        instrument.poleMeters = 1.8
        try ProjectStore.saveInstrument(instrument, projectName: project.name, at: root)
        let raw = SiteScope.rawFolder(documents: documents, project: "現場A")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        try Data([0xB5, 0x62, 1, 2]).write(to: raw.appendingPathComponent("T1_x.ubx"))
        try Data("{}".utf8).write(to: raw.appendingPathComponent("T1_x.json"))
        let other = SiteScope.rawFolder(documents: documents, project: "現場B")   // 現場を消した後の生データも控える
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data([9]).write(to: other.appendingPathComponent("Z_x.ubx"))

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let observations = [observation("T1", "現場A"), observation("X1", nil)]
        let first = try FullBackup.write(projectsRoot: root, observations: observations, documents: documents, into: out, date: date)
        let second = try FullBackup.write(projectsRoot: root, observations: observations, documents: documents, into: out, date: date)
        XCTAssertNotEqual(first.folder, second.folder, "前の控えを上書きした")
        XCTAssertEqual(first.observations, 2)
        XCTAssertEqual(first.rawFiles, 2)
        XCTAssertEqual(FullBackup.verify(folder: first.folder), [])

        let data = try Data(contentsOf: first.folder.appendingPathComponent(FullBackup.jsonName))
        let loaded = try XCTUnwrap(BasicBackup.load(data))
        XCTAssertEqual(loaded.format, BasicBackup.fullFormat)
        XCTAssertEqual(loaded.projects.first?.observations?.map(\.name), ["T1"])
        XCTAssertEqual(loaded.projects.first?.instrument?.poleMeters, 1.8)
        XCTAssertEqual(loaded.siteUnknownObservations?.map(\.name), ["X1"])
        XCTAssertEqual(loaded.files?.map(\.path).sorted(), ["raw/現場A/T1_x.json", "raw/現場A/T1_x.ubx", "raw/現場B/Z_x.ubx"])

        // 化けたら目録で分かる
        try Data([0]).write(to: first.folder.appendingPathComponent("raw/現場A/T1_x.ubx"))
        XCTAssertEqual(FullBackup.verify(folder: first.folder), ["raw/現場A/T1_x.ubx"])

        // 戻すと器械設定も戻り、端末に無い観測だけを返す
        try FileManager.default.removeItem(at: root)
        XCTAssertEqual(try loaded.restore(at: root), 0)
        XCTAssertEqual(ProjectStore.loadInstrument(projectName: "現場A", at: root).poleMeters, 1.8)
        let existing: Set<UUID> = [observations[0].id]
        XCTAssertEqual(FullBackup.missingObservations(in: loaded, existing: existing).map(\.name), ["X1"])
    }

    func testOldFormatStillRestores() throws {
        let old = BasicBackup(projects: [])
        XCTAssertEqual(old.format, BasicBackup.format)
        let loaded = try XCTUnwrap(BasicBackup.load(try XCTUnwrap(old.data())))
        XCTAssertNil(loaded.files)
        XCTAssertEqual(try loaded.restore(at: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), 0)
    }
}

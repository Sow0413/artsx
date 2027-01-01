import XCTest
@testable import SurveyCore

final class SiteControlCatalogTests: XCTestCase {
    func testSwitchingSitesKeepsEachSitesImportedAndRecordedPoints() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try ProjectStore.create(name: "現場A", at: root)
        _ = try ProjectStore.create(name: "現場B", at: root)

        let names = ["3-1MIYA'", "4-6MIYA'", "4-13MIYA'", "4-18MIYA'"]
        var catalog: [ControlPoint] = []
        var csv = ["id,name,kind,latitude_deg,longitude_deg"]
        for index in 0..<34 {
            let name = index < names.count ? names[index] : String(format: "M%02d", index + 1)
            let latitude = 34.600 + Double(index) * 0.00003
            let longitude = 135.800 + Double(index) * 0.00003
            catalog.append(ControlPoint(id: name, name: name, kind: "基準点", latitudeDegrees: latitude, longitudeDegrees: longitude))
            csv.append("\(name),\(name),基準点,\(latitude),\(longitude)")
            try ProjectStore.saveCoordinate(
                entry(name: name, latitude: latitude, longitude: longitude, kind: "基準点", source: "基準点"),
                projectName: "現場A",
                at: root
            )
        }
        try ProjectStore.saveCoordinate(
            entry(name: "記録A", latitude: 34.6009, longitude: 135.8009, kind: "観測", source: "観測"),
            projectName: "現場A",
            at: root
        )
        try ProjectStore.saveControlCatalog(Data(csv.joined(separator: "\n").utf8), projectName: "現場A", at: root)

        let siteA = marks(project: "現場A", catalog: catalog, root: root)
        XCTAssertEqual(siteA.count, 35)
        XCTAssertTrue(siteA.map(\.name).contains("3-1MIYA'"))
        XCTAssertTrue(siteA.map(\.name).contains("4-18MIYA'"))
        XCTAssertTrue(siteA.map(\.name).contains("記録A"))

        let emptyB = marks(project: "現場B", catalog: [], root: root)
        XCTAssertTrue(emptyB.isEmpty)
        XCTAssertNil(ProjectStore.loadControlCatalog(projectName: "現場B", at: root))
        XCTAssertFalse(ProjectStore.legacyCatalogBelongs(catalogNames: Set(names), bookNames: []))

        let siteBPoints = [
            ("本社1", 34.7000, 135.5000),
            ("本社2", 34.7001, 135.5001),
            ("本社3", 34.7002, 135.5002)
        ]
        var siteBCatalog: [ControlPoint] = []
        for point in siteBPoints {
            siteBCatalog.append(ControlPoint(id: point.0, name: point.0, kind: "基準点", latitudeDegrees: point.1, longitudeDegrees: point.2))
            try ProjectStore.saveCoordinate(
                entry(name: point.0, latitude: point.1, longitude: point.2, kind: "基準点", source: "基準点"),
                projectName: "現場B",
                at: root
            )
        }
        try ProjectStore.saveCoordinate(
            entry(name: "記録B", latitude: 34.7003, longitude: 135.5003, kind: "観測", source: "観測"),
            projectName: "現場B",
            at: root
        )

        let siteB = marks(project: "現場B", catalog: siteBCatalog, root: root)
        XCTAssertEqual(Set(siteB.map(\.name)), ["本社1", "本社2", "本社3", "記録B"])
        XCTAssertFalse(siteB.map(\.name).contains("3-1MIYA'"))
        XCTAssertFalse(siteB.map(\.name).contains("記録A"))

        let restoredA = marks(project: "現場A", catalog: catalog, root: root)
        XCTAssertEqual(restoredA.count, 35)
        XCTAssertTrue(restoredA.map(\.name).contains("3-1MIYA'"))
        XCTAssertTrue(restoredA.map(\.name).contains("記録A"))
        XCTAssertFalse(restoredA.map(\.name).contains("本社1"))
        XCTAssertFalse(restoredA.map(\.name).contains("記録B"))

        let againB = marks(project: "現場B", catalog: siteBCatalog, root: root)
        XCTAssertEqual(Set(againB.map(\.name)), ["本社1", "本社2", "本社3", "記録B"])
        XCTAssertEqual(ProjectStore.coordinateBookEntries(projectName: "現場A", at: root).count, 35)
        XCTAssertEqual(ProjectStore.coordinateBookEntries(projectName: "現場B", at: root).count, 4)
    }

    private func marks(project: String, catalog: [ControlPoint], root: URL) -> [ControlPoint] {
        let book = SurveyMarkLayer.marks(from: ProjectStore.coordinateBookEntries(projectName: project, at: root))
        return SurveyMarkLayer.siteMarks(catalog: catalog, book: book)
    }

    private func entry(name: String, latitude: Double, longitude: Double, kind: String, source: String) -> CoordinateBookEntry {
        CoordinateBookEntry(
            name: name,
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            ellipsoidalHeightMeters: 40,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            satelliteCount: 12,
            fixDurationSeconds: 30,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            kind: kind,
            source: source
        )
    }
}

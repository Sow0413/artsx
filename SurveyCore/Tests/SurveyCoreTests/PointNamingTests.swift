import XCTest
@testable import SurveyCore

final class PointNamingTests: XCTestCase {
    func testJapaneseSymbolAndDigitPrefix() {
        XCTAssertEqual(PointNamer.normalizePrefix(" 杭 "), "杭")
        XCTAssertEqual(PointNamer.nextName(prefix: "杭", existing: []), "杭1")
        XCTAssertEqual(PointNamer.nextName(prefix: "K-1", existing: ["K-1-2"]), "K-1-3")
        XCTAssertEqual(PointNamer.nextName(prefix: "K1", existing: []), "K1-1")
        XCTAssertEqual(PointNamer.nextName(prefix: "K1", existing: ["K1-1", "K1-4"]), "K1-5")
        XCTAssertNil(PointNamer.normalizePrefix(""))
        XCTAssertNil(PointNamer.normalizePrefix("A\nB"))
        XCTAssertNil(PointNamer.normalizePrefix(String(repeating: "あ", count: 31)))
        XCTAssertNil(PointNamer.normalizePrefix("T\u{200B}"))
    }

    func testCountIgnoresWidthAndCaseButNotCompositeNames() {
        XCTAssertEqual(PointNamer.nextName(prefix: "K", existing: ["ｋ１", "K2"]), "K3")
        XCTAssertEqual(PointNamer.nextName(prefix: "K", existing: ["K12-1", "K5+3"]), "K1")
        XCTAssertEqual(PointNamer.nextName(prefix: "T", existing: ["T1", "T3"], highWater: 3), "T4")
        XCTAssertEqual(PointNamer.nextName(prefix: "T", existing: ["T1"], highWater: 5), "T6")
    }

    func testSequenceStaysWithTheSite() throws {
        let root = try TestFiles.directory()
        defer { TestFiles.remove(root) }
        var store = PointSequenceStore()
        store.note(project: "現場A", prefix: "T", names: ["T1", "T4"])
        store.note(project: "現場B", prefix: "T", names: ["T1"])
        try store.save(to: root)
        let loaded = PointSequenceStore.load(from: root)
        XCTAssertEqual(loaded.maximum(project: "現場A", prefix: "t"), 4)
        XCTAssertEqual(loaded.maximum(project: "現場B", prefix: "T"), 1)
        XCTAssertEqual(PointNamer.nextName(prefix: "T", existing: ["T1"], highWater: loaded.maximum(project: "現場A", prefix: "T")), "T5")
    }

    func testJournalKeepsTheSameNameOnTwoSites() throws {
        let root = try TestFiles.directory()
        defer { TestFiles.remove(root) }
        let journal = FieldJournal(directory: root)
        let first = sample(name: "T1", name2: "1号機")
        journal.bookProject = "現場A"
        try journal.upsertBook(first)
        journal.bookProject = "現場B"
        try journal.upsertBook(sample(name: "T1", name2: "2号機"))
        XCTAssertEqual(journal.bookEntries().first?.name2, "2号機")
        journal.bookProject = "現場A"
        XCTAssertEqual(journal.bookEntries().map(\.name), ["T1"])
        XCTAssertEqual(journal.bookEntries().first?.name2, "1号機")
    }

    func testName2RoundTripAndLegacyFiles() throws {
        let observation = FieldObservation(
            name: "T1",
            workID: "survey",
            captured: samplePosition(),
            name2: "2号機"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(observation)
        let decoded = try decoder.decode(FieldObservation.self, from: data)
        XCTAssertEqual(decoded.name2, "2号機")

        let old = #"{"id":"00000000-0000-0000-0000-000000000001","name":"小屋","workID":"preview","captured":{"latitudeDegrees":35.0,"longitudeDegrees":139.0,"horizontalAccuracyMeters":3.0,"timestamp":"2026-10-20T00:00:00Z","stage":0,"fixQuality":"standalone","receiver":"iphoneGPS","frame":"WGS84/ITRF"}}"#
        let legacy = try decoder.decode(FieldObservation.self, from: Data(old.utf8))
        XCTAssertNil(legacy.name2)

        var entry = CoordinateBookEntry(
            name: "T1",
            latitudeDegrees: 35.1,
            longitudeDegrees: 136.9,
            ellipsoidalHeightMeters: 10,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 1,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            receiverLabel: "RTK",
            name2: "2号機"
        )
        let csv = CoordinateDelivery.csv([entry], zone: 7)
        XCTAssertTrue(csv.hasPrefix("点名,") && csv.contains("名前2"))
        let parsed = CoordinateExchange.parseCSV(csv, zone: 7)
        XCTAssertEqual(parsed.first?.name2, "2号機")
        XCTAssertEqual(parsed.first?.receiverLabel, "RTK")

        let current = CoordinateDelivery.csv([entry], zone: 7)
        let oldCSV = current.split(separator: "\n").map { line -> String in
            var columns = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if columns.count >= 2 {
                columns.removeLast()
                columns.removeLast()
            }
            return columns.joined(separator: ",")
        }.joined(separator: "\n")
        let oldParsed = CoordinateExchange.parseCSV(oldCSV, zone: 7)
        XCTAssertEqual(oldParsed.first?.name, "T1")
        XCTAssertNil(oldParsed.first?.name2)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = root.appendingPathComponent("プロジェクト", isDirectory: true)
        let project = try ProjectStore.create(name: "現場A", at: projects)
        entry.name2 = "2号機"
        try ProjectStore.saveCoordinate(entry, projectName: project.name, at: projects)
        var prefixes = PointPrefixStore()
        prefixes.setPrefix("杭", project: "現場A", record: nil)
        try prefixes.save(to: root)
        var sequence = PointSequenceStore()
        sequence.note(project: "現場A", prefix: "杭", names: ["杭4"])
        try sequence.save(to: root)
        let backup = BasicBackup.capture(at: projects)
        XCTAssertEqual(backup.projects.first?.prefix, "杭")
        XCTAssertEqual(backup.projects.first?.sequence?[PointNamer.fold("杭")], 4)
        XCTAssertEqual(backup.projects.first?.points.first?.name2, "2号機")
        let encoded = try XCTUnwrap(backup.data())
        try FileManager.default.removeItem(at: projects)
        let loaded = try XCTUnwrap(BasicBackup.load(encoded))
        XCTAssertEqual(try loaded.restore(at: projects), 1)
        XCTAssertEqual(ProjectStore.coordinateBookEntries(projectName: "現場A", at: projects).first?.name2, "2号機")
        XCTAssertEqual(PointPrefixStore.load(from: root).prefix(project: "現場A", record: nil), "杭")
        XCTAssertEqual(PointSequenceStore.load(from: root).maximum(project: "現場A", prefix: "杭"), 4)

        let legacyBackup = #"{"format":"artsx-basic-1","projects":[]}"#
        XCTAssertNotNil(BasicBackup.load(Data(legacyBackup.utf8)))
    }

    private func sample(name: String, name2: String) -> CoordinateBookEntry {
        CoordinateBookEntry(
            name: name,
            latitudeDegrees: 35,
            longitudeDegrees: 139,
            ellipsoidalHeightMeters: 10,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 1,
            recordedAt: Date(timeIntervalSince1970: 20),
            name2: name2
        )
    }
}

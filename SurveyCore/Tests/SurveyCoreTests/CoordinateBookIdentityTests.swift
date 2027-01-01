#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import SurveyCore

final class CoordinateBookIdentityTests: XCTestCase {
    func testLegacyJSONGetsAStableRecordID() throws {
        let legacy = #"{"name":"OLD","latitudeDegrees":34.68,"longitudeDegrees":135.8,"horizontalAccuracyMeters":0.02,"fixDurationSeconds":0,"recordedAt":0}"#
        let decoder = JSONDecoder()
        let first = try decoder.decode(CoordinateBookEntry.self, from: Data(legacy.utf8))
        let second = try decoder.decode(CoordinateBookEntry.self, from: Data(legacy.utf8))
        XCTAssertEqual(first.recordID, second.recordID)
        XCTAssertFalse(first.recordID.isEmpty)
        XCTAssertEqual(first.id, first.recordID)
        let encoded = try JSONEncoder().encode(first)
        let roundTrip = try decoder.decode(CoordinateBookEntry.self, from: encoded)
        XCTAssertEqual(roundTrip.recordID, first.recordID)
    }

    func testSameNameDifferentCoordinatesStaySeparateAndIdenticalIsSkipped() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("book-id-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "同名", at: root)
        let measured = sample(name: "T1", latitude: 35.1, longitude: 136.9, height: 40, at: 10, name2: "1号機")
        try ProjectStore.saveCoordinate(measured, projectName: project.name, at: root)
        let imported = sample(name: "T1", latitude: 35.2, longitude: 137.0, height: 12, at: 20, name2: "2号機")
        let prepared = ZumenBookImport.prepare(entries: [imported, imported], existing: [measured])
        XCTAssertEqual(prepared.added.count, 1)
        XCTAssertEqual(prepared.skippedNames, ["T1"])
        try ProjectStore.saveCoordinates(prepared.added, projectName: project.name, at: root)
        let book = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(book.count, 2)
        XCTAssertEqual(Set(book.map(\.id)).count, 2)
        XCTAssertEqual(book.map(\.recordedAt.timeIntervalSince1970), [10, 20])
        let again = ZumenBookImport.prepare(entries: [measured, imported], existing: book)
        XCTAssertTrue(again.added.isEmpty)
        XCTAssertEqual(again.skippedNames, ["T1", "T1"])
        let labels = book.map { CoordinateBookIdentity.displayLabel($0, among: book) }
        XCTAssertTrue(labels[0].contains("1号機"))
        XCTAssertTrue(labels[1].contains("2号機"))
        XCTAssertTrue(labels[0].contains("T1"))
        XCTAssertNotEqual(labels[0], labels[1])
    }

    func testRenameAndDeleteAddressOneRecord() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("book-edit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "編集", at: root)
        var first = sample(name: "T1", latitude: 35.1, longitude: 136.9, height: 40, at: 10, name2: nil)
        var second = sample(name: "T1", latitude: 35.2, longitude: 137.0, height: 41, at: 20, name2: nil)
        try ProjectStore.saveCoordinates([first, second], projectName: project.name, at: root)
        first.name = "T9"
        try ProjectStore.saveCoordinate(first, projectName: project.name, at: root)
        var book = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(Set(book.map(\.name)), ["T1", "T9"])
        try ProjectStore.deleteCoordinate(recordID: second.id, projectName: project.name, at: root)
        book = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(book.map(\.name), ["T9"])
        second.name = "T1"
        try ProjectStore.saveCoordinate(second, projectName: project.name, at: root)
        try ProjectStore.deleteCoordinate(name: "T1", projectName: project.name, at: root)
        book = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(book.map(\.name), ["T9"])
    }

    func testNameKeyedSQLiteMigratesWithoutLosingRows() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("book-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "移行", at: root)
        let directory = try ProjectStore.projectDirectory(project.name, at: root)
        try writeLegacyBook(directory: directory)
        let book = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(book.count, 2)
        XCTAssertEqual(Set(book.map(\.name)), ["K1", "K2"])
        let first = try XCTUnwrap(book.first { $0.name == "K1" })
        XCTAssertEqual(first.latitudeDegrees, 35.1, accuracy: 1e-12)
        XCTAssertEqual(first.longitudeDegrees, 136.9, accuracy: 1e-12)
        XCTAssertEqual(first.ellipsoidalHeightMeters ?? 0, 40, accuracy: 1e-12)
        XCTAssertEqual(first.name2, "1号機")
        XCTAssertEqual(first.poleHeightApplied, true)
        XCTAssertEqual(first.recordedAt.timeIntervalSince1970, 1_700_000_000, accuracy: 0.001)
        XCTAssertFalse(first.recordID.isEmpty)
        XCTAssertNil(first.orthometricHeightMeters)
        let again = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(Set(again.map(\.recordID)), Set(book.map(\.recordID)))
        XCTAssertEqual(CoordinateBookStore.count(projectDirectory: directory), 2)
    }

    func testJournalNameKeyedBookMigratesWithoutLosingRows() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("journal-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try writeLegacyJournal(directory: root)
        let journal = FieldJournal(directory: root)
        journal.bookProject = "現場A"
        let rows = journal.bookEntries()
        XCTAssertEqual(rows.map(\.name), ["T1"])
        XCTAssertEqual(rows.first?.name2, "1号機")
        XCTAssertEqual(rows.first?.ellipsoidalHeightMeters ?? 0, 10, accuracy: 1e-12)
        XCTAssertFalse(rows.first?.recordID.isEmpty ?? true)
        var second = rows[0]
        second.recordID = CoordinateBookIdentity.newRecordID()
        second.latitudeDegrees = 35.2
        second.recordedAt = Date(timeIntervalSince1970: 40)
        try journal.upsertBook(second)
        XCTAssertEqual(journal.bookEntries().count, 2)
    }

    func testCSVExportKeepsDuplicateNamesAndObservationTime() {
        let first = sample(name: "T1", latitude: 35.1, longitude: 136.9, height: 40, at: 1_700_000_000, name2: "1号機")
        var second = sample(name: "T1", latitude: 35.2, longitude: 137.0, height: nil, at: 1_700_086_400, name2: "2号機")
        second.orthometricHeightMeters = 12.5
        second.ellipsoidalHeightMeters = nil
        let csv = CoordinateDelivery.csv([first, second], zone: 8)
        XCTAssertTrue(csv.hasPrefix("点名,"))
        XCTAssertTrue(csv.contains("観測時刻"))
        XCTAssertTrue(csv.contains("標高"))
        let parsed = CoordinateExchange.parseCSV(csv, zone: 8)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed.map(\.name), ["T1", "T1"])
        XCTAssertEqual(parsed[1].orthometricHeightMeters ?? 0, 12.5, accuracy: 1e-6)
        XCTAssertNil(parsed[1].ellipsoidalHeightMeters)
    }

    func testMapMarksUseRecordIDsWhenNamesRepeat() {
        let first = sample(name: "T1", latitude: 35.1, longitude: 136.9, height: 40, at: 10, name2: "1号機")
        let second = sample(name: "T1", latitude: 35.2, longitude: 137.0, height: 41, at: 20, name2: "2号機")
        let marks = SurveyMarkLayer.marks(from: [first, second])
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(Set(marks.map(\.id)).count, 2)
        XCTAssertTrue(marks.allSatisfy { $0.id.hasPrefix("book-") })
        XCTAssertTrue(marks.allSatisfy { $0.mapLabel.contains("T1") })
        XCTAssertNotEqual(marks[0].mapLabel, marks[1].mapLabel)
        XCTAssertEqual(SurveyMarkLayer.recordID(fromMarkID: marks[0].id), first.id)
    }

    private func sample(name: String, latitude: Double, longitude: Double, height: Double?, at: TimeInterval, name2: String?) -> CoordinateBookEntry {
        CoordinateBookEntry(
            name: name,
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            ellipsoidalHeightMeters: height,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            satelliteCount: 12,
            fixDurationSeconds: 8,
            recordedAt: Date(timeIntervalSince1970: at),
            kind: "観測",
            source: "観測",
            name2: name2,
            poleHeightApplied: true
        )
    }

    private func writeLegacyBook(directory: URL) throws {
        let folder = directory.appendingPathComponent("座標簿", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("book.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE points (
            name TEXT PRIMARY KEY,
            latitude REAL NOT NULL,
            longitude REAL NOT NULL,
            height REAL,
            horizontal REAL NOT NULL,
            vertical REAL,
            satellites INTEGER,
            duration REAL NOT NULL,
            recorded_at REAL NOT NULL,
            recorded_day TEXT NOT NULL,
            kind TEXT,
            source TEXT,
            stage INTEGER,
            solution TEXT,
            pdop REAL,
            correction_age REAL,
            correction_source TEXT,
            epochs INTEGER,
            receiver TEXT,
            satellite_note TEXT,
            name_key TEXT NOT NULL DEFAULT '',
            name2 TEXT,
            pole_height_applied INTEGER
        );
        INSERT INTO points (name, latitude, longitude, height, horizontal, vertical, satellites, duration, recorded_at, recorded_day, kind, source, name_key, name2, pole_height_applied)
        VALUES ('K1', 35.1, 136.9, 40, 0.02, 0.03, 12, 8, 1700000000, '2023-11-15', '観測', '観測', 'K1', '1号機', 1);
        INSERT INTO points (name, latitude, longitude, height, horizontal, vertical, satellites, duration, recorded_at, recorded_day, kind, source, name_key, name2, pole_height_applied)
        VALUES ('K2', 35.2, 137.0, 41, 0.02, 0.03, 11, 8, 1700000100, '2023-11-15', '観測', '観測', 'K2', '2号機', 1);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func writeLegacyJournal(directory: URL) throws {
        let path = directory.appendingPathComponent(FieldJournal.fileName).path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let entry = CoordinateBookEntry(
            name: "T1",
            latitudeDegrees: 35,
            longitudeDegrees: 139,
            ellipsoidalHeightMeters: 10,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 1,
            recordedAt: Date(timeIntervalSince1970: 20),
            name2: "1号機",
            recordID: "legacy-ignore"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        var payloadObject = try JSONSerialization.jsonObject(with: encoder.encode(entry)) as! [String: Any]
        payloadObject.removeValue(forKey: "recordID")
        let payload = String(data: try JSONSerialization.data(withJSONObject: payloadObject), encoding: .utf8)!
        let escaped = payload.replacingOccurrences(of: "'", with: "''")
        let sql = """
        CREATE TABLE book (
            project TEXT NOT NULL DEFAULT '',
            name TEXT NOT NULL,
            payload TEXT NOT NULL,
            PRIMARY KEY (project, name)
        );
        INSERT INTO book (project, name, payload) VALUES ('現場A', 'T1', '\(escaped)');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testVisibleSourceHidesInternalDrawingLabel() {
        XCTAssertEqual(CoordinateBookIdentity.visibleSource("zumen"), "図面")
        XCTAssertEqual(CoordinateBookIdentity.visibleSource("観測"), "観測")
        XCTAssertEqual(CoordinateBookIdentity.visibleSource(nil), "")
    }
}

import XCTest
@testable import SurveyCore

final class ReceiverLibraryTests: XCTestCase {
    private func json(version: Int = 3, schema: Int = 1, profile: String? = nil, model: String? = nil) -> Data {
        let profile = profile ?? """
        {"id":"x-ble","transport":"ble","gatt":{"service":"FFE0","notify":"FFE1","write":"FFE2"},\
        "handshake":"streaming","capabilities":[],"name_prefixes":["XR"],"platforms":["ios"],"verified":false,"note":"試験"}
        """
        let model = model ?? #"{"id":"x-1","maker":"X社","name":"XR-1","registrations":[],"profiles":["spp-nmea","x-ble"]}"#
        return Data("""
        {"schema":\(schema),"version":\(version),"updated_at":"2026-12-22T00:00:00Z","profiles":[\(profile)],"models":[\(model)]}
        """.utf8)
    }

    private func file() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("receivers.json")
    }

    func testServerModelBecomesConnectableAndViDocStays() throws {
        let database = try ReceiverDatabase(serverJSON: json())
        XCTAssertEqual(database.models.first, ReceiverCatalog.viDoc)
        let added = try XCTUnwrap(database.models.last)
        XCTAssertEqual(added.name, "XR-1")
        XCTAssertTrue(added.profile.matches(localName: "XR-0001"))
    }

    func testServerCannotReplaceViDoc() throws {
        let row = #"{"id":"vidoc","maker":"X","name":"偽","registrations":[],"profiles":["x-ble"]},{"id":"y","maker":"Y","name":"Y","profiles":[]}"#
        let database = try ReceiverDatabase(serverJSON: json(model: row))
        XCTAssertEqual(database.models.filter { $0.id == "vidoc" }, [ReceiverCatalog.viDoc])
    }

    func testViDocCommandsNeverReachServerModels() throws {
        let withCapabilities = #"{"id":"x-ble","transport":"ble","gatt":{"service":"FFE0","notify":"FFE1","write":"FFE2"},"handshake":"streaming","capabilities":["laser","raw_capture"],"platforms":["ios"]}"#
        XCTAssertTrue(try XCTUnwrap(ReceiverDatabase(serverJSON: json(profile: withCapabilities)).models.last).profile.capabilities.isEmpty)
        let handshake = withCapabilities.replacingOccurrences(of: "streaming", with: "vidoc")
        XCTAssertEqual(try ReceiverDatabase(serverJSON: json(profile: handshake)).models.last?.profile, .pending)
    }

    func testUnusableProfilesFallBackToPending() throws {
        let bad = [
            #"{"id":"x-ble","transport":"spp","handshake":"streaming","platforms":["ios"]}"#,
            #"{"id":"x-ble","transport":"ble","gatt":{"service":"ZZZZ","notify":"FFE1","write":"FFE2"},"handshake":"streaming","platforms":["ios"]}"#,
            #"{"id":"x-ble","transport":"ble","gatt":{"service":"FFE0","notify":"FFE1","write":"FFE2"},"handshake":"streaming","platforms":["android"]}"#
        ]
        for profile in bad {
            XCTAssertEqual(try ReceiverDatabase(serverJSON: json(profile: profile)).models.last?.profile, .pending, profile)
        }
    }

    func testUnknownSchemaAndBrokenReplyChangeNothing() {
        let library = ReceiverLibrary(file: file())
        XCTAssertThrowsError(try library.accept(json(schema: 2)))
        XCTAssertThrowsError(try library.accept(Data("<html>".utf8)))
        XCTAssertEqual(library.database, .bundled)
    }

    func testNewerVersionIsKeptForOfflineUse() throws {
        let url = file()
        let library = ReceiverLibrary(file: url)
        XCTAssertTrue(try library.accept(json(version: 3)))
        XCTAssertFalse(try library.accept(json(version: 2)))
        XCTAssertFalse(try library.accept(json(version: 3)))
        XCTAssertEqual(ReceiverLibrary(file: url).database, library.database)
        XCTAssertEqual(library.database.version, 3)
    }

    func testUUIDShapes() {
        for good in ["FFF0", "0000FFF0", "0baba001-0000-1000-8000-00805f9b34fb"] { XCTAssertTrue(ReceiverDatabase.isUUID(good)) }
        for bad in ["", "FFF", "GGGG", "0baba001-0000-1000-8000", "FFF0FFF0FFF0"] { XCTAssertFalse(ReceiverDatabase.isUUID(bad)) }
    }
}

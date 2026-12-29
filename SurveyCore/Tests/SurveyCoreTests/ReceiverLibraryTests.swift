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
        XCTAssertEqual(database.models.first { $0.id == "allynav-r10" }, ReceiverCatalog.r10)
        let added = try XCTUnwrap(database.models.last)
        XCTAssertEqual(added.name, "XR-1")
        XCTAssertTrue(added.profile.matches(localName: "XR-0001"))
    }

    func testServerCannotReplaceViDoc() throws {
        let row = #"{"id":"vidoc","maker":"X","name":"偽","registrations":[],"profiles":["x-ble"]},{"id":"y","maker":"Y","name":"Y","profiles":[]}"#
        let database = try ReceiverDatabase(serverJSON: json(model: row))
        XCTAssertEqual(database.models.filter { $0.id == "vidoc" }, [ReceiverCatalog.viDoc])
    }

    func testServerCannotReplaceR10() throws {
        let row = #"{"id":"allynav-r10","maker":"X","name":"偽","registrations":[],"profiles":["x-ble"]},{"id":"y","maker":"Y","name":"Y","profiles":[]}"#
        let database = try ReceiverDatabase(serverJSON: json(model: row))
        XCTAssertEqual(database.models.filter { $0.id == "allynav-r10" }, [ReceiverCatalog.r10])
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

    /// SPP の行が増えても、同じ機種の BLE の口は残り、補正は送らない。SPP だけの機種は選べない。
    func testAndroidSPPRowsDoNotTouchTheBLEOnes() throws {
        let profiles = #"{"id":"y-spp","transport":"spp","handshake":"streaming","capabilities":[],"platforms":["android"],"name_prefixes":[],"verified":false,"note":"n"},{"id":"x-ble","transport":"ble","gatt":{"service":"FFE0","notify":"FFE1","write":"FFE2"},"handshake":"streaming","platforms":["ios"]}"#
        let models = #"{"id":"y","maker":"Y","name":"Y","registrations":[],"profiles":["y-spp"]},{"id":"x","maker":"X","name":"X","registrations":[],"profiles":["y-spp","x-ble"]}"#
        let database = try ReceiverDatabase(serverJSON: json(profile: profiles, model: models))
        XCTAssertEqual(database.models.first { $0.id == "y" }?.profile, .pending)
        let both = try XCTUnwrap(database.models.first { $0.id == "x" }).profile
        XCTAssertTrue(both.connectable)
        XCTAssertFalse(both.sendsCorrections)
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

    private func account(_ http: FakeServerHTTP, registered: Bool = true) -> ArtsAccount {
        let store = MemoryAccountStore()
        if registered {
            store.put(ArtsAccount.Keys.device, "d-1")
            store.put(ArtsAccount.Keys.token, "t-1")
        }
        return ArtsAccount(store: store, kind: "iphone", base: "https://srv.test", http: http)
    }

    private func reply(_ version: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: json(version: version)) as? [String: Any])
    }

    /// サーバーが RWS.DC03 を drogger-ble 付きで返したら、名前はそのまま、つなげる機種になる。
    /// profiles の先頭が spp-nmea でも、iOS は ble と streaming の口だけを使う。
    func testServerRWSDC03StaysSelectableUnderItsOwnName() throws {
        let url = Bundle.module.url(forResource: "receivers", withExtension: "json", subdirectory: "Fixtures")
        let data = try Data(contentsOf: try XCTUnwrap(url))
        let database = try ReceiverDatabase(serverJSON: data)
        let dc03 = try XCTUnwrap(database.models.first { $0.id == "drogger-rws-dc03" })
        XCTAssertEqual(dc03.name, "RWS.DC03")
        XCTAssertEqual(dc03.profile.id, "drogger-ble")
        XCTAssertTrue(dc03.profile.connectable)
        XCTAssertFalse(dc03.profile.sendsCorrections)
        XCTAssertTrue(dc03.profile.matches(localName: "RWS.DC03"))
        XCTAssertEqual(database.models.filter { $0.name == "RWS.DC03" }.count, 1)
    }

    func testRWSDC03WithOnlySPPStaysPending() throws {
        let profile = #"{"id":"spp-nmea","transport":"spp","handshake":"streaming","platforms":["android"]}"#
        let model = #"{"id":"drogger-rws-dc03","maker":"ビズステーション（Drogger）","name":"RWS.DC03","registrations":[],"profiles":["spp-nmea"]}"#
        let database = try ReceiverDatabase(serverJSON: json(profile: profile, model: model))
        let dc03 = try XCTUnwrap(database.models.first { $0.id == "drogger-rws-dc03" })
        XCTAssertEqual(dc03.name, "RWS.DC03")
        XCTAssertEqual(dc03.profile, .pending)
        XCTAssertFalse(dc03.profile.connectable)
    }

    func testRefreshStoresTheServerListAndSendsItsVersionNextTime() async throws {
        let http = FakeServerHTTP()
        http.routes["GET /field/v1/receivers"] = (200, try reply(5))
        let library = ReceiverLibrary(file: nil)
        let account = account(http)
        let first = await account.refreshReceivers(into: library)
        XCTAssertEqual(first, .updated)
        XCTAssertEqual(library.database.version, 5)
        XCTAssertEqual(http.sent[0].headers["Authorization"], "Device d-1 t-1")
        XCTAssertNil(http.sent[0].headers["If-None-Match"])
        http.routes["GET /field/v1/receivers"] = (304, [:])
        let second = await account.refreshReceivers(into: library)
        XCTAssertEqual(second, .unchanged)
        XCTAssertEqual(http.sent[1].headers["If-None-Match"], "\"5\"")
    }

    func testRefreshIngestsRWSDC03FromTheServerList() async throws {
        let url = Bundle.module.url(forResource: "receivers", withExtension: "json", subdirectory: "Fixtures")
        let data = try Data(contentsOf: try XCTUnwrap(url))
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let http = FakeServerHTTP()
        http.routes["GET /field/v1/receivers"] = (200, reply)
        let library = ReceiverLibrary(file: nil)
        XCTAssertEqual(library.database.models.first { $0.id == "drogger-rws-dc03" }?.name, "RWS.DC03")
        let result = await account(http).refreshReceivers(into: library)
        XCTAssertEqual(result, .updated)
        let dc03 = try XCTUnwrap(library.database.models.first { $0.id == "drogger-rws-dc03" })
        XCTAssertEqual(dc03.name, "RWS.DC03")
        XCTAssertEqual(dc03.profile.id, "drogger-ble")
        XCTAssertTrue(dc03.profile.connectable)
        XCTAssertEqual(library.database.version, 8)
    }

    func testRefusalOfflineAndUnregisteredKeepTheList() async {
        let http = FakeServerHTTP()
        let library = ReceiverLibrary(file: nil)
        for code in [401, 403, 429, 500] {
            http.routes["GET /field/v1/receivers"] = (code, ["error": "no"])
            let result = await account(http).refreshReceivers(into: library)
            XCTAssertEqual(result, .kept)
        }
        http.offline = true
        let offline = await account(http).refreshReceivers(into: library)
        XCTAssertEqual(offline, .kept)
        http.offline = false
        http.sent = []
        let stranger = await account(http, registered: false).refreshReceivers(into: library)
        XCTAssertEqual(stranger, .kept)
        XCTAssertTrue(http.sent.isEmpty)
        XCTAssertEqual(library.database, .bundled)
    }
}

import XCTest
import SurveyCore
@testable import ArtsAdvance

/// 世界の座標系の現場を司令塔が受け取り、正しく置けること。
@MainActor
final class WorldSiteCRSTests: XCTestCase {
    private let label = "artsx-crs/1:EPSG:3123:v1"
    private let manila = #"{"schema":"artsx-crs/1","id":10000001,"epsg":3123,"name":"PRS92 / Philippines zone 3","country":"PH","datum":"Philippine Reference System 1992","axes":"EN","proj":{"m":"tm","p":{"lat0":0,"lon0":121,"k0":0.99995,"fe":500000,"fn":0},"ell":[6378206.4,294.9786982138982],"unit":1},"datumOp":{"op":15708,"name":"PRS92 to WGS 84 (1)","accM":0.05,"p":[-127.62,-67.24,-47.04,-3.068,4.903,1.578,-1.06]},"refH":60,"gnssFrame":"ITRF2020","geoid":null,"calib":null}"#

    override func setUp() async throws { WorldSiteCRS.forget() }
    override func tearDown() async throws { WorldSiteCRS.forget() }

    private func reply(_ text: String, version: Int = 1, label: String, sha: String? = nil) -> [String: Any] {
        ["site_id": "S-1", "version": version, "label": label, "sha256": sha ?? SHA256Hex.of(Data(text.utf8)), "crs_json": text]
    }
    private func board(_ crs: String) -> [String: Any] {
        var b = Synth.board([Synth.rover("R01", lat: 14.6)])
        b["crs"] = crs
        return b
    }

    func testTowerPlacesRoverInWorldSite() async throws {
        let label = label, answer = reply(manila, label: label), b = board(label)
        StubServer.set { _, path, _ in path.hasSuffix("/crs") ? (200, answer) : (200, b) }
        let store = AdvanceStore(commander: StubServer.commander(), surveyor: "s-1", clock: ManualClock())
        await store.open(siteID: "S-1")
        let zone = try XCTUnwrap(SiteCRS.planeZone(label))
        let want = try XCTUnwrap(SiteCrs(JSONDecoder().decode(SiteCrsDefinition.self, from: Data(manila.utf8))).forward(latitude: 14.6, longitude: 135))
        let shown = try XCTUnwrap(store.roverDisplay("R01"))
        XCTAssertEqual(try XCTUnwrap(shown.rawNorthing), want.north, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(shown.rawEasting), want.east, accuracy: 1e-6)
        XCTAssertNil(store.projectionNotice)
        XCTAssertGreaterThanOrEqual(zone, SiteCrsDefinition.firstID)
        XCTAssertEqual(SiteCRS.zoneLabel(label), "PRS92 / Philippines zone 3")
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/crs"), 1)
        await store.tick()
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/crs"), 1, "同じ版は取り直さない")
    }

    func testDamagedDefinitionIsNotUsed() async throws {
        let label = label, answer = reply(manila, label: label, sha: "00"), b = board(label)
        StubServer.set { _, path, _ in path.hasSuffix("/crs") ? (200, answer) : (200, b) }
        let store = AdvanceStore(commander: StubServer.commander(), surveyor: "s-1", clock: ManualClock())
        await store.open(siteID: "S-1")
        XCTAssertNil(SiteCRS.planeZone(label))
        XCTAssertNil(try XCTUnwrap(store.roverDisplay("R01")).rawNorthing, "分からない座標は出さない")
        XCTAssertNotNil(store.projectionNotice)
    }

    func testJapaneseSiteNeverAsks() async throws {
        let b = board("JGD2011/6")
        StubServer.set { _, _, _ in (200, b) }
        let store = AdvanceStore(commander: StubServer.commander(), surveyor: "s-1", clock: ManualClock())
        await store.open(siteID: "S-1")
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/crs"), 0)
        XCTAssertEqual(SiteCRS.planeZone("JGD2011/6"), 6)
        XCTAssertEqual(store.commander.crs, "JGD2011/6")
    }

    func testDefinitionWithoutDeviceNumberIsAccepted() throws {
        let text = manila.replacingOccurrences(of: #""id":10000001,"#, with: "")
        let definition = try XCTUnwrap(SiteCrsReply.parse(reply(text, label: label)).definition)
        XCTAssertGreaterThanOrEqual(definition.id, SiteCrsDefinition.firstID)
        XCTAssertEqual(definition.datumOp?.p, [-127.62, -67.24, -47.04, -3.068, 4.903, 1.578, -1.06], "書き直しで値が変わらない")
        XCTAssertEqual(definition.proj.ell, [6378206.4, 294.9786982138982])
    }

    func testSameNumberOnAnotherSiteIsKeptApart() throws {
        var mine = try JSONDecoder().decode(SiteCrsDefinition.self, from: Data(manila.utf8))
        mine.id = 10_000_777
        var theirs = mine
        theirs.refH = 5
        try WorldCrsRegistry.register(SiteCrs(mine))
        let id = try WorldSiteCRS.adopt(label: label, definition: theirs)
        XCTAssertNotEqual(id, mine.id)
        XCTAssertEqual(WorldCrsRegistry.find(mine.id)?.definition, mine)
        XCTAssertEqual(WorldCrsRegistry.find(id)?.definition.refH, 5)
    }

    func testSaveSendsBaseVersionAndReadsBack() async throws {
        let label = label, answer = reply(manila, label: label), b = board("JGD2011/6")
        StubServer.set { method, path, _ in method == "PUT" ? (200, ["version": 1]) : (200, path.hasSuffix("/crs") ? answer : b) }
        let commander = StubServer.commander()
        try await commander.adoptSite("S-1")
        let definition = try JSONDecoder().decode(SiteCrsDefinition.self, from: Data(manila.utf8))
        _ = try await commander.saveSiteCRS(definition, baseVersion: 0)
        XCTAssertEqual(commander.crs, label)
        let body = try XCTUnwrap(StubServer.hits.first { $0.method == "PUT" }?.body)
        XCTAssertEqual((body["base_version"] as? NSNumber)?.intValue, 0)
        XCTAssertEqual((body["crs"] as? [String: Any])?["epsg"] as? Int, 3123)
    }

    func testSnapshotCarriesTheDefinition() throws {
        let definition = try JSONDecoder().decode(SiteCrsDefinition.self, from: Data(manila.utf8))
        let site = try SiteCrs(definition)
        let p = try XCTUnwrap(site.forward(latitude: 14.6, longitude: 120.98))
        func make(_ crs: SiteCrsDefinition?) throws -> SurveySnapshot {
            try SurveySnapshotCodec.make(
                siteID: "S-9", siteNo: nil, crs: label, createdAt: Date(timeIntervalSince1970: 1_800_000_000), createdBy: nil, assignVersion: nil, pack: nil,
                plan: [PlannedPoint(name: "P1", northing: p.north, easting: p.east)], observations: [], reviews: SnapshotReviews(),
                savedAssignment: [:], pointNames: [:], controlPoints: [], corrections: CorrectionStore(), siteCrs: crs)
        }
        let opened = try XCTUnwrap(SurveySnapshotCodec.open(try SurveySnapshotCodec.encode(try make(definition))).snapshot)
        let row = try XCTUnwrap(SnapshotBookImport.candidates(from: opened, existingNames: [], recordedAt: Date()).added.first)
        XCTAssertEqual(row.latitudeDegrees, 14.6, accuracy: 1e-8)
        XCTAssertEqual(row.longitudeDegrees, 120.98, accuracy: 1e-8)
        var broken = opened
        broken.siteCrs?.refH = 999
        XCTAssertEqual(SurveySnapshotCodec.verify(broken), .hashMismatch("siteCrs"))
        // 設定が入っていないファイルは、座標を作らずに知らせる。
        XCTAssertEqual(SnapshotBookImport.candidates(from: try make(nil), existingNames: [], recordedAt: Date()).missingCoordinates, ["P1"])
    }
}

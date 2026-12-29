import XCTest
import Foundation
@testable import ArtsAdvance

@MainActor
final class AdvanceSyncTests: XCTestCase {
    func testCapabilitiesMissingMeansOldServer() {
        XCTAssertFalse(AdvanceCapabilities.parse(nil).present)
        XCTAssertFalse(AdvanceCapabilities.parseMe(["mode": "commander"]).present)
        let caps = AdvanceCapabilities.parseMe([
            "capabilities": ["advance_sync": 1, "book_read": true, "conflicts": true, "newpoint": true, "drawings": true, "drawings_export": ["dxf"]],
        ])
        XCTAssertTrue(caps.present)
        XCTAssertTrue(caps.bookRead)
        XCTAssertTrue(caps.canExportDXF)
    }

    func testBookAndConflictParseLegacyAndMissingFields() {
        let book = BookSnapshot.parse([
            "version": 3,
            "points": [
                ["pid": "P1", "name": "No.1", "n": 1.0, "e": 0.0],
                ["name": "欠け"],
                ["point_uuid": "941d9d99-9762-55ee-8181-382bc2d27056", "N": 1.01, "E": 0.02, "height": 12.5],
            ],
            "pending_observations": [
                ["obs_id": "ob1", "point_id": "P1", "N": 1.01, "E": 0.02, "fix_state": "fix"],
                ["point_id": "no-obs"],
            ],
        ])
        XCTAssertEqual(book.version, 3)
        XCTAssertEqual(book.points.map(\.pointID), ["P1", "941d9d99-9762-55ee-8181-382bc2d27056"])
        XCTAssertEqual(book.pending.map(\.obsID), ["ob1"])

        let conflict = SiteConflict.parse([
            "cid": "c1",
            "server_json": "{\"E\": 5, \"N\": 5}",
            "incoming": ["E": 6, "N": 6],
            "server_by": "iPad-1",
            "incoming_by": "iPad-2",
            "opened_at": "2026-12-29T14:31:32Z",
        ])
        XCTAssertEqual(conflict?.serverText.contains("N"), true)
        XCTAssertEqual(conflict?.incomingBy, "iPad-2")
        XCTAssertNil(SiteConflict.parse(["name": "cidなし"]))
        XCTAssertEqual(ConflictCopy.kindLabel("adopt_vs_adopt"), "採用の食い違い")
        XCTAssertEqual(ConflictCopy.timeLabel("2026-12-29T00:00:00Z"), "12/29 09:00")
        XCTAssertEqual(ConflictCopy.deviceLabel("dev-r01", rovers: [("R01", "dev-r01")]), "R01")
    }

    func testMeasuredFixReadsUppercaseAndHeight() {
        let fix = MeasuredFix.parse(["obs_id": "ob1", "N": 1.2, "E": 3.4, "height": 9.5, "observed_at": "2026-12-25T01:00:00Z"])
        XCTAssertEqual(fix?.n, 1.2)
        XCTAssertEqual(fix?.e, 3.4)
        XCTAssertEqual(fix?.h, 9.5)
        XCTAssertEqual(fix?.at, "2026-12-25T01:00:00Z")
    }

    func testNewpointClassDoesNotFailUnknown() {
        let criteria = QACriteria(json: ["classes": ["stakeout": ["h_m": 0.02, "solutions": ["fix"]]]])
        let verdict = QAJudge.evaluate(
            ["solution": "fix", "h_acc_m": 0.01, "v_acc_m": 0.008, "duration_s": 8, "fix_ratio": 1.0, "pdop": 1.2],
            workClass: "newpoint", criteria: criteria)
        XCTAssertFalse(verdict.reasons.contains("unknown_class"))
        XCTAssertTrue(verdict.pass)
    }

    func testBookAdoptUsesIngestedVersionPath() async {
        var hits: [(String, String, [String: Any]?)] = []
        StubServer.set { method, path, body in
            hits.append((method, path, body))
            switch (method, path) {
            case ("GET", "/v1/me"):
                return (200, ["mode": "commander", "site_id": "S-1", "capabilities": ["book_read": true, "pending_observations": true]] as [String: Any])
            case ("GET", "/v1/sites/S-1/board"):
                return (200, Synth.board([Synth.rover("R01")]))
            case ("GET", "/v1/sites/S-1/book"):
                return (200, ["version": 4, "points": [["pid": "P1", "name": "P1", "N": 1, "E": 2]], "pending_observations": [
                    ["obs_id": "ob9", "point_id": "P1", "point_name": "P1", "N": 1.1, "E": 2.1, "fix_state": "fix", "rover_no": "R01"],
                ]] as [String: Any])
            case ("POST", "/v1/sites/S-1/book/points/P1/adopt"):
                return (200, ["version": 5, "point_id": "P1"] as [String: Any])
            case ("GET", "/v1/sites/S-1/manifest"):
                return (404, ["error": "no_manifest"] as [String: Any])
            case ("GET", "/v1/sites/S-1/points"):
                return (200, ["points": []] as [String: Any])
            case ("GET", "/v1/sites/S-1/requests"):
                return (200, ["requests": [], "children": 1, "cap": 10] as [String: Any])
            case ("GET", "/v1/sites/S-1/assignments"):
                return (200, ["version": 1, "assign": [:]] as [String: Any])
            default:
                return (200, ["ok": true] as [String: Any])
            }
        }
        let store = AdvanceStore(commander: StubServer.commander(), surveyor: "u1", plan: [PlannedPoint(name: "P1", northing: 1, easting: 2)])
        await store.open(siteID: "S-1")
        XCTAssertTrue(store.capabilities.bookRead)
        XCTAssertEqual(store.ingestedVersion, 4)
        XCTAssertEqual(store.review.baseVersion, 4)
        XCTAssertEqual(store.review.rows.first?.candidate.obsID, "ob9")
        store.review.setReason("", for: "ob9")
        let adopted = await store.review.decide("ob9", .adopt)
        XCTAssertTrue(adopted)
        XCTAssertTrue(hits.contains { $0.0 == "POST" && $0.1.hasSuffix("/adopt") })
        XCTAssertFalse(hits.contains { $0.1.hasSuffix("/changesets") && ($0.2?["base_version"] as? Int) == 0 && store.capabilities.present })
    }

    func testConflictsResolveSendsChoiceAndReason() async {
        var resolved: [String: Any]?
        StubServer.set { method, path, body in
            if method == "GET", path == "/v1/sites/S-1/board" {
                return (200, Synth.board([Synth.rover("R01")]))
            }
            if method == "GET", path == "/v1/sites/S-1/conflicts" {
                if resolved != nil { return (200, [] as [Any]) }
                return (200, [[
                    "cid": "c1", "point_id": "P2", "name": "P2", "kind": "adopt_vs_adopt",
                    "server": ["N": 1, "E": 2], "incoming": ["N": 3, "E": 4],
                    "server_by": "iPad-1", "incoming_by": "iPad-2", "opened_at": "2026-12-29T00:00:00Z", "status": "open",
                ]] as [Any])
            }
            if method == "POST", path.hasSuffix("/resolve") {
                resolved = body
                return (200, ["version": 6] as [String: Any])
            }
            return (200, ["ok": true] as [String: Any])
        }
        let commander = StubServer.commander()
        try? await commander.adoptSite("S-1")
        let store = ConflictStore(commander: commander)
        await store.refresh()
        XCTAssertEqual(store.items.count, 1)
        store.reasonDraft = "後から測った値を使う"
        let ok = await store.resolve(choice: "ipad")
        XCTAssertTrue(ok)
        XCTAssertEqual(resolved?["choice"] as? String, "ipad")
        XCTAssertEqual(resolved?["reason"] as? String, "後から測った値を使う")
    }

    func testDrawingQueueKeepsOfflineEdit() async {
        var online = false
        var puts = 0
        let commander = StubServer.commander()
        online = true
        StubServer.set { method, path, body in
            if method == "GET", path == "/v1/sites/S-1/board" {
                return (200, Synth.board([Synth.rover("R01")]))
            }
            if !online { return (-1, ["error": "offline"] as [String: Any]) }
            if method == "PUT", path.hasSuffix("/drawings") {
                puts += 1
                return (200, ["version": 1, "shapes": body?["shapes"] ?? [], "symbols": [:]] as [String: Any])
            }
            return (200, ["version": 0, "shapes": [], "symbols": [:]] as [String: Any])
        }
        try? await commander.adoptSite("S-1")
        online = false
        let sync = DrawingSyncStore(commander: commander)
        let archive = TowerSketchArchive(lines: [
            TowerSketchLine(pointIDs: ["P1", "P2"], colorCode: "red", lineStyleCode: "dashed", updatedAt: Date()),
        ])
        await sync.push(archive: archive)
        XCTAssertTrue(sync.pending)
        XCTAssertEqual(puts, 0)
        online = true
        await sync.flush()
        XCTAssertFalse(sync.pending)
        XCTAssertEqual(puts, 1)
    }
}

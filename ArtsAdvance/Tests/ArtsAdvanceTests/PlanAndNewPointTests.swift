import XCTest
import Foundation
@testable import ArtsAdvance

@MainActor
final class PlanAndNewPointTests: XCTestCase {
    final class Site: @unchecked Sendable {
        let lock = NSLock()
        var manifestVersion = 2
        var assignVersion = 4
        var crsVersion = 3
        var points: [[String: Any]]
        var criteria: [String: Any]
        var settings: [String: Any]
        var assigned: [String: String]
        var lastMeasured: [String: [String: Any]] = [:]
        var missingManifest = false
        var conflictOnce = false
        var postedManifest: [String: Any]?
        var postedAssign: [String: Any]?
        var posts: [String] = []

        init(pidDiffers: Bool = true) {
            if pidDiffers {
                points = [
                    ["pid": "uuid-p1", "name": "Q1", "uuid": "11111111-1111-4111-8111-111111111111",
                     "work_class": "stakeout", "n": 10.0, "e": 20.0, "lat": 35.0, "lon": 137.0],
                    ["pid": "uuid-p2", "name": "Q2", "uuid": "22222222-2222-4222-8222-222222222222",
                     "work_class": "stakeout", "n": 11.0, "e": 21.0],
                ]
                assigned = ["uuid-p1": "R01"]
            } else {
                points = [["pid": "P1", "name": "P1", "work_class": "stakeout", "n": 1.0, "e": 2.0]]
                assigned = ["P1": "R01"]
            }
            criteria = ["format": "artsx-criteria/1", "criteria_version": 1,
                        "classes": ["stakeout": ["h_m": 0.02, "v_m": 0.01, "solutions": ["fix"]]]]
            settings = ["fix_loss_s": 60, "comm_loss_s": 180, "keep_me": "yes"]
        }

        func manifestJSON() -> (String, String) {
            let body: [String: Any] = [
                "format": "artsx-pack/1", "site_id": "S-1", "version": manifestVersion, "crs": "JGD2011/6",
                "criteria": criteria, "settings": settings, "points": points, "files": [],
            ]
            let data = try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            let json = String(data: data, encoding: .utf8)!
            return (json, SHA256Hex.of(Data(json.utf8)))
        }

        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/board"):
                return (200, Synth.board([Synth.rover("R01"), Synth.rover("R02")], version: assignVersion))
            case ("GET", "/v1/sites/S-1/manifest"):
                if missingManifest { return (404, ["error": "no_manifest"]) }
                let packed = manifestJSON()
                return (200, ["version": manifestVersion, "manifest_json": packed.0, "manifest_sha256": packed.1])
            case ("GET", "/v1/sites/S-1/crs"):
                return (200, ["version": crsVersion, "crs": "JGD2011/6"])
            case ("GET", "/v1/sites/S-1/points"):
                let rows: [[String: Any]] = points.compactMap { pt in
                    guard let pid = pt["pid"] as? String else { return nil }
                    var row: [String: Any] = ["pid": pid, "name": pt["name"] as? String ?? pid, "state": "assigned"]
                    if let r = assigned[pid] { row["rover_no"] = r }
                    if let measured = lastMeasured[pid] { row["last_measured"] = measured }
                    return row
                }
                return (200, ["assign_version": assignVersion, "points": rows, "rovers": []])
            case ("GET", "/v1/sites/S-1/pack"):
                return (200, ["files": []])
            case ("POST", "/v1/sites/S-1/manifest"):
                posts.append("manifest")
                postedManifest = b
                if conflictOnce { conflictOnce = false; manifestVersion += 1; return (409, ["error": "version_mismatch"]) }
                guard (b?["base_version"] as? Int) == manifestVersion else { return (409, ["error": "version_mismatch"]) }
                points = b?["points"] as? [[String: Any]] ?? points
                if let c = b?["criteria"] as? [String: Any] { criteria = c }
                if let s = b?["settings"] as? [String: Any] { settings = s }
                manifestVersion += 1
                return (200, ["version": manifestVersion, "manifest_sha256": "ab", "points_reset": 0])
            case ("PUT", "/v1/sites/S-1/assignments"):
                posts.append("assign")
                postedAssign = b
                guard (b?["base_version"] as? Int) == assignVersion else { return (409, ["error": "version_mismatch"]) }
                assigned = [:]
                if let assign = b?["assign"] as? [String: [String]] {
                    for (rover, pids) in assign { for pid in pids { assigned[pid] = rover } }
                }
                assignVersion += 1
                return (200, ["version": assignVersion])
            default:
                return (404, ["error": "no_route"])
            }
        }
    }

    func make(_ site: Site) async -> AdvanceStore {
        StubServer.set(site.handle)
        let store = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock())
        await store.open(siteID: "S-1")
        return store
    }

    func testOpenLoadsManifestPointsWhenPIDDiffersFromName() async throws {
        let site = Site(pidDiffers: true)
        let store = await make(site)
        XCTAssertEqual(store.points.plan.map(\.name).sorted(), ["Q1", "Q2"])
        XCTAssertEqual(store.points.plan.map(\.pid).sorted(), ["uuid-p1", "uuid-p2"])
        XCTAssertEqual(store.assignment.rover(of: "Q1"), "R01")
        XCTAssertEqual(store.assignment.points(of: "R01"), ["Q1"])
        try store.assignment.assign(["Q2"], to: "R02")
        let saved = await store.assignment.save()
        XCTAssertTrue(saved, store.assignment.message ?? "")
        XCTAssertEqual(site.postedAssign?["assign"] as? [String: [String]], ["R01": ["uuid-p1"], "R02": ["uuid-p2"]])
    }

    func testMissingManifestDoesNotCrash() async {
        let site = Site(); site.missingManifest = true
        let store = await make(site)
        XCTAssertNotNil(store.board)
        XCTAssertTrue(store.points.plan.isEmpty)
    }

    func testReloadKeepsUnsavedDraft() async throws {
        let site = Site(pidDiffers: true)
        let store = await make(site)
        try store.assignment.assign(["Q2"], to: "R02")
        XCTAssertTrue(store.assignment.isDirty)
        site.lock.lock(); site.manifestVersion = 3; site.points.append(["pid": "uuid-p3", "name": "Q3", "work_class": "stakeout", "n": 12.0, "e": 22.0]); site.lock.unlock()
        await store.refreshPlanFromManifest()
        XCTAssertEqual(store.assignment.rover(of: "Q2"), "R02", "未保存の下書きを消さない")
        XCTAssertTrue(store.points.plan.contains { $0.name == "Q3" })
    }

    func testPublishKeepsPointsCriteriaSettingsAndUsesRealUUID() async throws {
        let site = Site(pidDiffers: true)
        StubServer.set(site.handle)
        let cmd = StubServer.commander()
        try await cmd.adoptSite("S-1")
        _ = try await cmd.loadAssignments()
        let identity = NewPointObservation.nextIdentity(
            existingPIDs: ["uuid-p1", "uuid-p2"], existingNames: ["Q1", "Q2"],
            existingUUIDs: ["11111111-1111-4111-8111-111111111111"])
        XCTAssertTrue(NewPointObservation.isRealUUID(identity.bookUUID))
        XCTAssertNotEqual(PointName.key(identity.bookUUID), PointName.key(identity.pid))
        XCTAssertNotEqual(identity.bookUUID, identity.pid)
        let sent = try await NewPointObservation.publishAndAssign(
            commander: cmd, identity: identity, latitude: 35.1, longitude: 137.1,
            northing: 30, easting: 40, rover: "R02",
            currentAssign: ["R01": ["uuid-p1"]])
        XCTAssertEqual(site.posts, ["manifest", "assign"], "目録のあとで割り振る")
        let posted = site.postedManifest ?? [:]
        let points = posted["points"] as? [[String: Any]] ?? []
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0]["pid"] as? String, "uuid-p1")
        XCTAssertEqual(points[1]["pid"] as? String, "uuid-p2")
        let added = points[2]
        XCTAssertEqual(added["pid"] as? String, sent.identity.pid)
        XCTAssertEqual(added["name"] as? String, sent.identity.name)
        XCTAssertEqual(added["uuid"] as? String, sent.identity.bookUUID)
        XCTAssertTrue(NewPointObservation.isRealUUID(added["uuid"] as? String ?? ""))
        XCTAssertNotEqual(added["uuid"] as? String, added["pid"] as? String)
        XCTAssertEqual(added["work_class"] as? String, "newpoint")
        XCTAssertNil(added["h"])
        XCTAssertEqual(posted["crs_version"] as? Int, 3)
        let settings = posted["settings"] as? [String: Any]
        XCTAssertEqual(settings?["keep_me"] as? String, "yes")
        let byClass = (settings?["design_tolerance"] as? [String: Any])?["by_class"] as? [String: Any]
        XCTAssertTrue(byClass?["newpoint"] is NSNull)
        let classes = (posted["criteria"] as? [String: Any])?["classes"] as? [String: Any]
        XCTAssertNotNil(classes?["stakeout"])
        let neu = classes?["newpoint"] as? [String: Any]
        XCTAssertEqual((neu?["h_m"] as? NSNumber)?.doubleValue, 0.02)
        let assign = site.postedAssign?["assign"] as? [String: [String]] ?? [:]
        XCTAssertEqual(assign["R01"], ["uuid-p1"])
        XCTAssertEqual(assign["R02"], [sent.identity.pid])
    }

    func testPublishRetriesAfterVersionMismatch() async throws {
        let site = Site(pidDiffers: true)
        site.conflictOnce = true
        StubServer.set(site.handle)
        let cmd = StubServer.commander()
        try await cmd.adoptSite("S-1")
        _ = try await cmd.loadAssignments()
        let identity = NewPointObservation.Identity(pid: "NP1", name: "NP1", bookUUID: "33333333-3333-4333-8333-333333333333")
        _ = try await NewPointObservation.publishAndAssign(
            commander: cmd, identity: identity, latitude: 35.1, longitude: 137.1,
            northing: 30, easting: 40, rover: "R01", currentAssign: ["R01": ["uuid-p1"]])
        XCTAssertGreaterThanOrEqual(site.posts.filter { $0 == "manifest" }.count, 2)
        XCTAssertEqual(site.posts.last, "assign")
    }

    func testMeasuredFixIsOptionalAndReplacesSamePID() async {
        XCTAssertNil(MeasuredFix.parse(nil))
        XCTAssertNil(MeasuredFix.parse(["obs_id": "x"]))
        let parsed = MeasuredFix.parse(["obs_id": "o1", "n": 1.5, "e": 2.5, "h": 9.0, "h_kind": "ellipsoidal", "lat": 35.0, "lon": 137.0, "at": "t"])
        XCTAssertEqual(parsed?.n, 1.5)
        XCTAssertEqual(parsed?.h, 9.0)

        let site = Site(pidDiffers: false)
        let store = await make(site)
        store.newPointObservationEnabled = true
        store.startNewPointObservation()
        store.placeProvisionalPoint(latitude: 35.0, longitude: 137.0)
        let pending = store.pendingNewPoint
        XCTAssertNotNil(pending)
        XCTAssertEqual(pending?.newPointPhase, "provisional")
        let tapN = pending?.northing
        site.lock.lock()
        site.points.append(["pid": pending!.pid, "name": pending!.name, "work_class": "newpoint",
                            "n": pending!.northing as Any, "e": pending!.easting as Any])
        site.lastMeasured[pending!.pid] = ["obs_id": "m1", "n": (tapN ?? 0) + 2.4, "e": (pending?.easting ?? 0) + 1.1, "h": 91.35]
        site.lock.unlock()
        (store.clock as! ManualClock).advance(3)
        await store.tick()
        let updated = store.points.plan.first { $0.pid == pending?.pid }
        XCTAssertEqual(updated?.name, pending?.name)
        XCTAssertEqual(updated?.pid, pending?.pid)
        XCTAssertEqual(updated?.newPointPhase, "measured")
        XCTAssertEqual(updated?.height, 91.35)
        XCTAssertEqual(updated?.provisionalNorthing, pending?.provisionalNorthing)
        XCTAssertNotEqual(updated?.northing, tapN)
    }

    func testProductionFlagStaysOffAndDoesNotSend() async {
        let site = Site()
        let store = await make(site)
        XCTAssertFalse(store.newPointObservationEnabled)
        store.startNewPointObservation()
        XCTAssertEqual(store.newPointMessage, AdvanceStoreError.newPointDisabled.message)
        store.placeProvisionalPoint(latitude: 35.0, longitude: 137.0)
        XCTAssertNil(store.pendingNewPoint)
        let sent = await store.sendNewPointOrder()
        XCTAssertFalse(sent)
        XCTAssertTrue(site.posts.isEmpty)
    }

    func testDemoWalksToTappedPointAndSettlesMeasured() async {
        let session = CommandTowerDemoSession()
        CommandTowerDemoGateway.server = session.server
        await session.bootstrap()
        let store = session.store
        XCTAssertTrue(store.newPointObservationEnabled)
        XCTAssertEqual(store.points.plan.count, 12)
        store.startNewPointObservation()
        store.placeProvisionalPoint(latitude: CommandTowerDemoSite.originLatitude, longitude: CommandTowerDemoSite.originLongitude)
        guard let pending = store.pendingNewPoint else { return XCTFail("仮の点が無い") }
        XCTAssertTrue(NewPointObservation.isRealUUID(pending.bookUUID ?? ""))
        store.newPointRover = "R01"
        let sent = await store.sendNewPointOrder()
        XCTAssertTrue(sent, store.newPointMessage ?? "")
        let live = store.points.plan.first { $0.name == pending.name } ?? pending
        let deadline = Date().addingTimeInterval(60)
        var settled = false
        while Date() < deadline {
            session.ingest()
            await store.tick()
            if store.points.plan.first(where: { $0.pid == live.pid || $0.name == pending.name })?.newPointPhase == "measured" {
                settled = true
                break
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let states = session.server.reply(method: "GET", path: "/v1/sites/DEMO/points", body: nil)
        let rows = (states.json as? [String: Any])?["points"] as? [[String: Any]] ?? []
        let row = rows.first { ($0["pid"] as? String) == live.pid || ($0["name"] as? String) == pending.name }
        XCTAssertNotNil(row?["last_measured"], "デモは実測値を返す")
        XCTAssertEqual(row?["last_verdict"] as? String, "pass", "仮の位置とのずれでは不合格にしない")
        XCTAssertTrue(settled, "同じ pid のまま実測へ置き換わらない")
        let after = store.points.plan.first { $0.pid == live.pid || $0.name == pending.name }
        XCTAssertEqual(after?.name, pending.name)
        XCTAssertEqual(after?.pid, live.pid)
        XCTAssertEqual(after?.height, 91.35)
        XCTAssertNotEqual(after?.northing, pending.provisionalNorthing)
        XCTAssertEqual(after?.provisionalNorthing, pending.provisionalNorthing)
    }
}

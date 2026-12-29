import XCTest
import Foundation
import SurveyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

/// iPhone 子機の誘導：承認 → パック → 割り振り → 観測の送信、と音の知らせ。
@MainActor
final class ChildGuideTests: XCTestCase {
    final class Srv: @unchecked Sendable {
        let lock = NSLock()
        var approved = false
        var items: [[String: Any]] = [["pid": "P1", "state": "assigned", "attempt": 0, "assignment_id": "A-1"],
                                      ["pid": "P2", "state": "assigned", "attempt": 0, "assignment_id": "A-2"]]
        var verdict = "pass"
        let manifest = FieldQATests.manifestJSON()
        func handle(_ m: String, _ p: String, _ b: [String: Any]?) -> (Int, Any) {
            lock.lock(); defer { lock.unlock() }
            switch (m, p) {
            case ("GET", "/v1/me"):
                return approved ? (200, ["mode": "child", "site_id": "S-1", "site_no": "123456", "rover_no": "R02", "crs": "JGD2011/6"] as [String: Any])
                                : (200, ["mode": "standalone"] as [String: Any])
            case ("GET", "/v1/sites/S-1/manifest"): return (200, ["version": 3, "manifest_json": manifest.0, "manifest_sha256": manifest.1] as [String: Any])
            case ("GET", "/v1/sites/S-1/assignment"):
                return (200, ["rover_no": "R02", "version": 4, "pack_version": 3, "crs": "JGD2011/6", "items": items] as [String: Any])
            case ("POST", "/v1/sites/S-1/results"):
                if verdict == "pass" { items = items.map { var x = $0; if x["pid"] as? String == b?["point_id"] as? String { x["state"] = "passed" }; return x } }
                else { items = items.map { var x = $0; if x["pid"] as? String == b?["point_id"] as? String { x["attempt"] = 1 }; return x } }
                return (200, ["verdict": verdict, "reasons": verdict == "pass" ? [String]() : ["h_acc"], "state": verdict == "pass" ? "passed" : "assigned",
                              "pack_version": 3, "stage": "final"] as [String: Any])
            default: return (200, ["ok": true] as [String: Any])
            }
        }
    }

    func make(_ srv: Srv) -> (ChildGuideStore, () -> [ChildGuideStore.Cue]) {
        StubServer.set(srv.handle)
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let c = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c1", token: { "t" }), session: URLSession(configuration: cfg))
        let s = ChildGuideStore(child: Child(client: c))
        var cues: [ChildGuideStore.Cue] = []
        s.onCue = { cues.append($0) }
        return (s, { cues })
    }

    static func manifest(crs: String) -> (String, String) {
        let base = FieldQATests.manifestJSON()
        var object = (try! JSONSerialization.jsonObject(with: Data(base.0.utf8))) as! [String: Any]
        object["crs"] = crs
        let text = String(data: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), encoding: .utf8)!
        return (text, SHA256Hex.of(Data(text.utf8)))
    }

    func obs(_ id: String, pid: String) -> CommonObservation {
        CommonObservation(obsID: id, siteID: "S-1", pointID: pid, packVersion: 3, workClass: "stakeout",
                          observedAt: Date(timeIntervalSince1970: 1_800_000_000), durationS: 20, solution: "fix",
                          fixRatio: 1, pdop: 1.5, sats: 15, hAccM: 0.01, vAccM: 0.008)
    }

    func testWaitsForApprovalThenGuides() async {
        let srv = Srv(); let (s, cues) = make(srv)
        await s.refresh()
        XCTAssertEqual(s.phase, .waitingApproval, "承認前は誘導しない")
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/manifest"), 0)
        srv.lock.lock(); srv.approved = true; srv.lock.unlock()
        await s.refresh()
        XCTAssertEqual(s.phase, .guiding)
        XCTAssertEqual(s.roverNo, "R02"); XCTAssertEqual(s.siteNo, "123456")
        XCTAssertEqual(s.rows.map(\.name), ["No.1", "No.2"], "点名は現場パックから")
        XCTAssertEqual(s.target?.pid, "P1")
        XCTAssertEqual(cues(), [.newPoint("No.1")], "初回は新しい点の音を1回だけ")
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/manifest/ack"), 1, "ack が通ってから割り振りを取る")
    }

    func testPassMovesToNextAndFailAsksResurvey() async {
        let srv = Srv(); srv.approved = true
        let (s, cues) = make(srv)
        await s.refresh()
        let ok = await s.submit(obs("o1", pid: "P1"))
        XCTAssertTrue(ok); XCTAssertEqual(s.message, "合格です")
        XCTAssertEqual(s.target?.pid, "P2", "合格したら次の点へ")
        srv.lock.lock(); srv.verdict = "fail"; srv.lock.unlock()
        _ = await s.submit(obs("o2", pid: "P2"))
        XCTAssertTrue(s.message?.hasPrefix("不合格です") ?? false)
        XCTAssertTrue(cues().contains(.resurvey("No.2")), "不合格で測り直しの音")
        XCTAssertTrue(s.rows.first { $0.pid == "P2" }?.needsResurvey ?? false)
    }

    func testDiffCues() {
        func row(_ p: String, _ st: String = "assigned", _ a: Int = 0) -> ChildGuideStore.Row {
            .init(pid: p, name: p, state: st, attempt: a, n: nil, e: nil, lat: nil, lon: nil, workClass: "stakeout")
        }
        let old = [row("P1"), row("P2")]
        XCTAssertEqual(ChildGuideStore.diff(old: old, new: [row("P1"), row("P3")]), [.newPoint("P3"), .pointRemoved("P2")])
        XCTAssertEqual(ChildGuideStore.diff(old: old, new: [row("P1", "passed"), row("P2")]), [], "合格で外れても音は出さない")
        XCTAssertEqual(ChildGuideStore.diff(old: old, new: [row("P1", "assigned", 1), row("P2")]), [.resurvey("P1")])
    }

    func testFixLostWarningOnceAfter30Seconds() async {
        let srv = Srv(); srv.approved = true
        let (s, cues) = make(srv)
        await s.refresh()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        s.noteFix(false, at: t)
        s.noteFix(false, at: t.addingTimeInterval(29))
        XCTAssertFalse(cues().contains(.fixLostWarning))
        s.noteFix(false, at: t.addingTimeInterval(30))
        s.noteFix(false, at: t.addingTimeInterval(45))
        XCTAssertEqual(cues().filter { $0 == .fixLostWarning }.count, 1, "警告は1回だけ")
        s.noteFix(true, at: t.addingTimeInterval(50))
        s.noteFix(false, at: t.addingTimeInterval(51))
        s.noteFix(false, at: t.addingTimeInterval(81))
        XCTAssertEqual(cues().filter { $0 == .fixLostWarning }.count, 2, "FIX が戻ってからまた切れたら、もう一度")
    }

    func testRefusedWithoutSeat() async {
        StubServer.set { _, _, _ in (403, ["error": "no_seat"]) }
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let c = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c1", token: { "t" }), session: URLSession(configuration: cfg))
        let s = ChildGuideStore(child: Child(client: c))
        await s.refresh()
        XCTAssertEqual(s.phase, .refused("この端末にスタンダードの席がありません"))
    }

    func testRequiredSecondsUsesCriteria() async {
        let srv = Srv(); srv.approved = true
        let (s, _) = make(srv)
        await s.refresh()
        let row = s.rows[0]
        let want = s.manifest?.criteria.classes["stakeout"]?.minDurationS ?? 10
        XCTAssertEqual(s.requiredSeconds(for: row), want)
    }

    func testQueuedObservationSurvivesGuideCloseAndResendsOnce() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("child-q-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        StubServer.set { method, path, _ in
            if method == "POST", path.hasSuffix("/results") { return (503, ["error": "down"] as [String: Any]) }
            return (200, ["ok": true] as [String: Any])
        }
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let client = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c1", token: { "t" }), session: URLSession(configuration: cfg))
        let first = Child(client: client, queue: OfflineQueue(file: file))
        let body = try JSONSerialization.data(withJSONObject: ["obs_id": "keep-1"])
        await first.queue.push(.init(path: "/v1/sites/S-1/results", body: body, idem: "res:keep-1"))
        await first.queue.push(.init(path: "/v1/sites/S-1/results", body: body, idem: "res:keep-1"))
        let queued = await first.queue.count
        XCTAssertEqual(queued, 1)

        let again = Child(client: client, queue: OfflineQueue(file: file))
        let restored = await again.queue.count
        XCTAssertEqual(restored, 1, "画面を閉じても貯めた観測は残る")

        StubServer.set { _, _, _ in (200, ["ok": true] as [String: Any]) }
        let sent = await again.queue.flush(client).sent
        XCTAssertEqual(sent, 1)
        let leftover = await again.queue.count
        XCTAssertEqual(leftover, 0)
        let third = Child(client: client, queue: OfflineQueue(file: file))
        let empty = await third.queue.count
        XCTAssertEqual(empty, 0, "送った観測は開き直しても残らない")
        let resent = await third.queue.flush(client).sent
        XCTAssertEqual(resent, 0, "送り直しても二重にしない")
    }

    func testStatusSendsWhileParticipatingAndStopsOnBreak() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ChildGuideStatus.shouldSend(guiding: true, paused: false, last: nil, now: t))
        XCTAssertFalse(ChildGuideStatus.shouldSend(guiding: true, paused: true, last: nil, now: t), "休憩中は送らない")
        XCTAssertFalse(ChildGuideStatus.shouldSend(guiding: false, paused: false, last: nil, now: t))
        XCTAssertFalse(ChildGuideStatus.shouldSend(guiding: true, paused: false, last: t, now: t.addingTimeInterval(9)))
        XCTAssertTrue(ChildGuideStatus.shouldSend(guiding: true, paused: false, last: t, now: t.addingTimeInterval(10)))
        XCTAssertFalse(ChildGuideStatus.shouldSend(guiding: true, paused: true, last: t, now: t.addingTimeInterval(10)))
    }

    func testChildGeoidUsesListedRadius() async throws {
        var busyLeft = 1
        StubServer.set { method, path, _ in
            if method == "GET", path.hasSuffix("/crs/geoids") {
                return (200, Data(#"{"schema":"artsx-geoid-index/1","geoids":[{"id":"jp_point","name":"試験ジオイド","country":"JP","area":[120,20,150,50],"radiusKm":0.5}]}"#.utf8))
            }
            if method == "GET", path.contains("/crs/geoids/") {
                if busyLeft > 0 { busyLeft -= 1; return (503, Data()) }
                return (200, Data(#"{"schema":"artsx-geoid/1","name":"試験","lat0":34.9,"lon0":138.9,"dlat":0.2,"dlon":0.2,"nlat":2,"nlon":2,"unit":0.0001,"values":[360000,360000,360000,360000]}"#.utf8))
            }
            return (404, ["error": "no_route"] as [String: Any])
        }
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let client = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c-geoid", token: { "t" }), session: URLSession(configuration: cfg))
        let store = ChildGuideStore(child: Child(client: client))
        store.geoidRetryNanoseconds = 0
        let grid = await store.fetchGeoid(ref: CrsGeoidRef(id: "jp_point", name: "試験ジオイド"), latitude: 35.0, longitude: 139.0)
        XCTAssertNotNil(grid, "1点ずつの配布元でも、準備中のあと標高の格子が取れる")
        let clip = StubServer.hits.last { $0.path.contains("/clip") }
        XCTAssertEqual(clip?.query, "w=138.994&s=34.995&e=139.006&n=35.005", "一覧の radiusKm で狭く聞く")
        XCTAssertGreaterThanOrEqual(StubServer.hits.filter { $0.path.contains("/clip") }.count, 2, "503 のあと聞き直す")
    }

    func testWorldSiteChecksCrsAndPlacesObservation() async throws {
        WorldSiteCRS.forget()
        defer { WorldSiteCRS.forget() }
        let label = "artsx-crs/1:EPSG:3123:v1"
        let manila = #"{"schema":"artsx-crs/1","id":10000001,"epsg":3123,"name":"PRS92 / Philippines zone 3","country":"PH","datum":"Philippine Reference System 1992","axes":"EN","proj":{"m":"tm","p":{"lat0":0,"lon0":121,"k0":0.99995,"fe":500000,"fn":0},"ell":[6378206.4,294.9786982138982],"unit":1},"datumOp":{"op":15708,"name":"PRS92 to WGS 84 (1)","accM":0.05,"p":[-127.62,-67.24,-47.04,-3.068,4.903,1.578,-1.06]},"refH":60,"gnssFrame":"ITRF2020","geoid":null,"calib":null}"#
        let worldManifest = Self.manifest(crs: label)
        StubServer.set { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/me"):
                return (200, ["mode": "child", "site_id": "S-1", "site_no": "123456", "rover_no": "R02", "crs": label] as [String: Any])
            case ("GET", "/v1/sites/S-1/manifest"):
                return (200, ["version": 3, "manifest_json": worldManifest.0, "manifest_sha256": worldManifest.1] as [String: Any])
            case ("GET", "/v1/sites/S-1/assignment"):
                return (200, ["rover_no": "R02", "version": 4, "pack_version": 3, "crs": label, "items": [["pid": "P1", "state": "assigned", "attempt": 0, "assignment_id": "A-1"]]] as [String: Any])
            case ("GET", "/v1/sites/S-1/crs"):
                return (200, ["site_id": "S-1", "version": 1, "label": label, "sha256": SHA256Hex.of(Data(manila.utf8)), "crs_json": manila] as [String: Any])
            default:
                return (200, ["ok": true] as [String: Any])
            }
        }
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let client = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c-world", token: { "t" }), session: URLSession(configuration: cfg))
        let store = ChildGuideStore(child: Child(client: client))
        await store.refresh()
        XCTAssertEqual(store.phase, .guiding)
        XCTAssertEqual(store.siteDefinition?.name, "PRS92 / Philippines zone 3")
        XCTAssertEqual(StubServer.count("GET", "/v1/sites/S-1/crs"), 1)
        var observation = obs("w1", pid: "P1")
        observation.lat = 14.6; observation.lon = 121.0; observation.ellH = 20
        let placed = await store.place(observation, point: store.manifest?.point("P1"))
        let want = try XCTUnwrap(SiteCrs(JSONDecoder().decode(SiteCrsDefinition.self, from: Data(manila.utf8))).forward(latitude: 14.6, longitude: 121.0, height: 20))
        XCTAssertEqual(try XCTUnwrap(placed?.n), want.north, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(placed?.e), want.east, accuracy: 1e-6)
        XCTAssertEqual(placed?.h, want.height)
        XCTAssertEqual(placed?.toJSON()["h"] as? Double, want.height)
    }

    func testWorldSiteStopsWhenCrsLabelDiffers() async {
        WorldSiteCRS.forget()
        defer { WorldSiteCRS.forget() }
        let label = "artsx-crs/1:EPSG:3123:v1"
        let other = "artsx-crs/1:EPSG:3123:v2"
        let manila = #"{"schema":"artsx-crs/1","id":10000001,"epsg":3123,"name":"PRS92 / Philippines zone 3","country":"PH","datum":"Philippine Reference System 1992","axes":"EN","proj":{"m":"tm","p":{"lat0":0,"lon0":121,"k0":0.99995,"fe":500000,"fn":0},"ell":[6378206.4,294.9786982138982],"unit":1},"datumOp":{"op":15708,"name":"PRS92 to WGS 84 (1)","accM":0.05,"p":[-127.62,-67.24,-47.04,-3.068,4.903,1.578,-1.06]},"refH":60,"gnssFrame":"ITRF2020","geoid":null,"calib":null}"#
        let world = Self.manifest(crs: label)
        let text = world.0
        let hash = world.1
        StubServer.set { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/me"):
                return (200, ["mode": "child", "site_id": "S-1", "site_no": "123456", "rover_no": "R02", "crs": label] as [String: Any])
            case ("GET", "/v1/sites/S-1/manifest"):
                return (200, ["version": 3, "manifest_json": text, "manifest_sha256": hash] as [String: Any])
            case ("GET", "/v1/sites/S-1/assignment"):
                return (200, ["rover_no": "R02", "version": 4, "pack_version": 3, "crs": label, "items": []] as [String: Any])
            case ("GET", "/v1/sites/S-1/crs"):
                return (200, ["site_id": "S-1", "version": 2, "label": other, "sha256": SHA256Hex.of(Data(manila.utf8)), "crs_json": manila] as [String: Any])
            default:
                return (200, ["ok": true] as [String: Any])
            }
        }
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let client = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c-mismatch", token: { "t" }), session: URLSession(configuration: cfg))
        let store = ChildGuideStore(child: Child(client: client))
        await store.refresh()
        XCTAssertNotEqual(store.phase, .guiding)
        XCTAssertEqual(store.crsProblem, "座標系の設定が食い違っています。司令塔に現場パックの出し直しを頼んでください。")
    }

    func testClosedSiteClearsChildState() async {
        let srv = Srv(); srv.approved = true
        let (store, _) = make(srv)
        await store.refresh()
        XCTAssertEqual(store.phase, .guiding)
        XCTAssertEqual(store.siteID, "S-1")
        srv.lock.lock(); srv.approved = false; srv.lock.unlock()
        await store.refresh()
        XCTAssertEqual(store.phase, .refused("この現場は閉じられました"))
        XCTAssertNil(store.siteID)
        XCTAssertTrue(store.rows.isEmpty)
    }

    func testMissingAssignedPIDReloadsManifestEvenIfVersionSame() async {
        let srv = Srv(); srv.approved = true
        srv.items.append(["pid": "NP-NEW", "state": "assigned", "attempt": 0, "assignment_id": "A-9"])
        let (s, _) = make(srv)
        await s.refresh()
        XCTAssertEqual(s.phase, .guiding)
        let firstManifest = StubServer.count("GET", "/v1/sites/S-1/manifest")
        XCTAssertGreaterThanOrEqual(firstManifest, 1)
        // 版は同じまま、割り振りに手元に無い pid が来る。
        srv.lock.lock()
        srv.items = [["pid": "NP-NEW", "state": "assigned", "attempt": 0, "assignment_id": "A-9"]]
        srv.lock.unlock()
        await s.loadAssignment(site: "S-1")
        XCTAssertGreaterThan(StubServer.count("GET", "/v1/sites/S-1/manifest"), firstManifest, "版が同じでも目録を取り直す")
        XCTAssertEqual(s.rows.map(\.pid), ["NP-NEW"])
    }

    /// 業務口は base の道（/field）の後ろにつなぐ。relativeTo だと /field が消えていた。
    func testGatewayKeepsBasePath() {
        for base in ["https://x.invalid/field", "https://x.invalid/field/"] {
            let c = GatewayClient(config: GatewayConfig(baseURL: URL(string: base)!, deviceID: "d", token: { "t" }))
            XCTAssertEqual(c.makeRequest("GET", "/v1/me").url?.absoluteString, "https://x.invalid/field/v1/me")
            XCTAssertEqual(c.makeRequest("GET", "v1/me").url?.absoluteString, "https://x.invalid/field/v1/me")
        }
    }
}

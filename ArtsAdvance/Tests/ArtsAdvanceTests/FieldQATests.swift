import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

/// 版・判定基準・共通観測形式・換算・再観測の条件（設計 docs/設計_アーツX_版管理と自動再割当_2026-12-15.md）。
final class FieldQATests: XCTestCase {
    static let vectors: [String: Any] = {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/artsx_qa_vectors.json")
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]
    }()

    // MARK: 3言語共通の試験データ
    func testNormalizeVectors() throws {
        let cases = Self.vectors["normalize"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 12)
        for c in cases {
            let raw = c["raw"] as! [String: Any], rule = AccuracyRule(json: c["rule"] as! [String: Any]), want = c["expect"] as! [String: Any]
            let r = try AccuracyNormalizer.normalize(rawH: (raw["h"] as? NSNumber)?.doubleValue, rawV: (raw["v"] as? NSNumber)?.doubleValue,
                                                     solution: c["solution"] as! String, hdop: (c["hdop"] as? NSNumber)?.doubleValue, rule: rule)
            XCTAssertEqual(r.h, (want["h_acc_m"] as! NSNumber).doubleValue, c["name"] as! String)
            XCTAssertEqual(r.v, (want["v_acc_m"] as! NSNumber).doubleValue, c["name"] as! String)
        }
    }
    func testJudgeVectors() {
        let crit = QACriteria(json: Self.vectors["criteria"] as! [String: Any])
        let cases = Self.vectors["judge"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 11)
        for c in cases {
            let v = QAJudge.evaluate(c["obs"] as! [String: Any], workClass: c["work_class"] as! String, criteria: crit)
            XCTAssertEqual(v.pass, c["expect_pass"] as! Bool, c["name"] as! String)
            XCTAssertEqual(v.reasons, c["expect_reasons"] as! [String], c["name"] as! String)
        }
    }
    func testTimingVectors() {
        let crit = QACriteria(json: Self.vectors["criteria"] as! [String: Any])
        let cases = Self.vectors["timing"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 10)
        for c in cases {
            let name = c["name"] as! String, o = c["obs"] as! [String: Any], want = c["expect"] as! [String: Any]
            XCTAssertEqual(QATiming.duration(o), (want["duration_s"] as? NSNumber)?.doubleValue, name)
            XCTAssertEqual(QATiming.start(o).map { CommonObservation.isoFormatter.string(from: $0) }, want["start"] as? String, name)
            let v = QAJudge.evaluate(o, workClass: c["work_class"] as! String, criteria: crit)
            XCTAssertEqual(v.pass, want["pass"] as! Bool, name)
            XCTAssertEqual(v.reasons, want["reasons"] as! [String], name)
            let r = QATiming.refusal(o, conditions: ResurveyConditions(json: c["conditions"] as? [String: Any]))
            XCTAssertEqual(r.map { "\($0)" }, want["refusal"] as? String, name)
        }
    }
    func testWindowVectors() {
        let cases = Self.vectors["window"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 5)
        let iso = CommonObservation.isoFormatter
        for c in cases {
            let name = c["name"] as! String, want = c["expect"] as! [String: Any]
            var w = ObservationWindow()
            w.begin(at: iso.date(from: c["started_at"] as! String)!)
            for p in c["epochs"] as! [[String: Any]] {
                w.observe(t: iso.date(from: p["t"] as! String)!, solution: p["solution"] as! String, pdop: (p["pdop"] as? NSNumber)?.doubleValue)
            }
            let span = w.end(at: iso.date(from: c["ended_at"] as! String)!)!
            XCTAssertEqual(span.epochs, (want["epochs"] as! NSNumber).intValue, name)
            XCTAssertEqual(span.fixRatio, (want["fix_ratio"] as? NSNumber)?.doubleValue, name)
            XCTAssertEqual(span.pdopMax, (want["pdop_max"] as? NSNumber)?.doubleValue, name)
            XCTAssertEqual(span.durationS, (want["duration_s"] as? NSNumber)?.doubleValue, name)
            XCTAssertFalse(w.isOpen, name)
        }
    }
    func testWindowNeedsBeginAndOrder() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var w = ObservationWindow()
        XCTAssertNil(w.end(at: t), "開始を押していなければ終了は無い")
        w.observe(t: t, solution: "fix", pdop: 1)
        w.begin(at: t.addingTimeInterval(10)); XCTAssertTrue(w.isOpen)
        w.observe(t: t.addingTimeInterval(9), solution: "float", pdop: 9)
        XCTAssertNil(w.end(at: t.addingTimeInterval(5)), "終了が開始より前なら記録しない")
        XCTAssertFalse(w.isOpen)
    }
    func testCommonObservationSpan() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var w = ObservationWindow(); w.begin(at: t0)
        for i in 0...11 { w.observe(t: t0.addingTimeInterval(Double(i)), solution: i == 3 ? "float" : "fix", pdop: i == 7 ? 2.4 : 1.2) }
        let span = w.end(at: t0.addingTimeInterval(12))!
        var o = CommonObservation(obsID: "o1", siteID: "S-1", pointID: "P1", packVersion: 3, workClass: "stakeout", observedAt: t0, durationS: 0, solution: "fix")
        o.apply(span: span)
        let j = o.toJSON()
        XCTAssertEqual(j["started_at"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertEqual(j["ended_at"] as? String, "2027-01-15T08:00:12Z")
        XCTAssertEqual(j["observed_at"] as? String, "2027-01-15T08:00:12Z", "観測時刻は終了の時刻")
        XCTAssertEqual(j["duration_s"] as? Double, 12, "秒は開始と終了から出す")
        XCTAssertEqual(j["fix_ratio"] as? Double, 0.9167); XCTAssertEqual(j["pdop"] as? Double, 2.4)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(j))
        let old = CommonObservation(obsID: "o2", siteID: "S-1", pointID: "P1", packVersion: 3, workClass: "stakeout", observedAt: t0, durationS: 12, solution: "fix").toJSON()
        XCTAssertNil(old["started_at"], "欄が無ければ書かない（古い形のまま）"); XCTAssertNil(old["ended_at"])
    }
    func testUnknownDefinitionIsRefused() {
        XCTAssertThrowsError(try AccuracyNormalizer.normalize(rawH: 0.01, rawV: nil, solution: "fix", hdop: nil, rule: AccuracyRule(hDef: "cep99")))
        XCTAssertThrowsError(try AccuracyNormalizer.normalize(rawH: nil, rawV: nil, solution: "fix", hdop: nil, rule: .generic))
    }
    func testSolutionMapping() {
        XCTAssertEqual(CommonObservation.solution(fromFixQuality: "rtkFix"), "fix")
        XCTAssertEqual(CommonObservation.solution(fromFixQuality: "float"), "float")
        XCTAssertEqual(CommonObservation.solution(fromFixQuality: "dgps"), "dgnss")
        XCTAssertEqual(CommonObservation.solution(fromFixQuality: "clas"), "single", "CLAS の収束は FIX ではない")
        XCTAssertEqual(CommonObservation.solution(fromFixQuality: "none"), "none")
    }
    func testCommonObservationJSON() throws {
        var o = CommonObservation(obsID: "o1", siteID: "S-1", pointID: "P1", packVersion: 3, workClass: "stakeout",
                                  observedAt: Date(timeIntervalSince1970: 1_800_000_000), durationS: 12, solution: "fix", fixRatio: 1, pdop: 1.6, sats: 18)
        try o.applyAccuracy(rawH: 0.01, rawV: 0.015, hdop: 0.7, rule: AccuracyRule(hDef: "sigma_axis"), source: "gst")
        let j = o.toJSON()
        XCTAssertEqual(j["format"] as? String, "artsx-obs/1"); XCTAssertEqual(j["acc_basis"] as? String, "artsx-acc/1")
        XCTAssertEqual(j["h_acc_m"] as? Double, 0.0141); XCTAssertEqual(j["v_acc_m"] as? Double, 0.015)
        XCTAssertEqual(j["observed_at"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertEqual((j["raw_acc"] as? [String: Any])?["h_def"] as? String, "sigma_axis")
        for k in ["solution", "fix_ratio", "pdop", "h_acc_m", "v_acc_m", "duration_s"] { XCTAssertNotNil(j[k], k) }
        XCTAssertTrue(JSONSerialization.isValidJSONObject(j))
    }

    // MARK: 目録の指紋
    static func manifestJSON(version: Int = 3, files: [[String: Any]] = [], points: [[String: Any]]? = nil) -> (String, String) {
        let m: [String: Any] = ["format": "artsx-pack/1", "site_id": "S-1", "version": version, "crs": "JGD2011/6",
                                "criteria": Self.vectors["criteria"]!, "settings": ["fix_loss_s": 60, "comm_loss_s": 180, "resurvey_gap_s": 600],
                                "points": points ?? [["pid": "P1", "name": "No.1", "work_class": "stakeout", "n": 1.0, "e": 2.0],
                                                     ["pid": "P2", "name": "No.2", "work_class": "rough", "lat": 30.0, "lon": 135.0]],
                                "files": files]
        let s = String(data: try! JSONSerialization.data(withJSONObject: m, options: [.sortedKeys]), encoding: .utf8)!
        return (s, SHA256Hex.of(Data(s.utf8)))
    }
    func testManifestFingerprint() throws {
        let (s, h) = Self.manifestJSON()
        let m = try PackManifest.verify(manifestJSON: s, sha256: h)
        XCTAssertEqual(m.version, 3); XCTAssertEqual(m.points.count, 2); XCTAssertEqual(m.criteria.criteriaVersion, 1)
        XCTAssertEqual(m.fixLossS, 60); XCTAssertEqual(m.commLossS, 180)
        XCTAssertEqual(m.point("P1")?.workClass, "stakeout"); XCTAssertEqual(m.point("P2")?.lat, 30.0)
        let bad = s.replacingOccurrences(of: "No.1", with: "No.7")
        XCTAssertThrowsError(try PackManifest.verify(manifestJSON: bad, sha256: h)) { XCTAssertEqual($0 as? PackManifestError, .fingerprintMismatch) }
    }
    func testFileCheckedAgainstManifest() throws {
        let d = Data("plan".utf8)
        let (s, h) = Self.manifestJSON(files: [["name": "plan.dxf", "sha256": SHA256Hex.of(d), "size": 4]])
        let m = try PackManifest.verify(manifestJSON: s, sha256: h)
        XCTAssertNoThrow(try m.check(file: "plan.dxf", data: d))
        XCTAssertThrowsError(try m.check(file: "plan.dxf", data: Data("plan!".utf8))) { XCTAssertEqual($0 as? PackManifestError, .fileHashMismatch("plan.dxf")) }
        XCTAssertThrowsError(try m.check(file: "other.csv", data: d)) { XCTAssertEqual($0 as? PackManifestError, .fileNotInManifest("other.csv")) }
    }
    func testResurveyConditions() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let c = ResurveyConditions(notBefore: t, minDurationS: 15, reposition: true)
        XCTAssertFalse(c.mayStart(at: t.addingTimeInterval(-1))); XCTAssertTrue(c.mayStart(at: t))
        XCTAssertFalse(c.durationOK(14.9)); XCTAssertTrue(c.durationOK(15))
    }

    // MARK: 子機の流れ（偽の業務口）
    func child() -> Child {
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let c = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "c1", token: { "t" }), session: URLSession(configuration: cfg))
        return Child(client: c)
    }
    func testChildManifestAckAndGuideGate() async throws {
        let file = Data("dxf-body".utf8)
        let (s, h) = Self.manifestJSON(files: [["name": "plan.dxf", "sha256": SHA256Hex.of(file), "size": file.count]])
        var serverVersion = 3
        StubServer.set { (m: String, p: String, b: [String: Any]?) -> (Int, Any) in
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/manifest"): return (200, ["version": 3, "manifest_json": s, "manifest_sha256": h] as [String: Any])
            case ("GET", "/v1/sites/S-1/pack/plan.dxf"): return (200, file)
            case ("POST", "/v1/sites/S-1/manifest/ack"):
                return (b?["version"] as? Int) == serverVersion && (b?["manifest_sha256"] as? String) == h ? (200, ["ok": true] as [String: Any]) : (409, ["error": "stale_pack", "current": serverVersion] as [String: Any])
            case ("POST", "/v1/sites/S-1/status"): return (200, ["ok": true, "pack_version": serverVersion, "assign_version": 2] as [String: Any])
            default: return (404, ["error": "no_route"] as [String: Any])
            }
        }
        let c = child()
        XCTAssertFalse(c.canGuide(site: "S-1"), "目録を受け取る前は誘導しない")
        let m = try await c.fetchManifest(site: "S-1")
        XCTAssertFalse(c.canGuide(site: "S-1"), "受領（ack）が通る前は誘導しない")
        let (m2, files) = try await c.fetchPackVerified(site: "S-1")
        XCTAssertEqual(m, m2); XCTAssertEqual(files["plan.dxf"], file)
        XCTAssertTrue(c.canGuide(site: "S-1"), "版の一致が確かめられたら誘導してよい")
        // 新しい版が出た → 状態送信の返事で知る → 誘導を止めて取り直し
        serverVersion = 4
        let n = try await c.sendStatus(site: "S-1", lat: 33, lon: 129, fix: "fix", hacc: 0.01, correctionSource: "NTRIP", correctionAge: 1, battery: 80, point: "P1")
        XCTAssertEqual(n, VersionNotice(packVersion: 4, assignVersion: 2))
        XCTAssertFalse(c.canGuide(site: "S-1"), "版が変わったら誘導を止める"); XCTAssertTrue(c.needsManifestRefresh(site: "S-1"))
        XCTAssertEqual(StubServer.hits.last?.body?["point"] as? String, "P1", "今向かっている点を送る")
        // 古い版で ack → 409
        do { try await c.ackManifest(site: "S-1"); XCTFail("古い版の受領は通らない") } catch { XCTAssertEqual(error as? GatewayError, .conflict("stale_pack")) }
        XCTAssertFalse(c.canGuide(site: "S-1"))
    }
    func testChildRejectsTamperedFile() async throws {
        let file = Data("dxf-body".utf8)
        let (s, h) = Self.manifestJSON(files: [["name": "plan.dxf", "sha256": SHA256Hex.of(file), "size": file.count]])
        StubServer.set { (m: String, p: String, _: [String: Any]?) -> (Int, Any) in
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/manifest"): return (200, ["version": 3, "manifest_json": s, "manifest_sha256": h] as [String: Any])
            case ("GET", "/v1/sites/S-1/pack/plan.dxf"): return (200, Data("dxf-bodY".utf8))
            default: return (200, ["ok": true] as [String: Any])
            }
        }
        let c = child()
        do { _ = try await c.fetchPackVerified(site: "S-1"); XCTFail("目録と違うファイルは通らない") }
        catch { XCTAssertEqual(error as? PackManifestError, .fileHashMismatch("plan.dxf")) }
        XCTAssertEqual(StubServer.count("POST", "/v1/sites/S-1/manifest/ack"), 0, "照合に落ちたら受領を送らない")
        XCTAssertFalse(c.canGuide(site: "S-1"))
    }
    func testSubmitResultGates() async throws {
        let (s, h) = Self.manifestJSON()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        StubServer.set { (m: String, p: String, _: [String: Any]?) -> (Int, Any) in
            switch (m, p) {
            case ("GET", "/v1/sites/S-1/manifest"): return (200, ["version": 3, "manifest_json": s, "manifest_sha256": h] as [String: Any])
            case ("GET", "/v1/sites/S-1/assignment"):
                return (200, ["rover_no": "R01", "version": 5, "pack_version": 3, "points": ["P1"], "crs": "JGD2011/6",
                              "items": [["pid": "P1", "state": "assigned", "attempt": 1, "assignment_id": "A-7",
                                         "conditions": ["not_before": "2027-01-15T08:10:00Z", "min_duration_s": 15, "reposition": true] as [String: Any]] as [String: Any]]] as [String: Any])
            case ("POST", "/v1/sites/S-1/results"): return (200, ["verdict": "pass", "reasons": [String](), "state": "passed", "pack_version": 3, "stage": "final"] as [String: Any])
            default: return (200, ["ok": true] as [String: Any])
            }
        }
        let c = child()
        func obs(_ id: String, pv: Int = 3, pid: String = "P1", end: Date, dur: Double) -> CommonObservation {
            CommonObservation(obsID: id, siteID: "S-1", pointID: pid, packVersion: pv, workClass: "stakeout", observedAt: end, durationS: dur,
                              solution: "fix", fixRatio: 1, pdop: 1.5, sats: 15, hAccM: 0.01, vAccM: 0.008)
        }
        do { try await c.submitResult(obs("o0", end: t, dur: 20)); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .notGuiding) }
        _ = try await c.fetchPackVerified(site: "S-1")
        let a = try await c.assignmentItems(site: "S-1")
        XCTAssertEqual(a.items.first?.attempt, 1); XCTAssertEqual(a.notice.packVersion, 3)
        do { try await c.submitResult(obs("o1", pv: 2, end: t.addingTimeInterval(3600), dur: 20)); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .wrongVersion) }
        do { try await c.submitResult(obs("o2b", pid: "P2", end: t.addingTimeInterval(3600), dur: 20)); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .notAssigned, "自分に割り当てられていない点は送らない") }
        do { try await c.submitResult(obs("o2", pid: "P9", end: t.addingTimeInterval(3600), dur: 20)); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .unknownPoint) }
        // 条件：08:10 より前に始めた観測・15 秒未満は貯めない
        do { try await c.submitResult(obs("o3", end: t.addingTimeInterval(605), dur: 20)); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .tooEarly) }
        do { try await c.submitResult(obs("o4", end: t.addingTimeInterval(3600), dur: 10)); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .tooShort) }
        // 開始の時刻があればそれで not_before と比べ、秒は開始と終了から出す
        var o4b = obs("o4b", end: t.addingTimeInterval(3600), dur: 20); o4b.startedAt = t.addingTimeInterval(599); o4b.endedAt = t.addingTimeInterval(3600)
        do { try await c.submitResult(o4b); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .tooEarly) }
        var o4c = obs("o4c", end: t.addingTimeInterval(3600), dur: 20); o4c.startedAt = t.addingTimeInterval(3590); o4c.endedAt = t.addingTimeInterval(3600)
        do { try await c.submitResult(o4c); XCTFail() } catch { XCTAssertEqual(error as? Child.SubmitRefusal, .tooShort) }
        try await c.submitResult(obs("o5", end: t.addingTimeInterval(3600), dur: 20))
        try await c.submitResult(obs("o5", end: t.addingTimeInterval(3600), dur: 20))
        let n = await c.queue.count; XCTAssertEqual(n, 1, "同じ観測は二度貯めない")
        let r = await c.queue.flush(c.client); XCTAssertEqual(r.sent, 1)
        let sent = StubServer.hits.last { $0.path == "/v1/sites/S-1/results" }?.body
        XCTAssertEqual(sent?["format"] as? String, "artsx-obs/1"); XCTAssertEqual(sent?["pack_version"] as? Int, 3)
        XCTAssertEqual(sent?["pack_sha256"] as? String, h.lowercased(), "パック全体のハッシュも載せる（箱166-4）")
        XCTAssertEqual(sent?["assignment_id"] as? String, "A-7", "割当ID を必ず載せる"); XCTAssertEqual(sent?["assign_version"] as? Int, 5)
        let dv = sent?["device_verdict"] as? [String: Any]
        XCTAssertEqual(dv?["stage"] as? String, "provisional", "端末の判定は仮の欄"); XCTAssertEqual(dv?["pass"] as? Bool, true)
        XCTAssertNil(sent?["verdict"], "端末は最終の欄を書かない")
        let rep = try await c.postResultNow(obs("o6", end: t.addingTimeInterval(3700), dur: 20))
        XCTAssertEqual(rep.verdict, "pass"); XCTAssertEqual(rep.stage, "final")
        // 古い送り方（changesets）にも、受け取った版の番号と全体ハッシュを載せる（箱166-4）
        _ = try await c.assignment(site: "S-1")
        let ok = await c.recordObservation(site: "S-1", pointUUID: "u1", name: "P1", obsID: "o7", fix: "FIX", n: 1, e: 2); XCTAssertTrue(ok)
        _ = await c.queue.flush(c.client)
        let cs = StubServer.hits.last { $0.path == "/v1/sites/S-1/changesets" }?.body
        XCTAssertEqual(cs?["pack_version"] as? Int, 3); XCTAssertEqual(cs?["pack_sha256"] as? String, h.lowercased())
    }
    func testCommanderPublishAndPointStates() async throws {
        StubServer.set { (m: String, p: String, b: [String: Any]?) -> (Int, Any) in
            switch (m, p) {
            case ("POST", "/v1/sites/S-1/manifest"):
                return (b?["base_version"] as? Int) == 2 ? (200, ["version": 3, "manifest_sha256": "ab", "criteria_version": 1] as [String: Any]) : (409, ["error": "version_mismatch", "current": 2] as [String: Any])
            case ("GET", "/v1/sites/S-1/points"):
                return (200, ["points": [["pid": "P1", "state": "assigned", "rover_no": "R02", "attempt": 1, "last_verdict": "fail", "last_reasons": ["h_acc"]] as [String: Any]],
                              "rovers": [["rover_no": "R01", "health": "fix_lost"], ["rover_no": "R02", "health": "ok"]]] as [String: Any])
            case ("POST", "/v1/sites"): return (200, ["site_id": "S-1", "site_no": "123456"] as [String: Any])
            default: return (404, ["error": "no_route"] as [String: Any])
            }
        }
        let cmd = StubServer.commander()
        try await cmd.createSite(caseCode: "TST-001", crs: "JGD2011/6", name: "合成")
        do { _ = try await cmd.publishManifest(baseVersion: 1, points: []); XCTFail() } catch { XCTAssertEqual(error as? GatewayError, .conflict("version_mismatch")) }
        let r = try await cmd.publishManifest(baseVersion: 2, points: [["pid": "P1", "name": "No.1", "work_class": "stakeout", "n": 1, "e": 2]])
        XCTAssertEqual(r.version, 3)
        let st = try await cmd.pointStates()
        XCTAssertEqual(st.points.first, PointStateRow(pid: "P1", state: "assigned", rover: "R02", attempt: 1, lastVerdict: "fail", lastReasons: ["h_acc"]))
        XCTAssertEqual(st.rovers.map(\.health), ["fix_lost", "ok"])
    }
}

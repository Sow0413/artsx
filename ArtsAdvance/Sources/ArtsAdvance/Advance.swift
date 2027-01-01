import Foundation

/// 送れなかった観測・状態を端末に貯め、つながったら送る。冪等キーで二重にならない。
public actor OfflineQueue {
    public struct Item: Codable, Equatable, Sendable { public let path: String; public let body: Data; public let idem: String }
    public struct Held: Codable, Equatable, Sendable { public let item: Item; public let reason: String }
    private struct Saved: Codable { var items: [Item]; var held: [Held] }
    private var items: [Item] = []
    /// 再送しても通らない物（403・422 等）。消さずに残し、画面で人が見る（BUG-D2：観測が黙って消えない）。
    public private(set) var held: [Held] = []
    private let file: URL?
    public init(file: URL? = nil) {
        self.file = file
        if let file, let d = try? Data(contentsOf: file) {
            if let v = try? JSONDecoder().decode(Saved.self, from: d) { items = v.items; held = v.held }
            else if let v = try? JSONDecoder().decode([Item].self, from: d) { items = v }
        }
    }
    /// 子機の送り損ね。画面を閉じても残し、開き直したら同じファイルから読む。
    public static func childFile(deviceID: String) -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = root.appendingPathComponent("child-queue", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = deviceID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return folder.appendingPathComponent("\(safe.isEmpty ? "local" : safe).json")
    }
    public var count: Int { items.count }
    /// 貯めるのは参加した後の観測・状態だけ。参加（/v1/join）は貯めない＝圏外での参加は認めない（captain 決定 2026-12-13）。
    @discardableResult
    public func push(_ i: Item) -> Bool {
        if i.path == "/v1/join" || i.path.hasPrefix("/v1/join/") || i.path.hasPrefix("/v1/login") { return false }
        if !items.contains(where: { $0.idem == i.idem }) { items.append(i); save() }
        return true
    }
    /// 送っている最中か（flush の重なりを止める）。
    private var flushing = false
    /// 先頭から送る。送れたら消す。再送しても通らない失敗（403・422 等）は「止め置き」に移して理由を返す（捨てない）。
    /// 送る await の間に別の flush が来ても、そちらは何もせずに戻る（同じ観測を2回送らない・送っていない観測を消さない。箱166-2）。
    /// 消す時は先頭ではなく、送った物の冪等キーで消す。
    public func flush(_ client: GatewayClient) async -> (sent: Int, dropped: [String]) {
        guard !flushing else { return (0, []) }
        flushing = true; defer { flushing = false }
        var sent = 0, dropped: [String] = []
        while let i = items.first {
            do {
                let obj = try JSONSerialization.jsonObject(with: i.body)
                try await client.call("POST", i.path, json: obj)
                remove(i.idem); sent += 1; save()
            } catch let e as GatewayError where e.isRetryable { break }
            catch { remove(i.idem); held.append(.init(item: i, reason: "\(error)")); dropped.append("\(i.idem): \(error)"); save() }
        }
        return (sent, dropped)
    }
    private func remove(_ idem: String) { if let k = items.firstIndex(where: { $0.idem == idem }) { items.remove(at: k) } }
    /// 止め置きを人が直した後で戻す（例：現場の系を取り直した後）。
    public func requeueHeld(_ fix: (Item) -> Item? = { $0 }) {
        for h in held { if let i = fix(h.item), !items.contains(where: { $0.idem == i.idem }) { items.append(i) } }; held = []; save()
    }
    private func save() { if let file, let d = try? JSONEncoder().encode(Saved(items: items, held: held)) { try? d.write(to: file, options: .atomic) } }
}

/// 司令塔（iPad）。画面は持たず、画面から呼ばれる。
public final class Commander: @unchecked Sendable {
    public let client: GatewayClient
    public private(set) var siteID: String?
    public private(set) var siteNo: String?
    /// ボードに見えている割り振りの版（3秒ごとに変わる。表示用）。
    public private(set) var assignVersion = 0
    /// 割り振りの下書きの基準の版（箱166-1）。明示の読み込み（loadAssignments）と自分の保存の成功でだけ変わる。
    /// nil＝まだ読み込んでいない（読み込まずに保存すると、他で入れた割り振りを消しうるので送らない）。
    public private(set) var assignBaseVersion: Int?
    /// 今の現場パックの版（出した時・読み込んだ時に覚える）。観測の受け箱と採用で照らす（箱166-4）。
    public private(set) var pack: PackRef?
    /// 現場の座標系（作る時に決め、開き直す時はサーバから取る）。観測・採用はこれで送る（BUG-D1）。
    public private(set) var crs: String?
    public init(client: GatewayClient) { self.client = client }

    /// 測量士ログイン（QR）。iPad が QR を出し、測量士本人のスマホが承認するのを待つ。
    public func startSurveyorLogin() async throws -> (qr: String, qid: String) {
        let j = try await client.call("POST", "/v1/login/qr", json: ["mode": "surveyor"])
        return (j["qr"] as! String, j["qid"] as! String)
    }
    /// 承認されたら true（測量士セッションを受け取って以後の要求に付ける）。
    public func pollSurveyorLogin(qid: String) async throws -> Bool {
        let j = try await client.call("GET", "/v1/login/qr/\(qid)")
        if let t = j["surveyor_token"] as? String { client.surveyorToken = t; return true }
        return false
    }
    /// 既にある自分の現場を開き直す（アプリの再起動・別の画面）。
    public func adoptSite(_ sid: String) async throws {
        if sid != siteID { WorldSiteCRS.forget() }
        siteID = sid; assignBaseVersion = nil; pack = nil; let b = try await board(); assignVersion = b.assignVersion; crs = b.crs
    }
    /// 座標系の設定が変わった時（WorldSiteCRS.swift）。
    func setCRS(_ label: String?) { crs = label }
    public func createSite(caseCode: String, crs: String, name: String, cap: Int = 10) async throws {
        let j = try await client.call("POST", "/v1/sites", json: ["case_code": caseCode, "crs": crs, "name": name, "cap": cap])
        siteID = j["site_id"] as? String; siteNo = j["site_no"] as? String; self.crs = crs; WorldSiteCRS.forget(); assignBaseVersion = nil; pack = nil
    }
    public func issueJoinQR() async throws -> (qr: JoinQR, tid: String, expiresAt: String) {
        let j = try await client.call("POST", "/v1/sites/\(siteID!)/tickets")
        guard let s = j["qr"] as? String, let q = JoinQR.parse(s) else { throw GatewayError.badResponse(-2) }
        return (q, j["tid"] as! String, j["expires_at"] as! String)
    }
    public func revokeTicket(_ tid: String) async throws { try await client.call("DELETE", "/v1/sites/\(siteID!)/tickets/\(tid)") }
    public func pendingRequests() async throws -> [(rid: String, device: String)] {
        let j = try await client.call("GET", "/v1/sites/\(siteID!)/requests")
        return (j["requests"] as? [[String: Any]] ?? []).map { ($0["rid"] as! String, $0["device_id"] as! String) }
    }
    public func approve(_ rid: String, rover: String? = nil) async throws -> String {
        var b: [String: Any] = ["approve": true]; if let rover { b["rover_no"] = rover }
        return try await client.call("POST", "/v1/sites/\(siteID!)/requests/\(rid)/approve", json: b)["rover_no"] as! String
    }
    /// 割り振りの保存。基準の版（assignBaseVersion）で送る。版が古ければ 409（.conflict("version_mismatch")）をそのまま投げる
    /// ＝自動で取り直して上書きしない（箱166-1。他の画面の割り振りを黙って消さない）。取り直しは loadAssignments で人が明示する。
    public func assign(_ a: [String: [String]]) async throws {
        let sid = try requireSite()
        guard let base = assignBaseVersion else { throw AdvanceStoreError.assignmentNotLoaded }
        let j = try await client.call("PUT", "/v1/sites/\(sid)/assignments", json: ["base_version": base, "assign": a])
        guard let v = (j["version"] as? NSNumber)?.intValue else { throw GatewayError.badResponse(-6) }
        assignBaseVersion = v; assignVersion = max(assignVersion, v)
    }
    /// 今の割り振り（点 → R番号）と、その版を読む（明示の読み込み。これと保存の成功だけが基準の版を変える）。
    /// 点は `GET /points` の rover_no から。返事に assign_version が無い時は、前後でボードの版を見て、動いていれば 409 として投げる（読み直す）。
    // 判断待ち: /points に assign_version を載せるか（サーバ側）。載れば前後のボードは要らない。
    public func loadAssignments() async throws -> (version: Int, points: [(pid: String, name: String?, rover: String)]) {
        let sid = try requireSite()
        let before = BoardTracker.int(try await client.call("GET", "/v1/sites/\(sid)/board")["assign_version"])
        let j = try await client.call("GET", "/v1/sites/\(sid)/points")
        let v: Int
        if let pv = (j["assign_version"] as? NSNumber)?.intValue { v = pv }
        else {
            let after = BoardTracker.int(try await client.call("GET", "/v1/sites/\(sid)/board")["assign_version"])
            guard after == before else { throw GatewayError.conflict("version_mismatch") }
            v = before
        }
        let ps = (j["points"] as? [[String: Any]] ?? []).compactMap { p -> (pid: String, name: String?, rover: String)? in
            guard let pid = p["pid"] as? String, let r = p["rover_no"] as? String, !r.isEmpty else { return nil }
            return (pid, p["name"] as? String, r)
        }
        assignBaseVersion = v; assignVersion = max(assignVersion, v)
        return (v, ps)
    }
    public struct Rover: Sendable { public let roverNo: String; public let fix: String?; public let correctionSource: String?; public let correctionAge: Double?; public let stale: Bool; public let assigned: Int; public let done: Int; public let adopted: Int }
    public struct Board: Sendable { public let assignVersion: Int; public let crs: String?; public let rovers: [Rover] }
    public func board() async throws -> Board {
        let j = try await client.call("GET", "/v1/sites/\(siteID!)/board")
        let rs = (j["rovers"] as? [[String: Any]] ?? []).map { r -> Rover in
            let st = r["status"] as? [String: Any]; let cor = st?["correction"] as? [String: Any]
            return Rover(roverNo: r["rover_no"] as? String ?? "", fix: st?["fix"] as? String, correctionSource: cor?["source"] as? String,
                         correctionAge: (cor?["age_s"] as? NSNumber)?.doubleValue, stale: r["stale"] as? Bool ?? true,
                         assigned: (r["assigned"] as? NSNumber)?.intValue ?? 0, done: (r["done"] as? NSNumber)?.intValue ?? 0,
                         adopted: (r["adopted"] as? NSNumber)?.intValue ?? 0)
        }
        if let c = j["crs"] as? String { crs = c }
        return Board(assignVersion: j["assign_version"] as? Int ?? 0, crs: j["crs"] as? String, rovers: rs)
    }
    /// 計画点を入れる・観測を採用する（採否）。採用は理由つきで残る（差異は sync の resolve）。
    public func adopt(points: [[String: Any]], idem: String, baseVersion: Int, pack: PackRef? = nil) async throws -> [String: Any] {
        if crs == nil { _ = try await board() }
        guard let crs else { throw GatewayError.badResponse(-3) }
        var body: [String: Any] = ["idem_key": idem, "base_version": baseVersion, "crs": crs, "points": points]
        if let pack { body["pack_version"] = pack.version; body["pack_sha256"] = pack.sha256 }
        return try await client.call("POST", "/v1/sites/\(siteID!)/changesets", json: body)
    }
    /// 今の現場パックの版を読み、指紋を確かめて覚える（開き直した時）。
    @discardableResult
    public func loadPack() async throws -> PackRef {
        let sid = try requireSite()
        let j = try await client.call("GET", "/v1/sites/\(sid)/manifest")
        guard let s = j["manifest_json"] as? String, let h = j["manifest_sha256"] as? String else { throw GatewayError.badResponse(-2) }
        let m = try PackManifest.verify(manifestJSON: s, sha256: h)
        let p = PackRef(version: m.version, sha256: m.sha256); pack = p; return p
    }
    /// 現場パックのファイルを全部取り、sha256 を確かめる（子機の `fetchPack` と同じ）。
    public func fetchPackFiles() async throws -> [String: Data] {
        let sid = try requireSite()
        let j = try await client.call("GET", "/v1/sites/\(sid)/pack")
        var out: [String: Data] = [:]
        for f in j["files"] as? [[String: Any]] ?? [] {
            guard let name = f["name"] as? String else { continue }
            let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))!
            let d = try await client.download("/v1/sites/\(sid)/pack/\(enc)")
            if let want = f["sha256"] as? String, SHA256Hex.of(d) != want.lowercased() { throw GatewayError.badResponse(-1) }
            out[name] = d
        }
        return out
    }
    func notePack(_ p: PackRef) { pack = p }
    public func close() async throws { try await client.call("POST", "/v1/sites/\(siteID!)/close", json: [String: Any]()) }

    /// 集約ボード（段5 F）。数秒ごとに呼び、返事を BoardTracker.ingest に渡す。
    public func rawBoard() async throws -> [String: Any] {
        let j = try await client.call("GET", "/v1/sites/\(siteID!)/board")
        if let c = j["crs"] as? String { crs = c }
        if let v = j["assign_version"] as? Int { assignVersion = v }
        return j
    }
    /// 採否で「採用」にした観測を送る（段5 G）。先に ReviewLedger.decide を通すこと（目安を満たさない物は送らない）。
    /// 冪等キーは obs_id から決まるので、送り直しても二重にならない。
    public func adoptReviewed(_ c: ReviewCandidate, ledger: ReviewLedger, baseVersion: Int) async throws -> [String: Any] {
        guard let cur = ledger.current(c.obsID), cur.decision == .adopt else { throw ReviewError.reasonRequired("帳面に採用の記録が無い") }
        // 今の版が分かっていれば、その版で測った観測だけ採用し、採用に版番号と全体ハッシュを付ける（箱166-4）。
        if let pack, !c.matches(pack) { throw AdvanceStoreError.packMismatch(c.pointName) }
        return try await adopt(points: [ReviewPolicy.adoptPoint(c)], idem: ReviewPolicy.adoptIdemKey(obsID: c.obsID), baseVersion: baseVersion, pack: pack)
    }
}

/// 子機（iPhone・Android と同じ API）。
public final class Child: @unchecked Sendable {
    public let client: GatewayClient
    public let queue: OfflineQueue
    /// 現場ごとの座標系。参加の後（つながっている時）に assignment で取って覚える。圏外でもこれで観測を貯める（BUG-D1）。
    public private(set) var crsBySite: [String: String] = [:]
    /// 現場パックの版・受領・再観測の条件（FieldQA.swift）。
    public let qa = ChildQAState()
    public init(client: GatewayClient, queue: OfflineQueue = OfflineQueue()) { self.client = client; self.queue = queue }
    public func join(_ qr: JoinQR) async throws -> String { try await client.call("POST", "/v1/join", json: ["qr": qr.payload])["request_id"] as! String }
    public func me() async throws -> [String: Any] { try await client.call("GET", "/v1/me") }
    public func assignment(site: String) async throws -> (rover: String, points: [String]) {
        let j = try await client.call("GET", "/v1/sites/\(site)/assignment")
        if let c = j["crs"] as? String { crsBySite[site] = c }
        return (j["rover_no"] as? String ?? "", j["points"] as? [String] ?? [])
    }
    /// 現場パックを全部取って sha256 を確かめる（合わない物は捨てる＝download が投げる）。
    public func fetchPack(site: String) async throws -> [String: Data] {
        let j = try await client.call("GET", "/v1/sites/\(site)/pack"); var out: [String: Data] = [:]
        for f in j["files"] as? [[String: Any]] ?? [] {
            let name = f["name"] as! String
            let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))!
            let d = try await client.download("/v1/sites/\(site)/pack/\(enc)")
            guard SHA256Hex.of(d) == f["sha256"] as? String else { throw GatewayError.badResponse(-1) }
            out[name] = d
        }
        return out
    }
    /// 状態（位置・解・補正の状態だけ）。補正データ本体は送らない。
    public func sendStatus(site: String, lat: Double, lon: Double, fix: String, hacc: Double, correctionSource: String, correctionAge: Double, battery: Int) async throws {
        try await client.call("POST", "/v1/sites/\(site)/status", json: ["lat": lat, "lon": lon, "fix": fix, "hacc": hacc, "battery": battery,
                                                                          "correction": ["source": correctionSource, "age_s": correctionAge, "ok": correctionAge < 10]])
    }
    /// 観測は貯めてから送る（圏外・艦が止まっていても消えない）。
    /// 現場の系を知らない（参加後に一度も assignment を取っていない）時は貯めずに false（違う系で送って弾かれるより、測る前に止める）。
    @discardableResult
    public func recordObservation(site: String, pointUUID: String, name: String, obsID: String, fix: String, n: Double, e: Double, name2: String? = nil) async -> Bool {
        guard let crs = crsBySite[site] else { return false }
        // 判断待ち: base_version（changeset の版）の意味をサーバと合わせる。今は 0。パックの版は別の欄（pack_version・pack_sha256）で付ける。
        var observation: [String: Any] = ["obs_id": obsID, "fix_state": fix, "crs": crs, "value": ["N": n, "E": e]]
        if let label = ObservationLabel.json(name: name, name2: name2) { observation["label"] = label }
        var body: [String: Any] = ["idem_key": obsID, "base_version": 0, "crs": crs,
                                   "points": [["uuid": pointUUID, "name": name, "observations": [observation]]]]
        if let m = qa.get(site)?.manifest { body["pack_version"] = m.version; body["pack_sha256"] = m.sha256 }   // 受け取った版（箱166-4）
        return await queue.push(.init(path: "/v1/sites/\(site)/changesets", body: try! JSONSerialization.data(withJSONObject: body), idem: obsID))
    }
}

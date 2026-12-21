import Foundation

// 画面の Store が要る、Commander の足りない口。既存の Commander（Advance.swift）は変えずに足す。
// 現場が開かれていない時は投げる（`siteID!` で落ちない）。

public struct JoinRequest: Equatable, Sendable, Identifiable {
    public var rid: String
    public var deviceID: String
    public var deviceName: String?
    public var at: String?
    public var id: String { rid }
    public init(rid: String, deviceID: String, deviceName: String? = nil, at: String? = nil) {
        self.rid = rid; self.deviceID = deviceID; self.deviceName = deviceName; self.at = at
    }
}

public struct AllowedCase: Equatable, Sendable, Identifiable {
    public var code: String
    public var name: String?
    public var id: String { code }
    public init(code: String, name: String? = nil) { self.code = code; self.name = name }
}

public extension Commander {
    func requireSite() throws -> String {
        guard let s = siteID else { throw AdvanceStoreError.noSite }
        return s
    }
    /// 申請の列と、今の台数・上限。
    func requestList() async throws -> (requests: [JoinRequest], children: Int, cap: Int) {
        let sid = try requireSite()
        let j = try await client.call("GET", "/v1/sites/\(sid)/requests")
        let rs = (j["requests"] as? [[String: Any]] ?? []).compactMap { r -> JoinRequest? in
            guard let rid = r["rid"] as? String, let dev = r["device_id"] as? String else { return nil }
            return JoinRequest(rid: rid, deviceID: dev, deviceName: r["name"] as? String, at: r["at"] as? String)
        }
        return (rs, BoardTracker.int(j["children"]), j["cap"] == nil ? 10 : BoardTracker.int(j["cap"]))
    }
    /// 承認（R番号を返す）。既存の approve は返事に R番号が無いと落ちるので、こちらを使う。
    func approveRequest(_ rid: String, rover: String?) async throws -> String {
        let sid = try requireSite()
        var b: [String: Any] = ["approve": true]; if let rover { b["rover_no"] = rover }
        let j = try await client.call("POST", "/v1/sites/\(sid)/requests/\(rid)/approve", json: b)
        guard let no = j["rover_no"] as? String else { throw GatewayError.badResponse(-4) }
        return no
    }
    /// 却下（業務口は approve:false で受ける）。
    func denyRequest(_ rid: String) async throws {
        let sid = try requireSite()
        try await client.call("POST", "/v1/sites/\(sid)/requests/\(rid)/approve", json: ["approve": false])
    }
    /// 子機を外す。
    func removeMember(deviceID: String) async throws {
        let sid = try requireSite()
        let enc = deviceID.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? deviceID
        try await client.call("POST", "/v1/sites/\(sid)/members/\(enc)/remove", json: [String: Any]())
    }
    /// 許可された案件（現場パックが「合」の物）。
    // 判断待ち: /v1/cases の返事の形（code と名前の欄名）。今は code・name（無ければ title）を読む。
    func allowedCases() async throws -> [AllowedCase] {
        let j = try await client.call("GET", "/v1/cases")
        return (j["cases"] as? [[String: Any]] ?? []).compactMap { c in
            guard let code = c["code"] as? String else { return nil }
            return AllowedCase(code: code, name: (c["name"] as? String) ?? (c["title"] as? String))
        }
    }
}

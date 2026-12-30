import Foundation

/// 座標簿の1点。欠けた欄でも落とさない。短い番号もそのまま持つ。
public struct BookPoint: Equatable, Sendable, Identifiable {
    public var pointID: String
    public var name: String
    public var northing: Double?
    public var easting: Double?
    public var height: Double?
    public var lat: Double?
    public var lon: Double?
    public var positionSource: String?
    public var tombstoned: Bool
    public var legacyShortID: Bool
    public var workClass: String?
    public var lastMeasured: MeasuredFix?
    public var provisionalNorthing: Double?
    public var provisionalEasting: Double?
    public var id: String { pointID }

    public static func parse(_ raw: Any?) -> BookPoint? {
        guard let j = raw as? [String: Any], let pid = AdvanceJSON.pointID(j) else { return nil }
        let provisional = j["provisional"] as? [String: Any]
        return BookPoint(
            pointID: pid,
            name: AdvanceJSON.text(j["name"]) ?? pid,
            northing: AdvanceJSON.number(j, "N", "n"),
            easting: AdvanceJSON.number(j, "E", "e"),
            height: AdvanceJSON.number(j, "height", "H", "h"),
            lat: AdvanceJSON.number(j, "lat"),
            lon: AdvanceJSON.number(j, "lon"),
            positionSource: AdvanceJSON.text(j["position_source"]),
            tombstoned: j["tombstoned"] as? Bool ?? false,
            legacyShortID: j["legacy_short_id"] as? Bool ?? false,
            workClass: AdvanceJSON.text(j["work_class"]),
            lastMeasured: MeasuredFix.parse(j["last_measured"]),
            provisionalNorthing: provisional.flatMap { AdvanceJSON.number($0, "N", "n") },
            provisionalEasting: provisional.flatMap { AdvanceJSON.number($0, "E", "e") }
        )
    }
}

public struct BookSnapshot: Equatable, Sendable {
    public var version: Int
    public var points: [BookPoint]
    public var pending: [PendingBookObservation]
    public var openConflicts: Int

    public static func parse(_ raw: Any?) -> BookSnapshot {
        let j = raw as? [String: Any] ?? [:]
        let points = (j["points"] as? [Any] ?? []).compactMap(BookPoint.parse)
        let pending = (j["pending_observations"] as? [Any] ?? []).compactMap(PendingBookObservation.parse)
        return BookSnapshot(
            version: AdvanceJSON.int(j["version"]) ?? 0,
            points: points,
            pending: pending,
            openConflicts: AdvanceJSON.int(j["open_conflicts"]) ?? 0
        )
    }
}

public struct PendingBookObservation: Equatable, Sendable, Identifiable {
    public var obsID: String
    public var pointID: String
    public var pointName: String
    public var deviceID: String?
    public var roverNo: String?
    public var observedAt: String?
    public var northing: Double?
    public var easting: Double?
    public var height: Double?
    public var fixState: String?
    public var id: String { obsID }

    public static func parse(_ raw: Any?) -> PendingBookObservation? {
        guard let j = raw as? [String: Any], let obs = AdvanceJSON.text(j["obs_id"]) else { return nil }
        let pid = AdvanceJSON.pointID(j) ?? obs
        return PendingBookObservation(
            obsID: obs,
            pointID: pid,
            pointName: AdvanceJSON.text(j["point_name"]) ?? AdvanceJSON.text(j["name"]) ?? pid,
            deviceID: AdvanceJSON.text(j["device_id"]),
            roverNo: AdvanceJSON.text(j["rover_no"]),
            observedAt: AdvanceJSON.text(j["observed_at"]),
            northing: AdvanceJSON.number(j, "N", "n"),
            easting: AdvanceJSON.number(j, "E", "e"),
            height: AdvanceJSON.number(j, "height", "H", "h"),
            fixState: AdvanceJSON.text(j["fix_state"])
        )
    }

    public func candidate() -> ReviewCandidate? {
        guard let n = northing, let e = easting else { return nil }
        let solution: SolutionKind
        switch (fixState ?? "").lowercased() {
        case "fix": solution = .fix
        case "float": solution = .float
        default: solution = .standalone
        }
        return ReviewCandidate(
            obsID: obsID, pointUUID: pointID, pointName: pointName,
            roverNo: roverNo ?? "", solution: solution,
            northing: n, easting: e)
    }
}

public struct SiteConflict: Equatable, Sendable, Identifiable {
    public var cid: String
    public var pointID: String
    public var name: String
    public var kind: String
    public var serverText: String
    public var incomingText: String
    public var serverBy: String
    public var incomingBy: String
    public var openedAt: String
    public var status: String
    public var id: String { cid }

    public static func parse(_ raw: Any?) -> SiteConflict? {
        guard let j = raw as? [String: Any], let cid = AdvanceJSON.text(j["cid"]) else { return nil }
        let pid = AdvanceJSON.pointID(j) ?? ""
        return SiteConflict(
            cid: cid,
            pointID: pid,
            name: AdvanceJSON.text(j["name"]) ?? pid,
            kind: AdvanceJSON.text(j["kind"]) ?? "",
            serverText: describe(j["server"] ?? j["server_json"]),
            incomingText: describe(j["incoming"] ?? j["incoming_json"]),
            serverBy: AdvanceJSON.text(j["server_by"]) ?? "—",
            incomingBy: AdvanceJSON.text(j["incoming_by"]) ?? "—",
            openedAt: AdvanceJSON.text(j["opened_at"]) ?? "",
            status: AdvanceJSON.text(j["status"]) ?? "open"
        )
    }

    static func describe(_ raw: Any?) -> String {
        if let s = raw as? String {
            if let data = s.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) {
                return describe(obj)
            }
            return s
        }
        guard let j = raw as? [String: Any] else { return "—" }
        if j["tombstone"] as? Bool == true || j["tombstoned"] as? Bool == true {
            return "取り消し"
        }
        let n = AdvanceJSON.number(j, "N", "n")
        let e = AdvanceJSON.number(j, "E", "e")
        let h = AdvanceJSON.number(j, "H", "h", "height")
        var parts: [String] = []
        if let n { parts.append(String(format: "N %.3f", n)) }
        if let e { parts.append(String(format: "E %.3f", e)) }
        if let h { parts.append(String(format: "H %.3f", h)) }
        return parts.isEmpty ? "—" : parts.joined(separator: "  ")
    }
}

public struct DrawingSnapshot: Sendable {
    public var version: Int
    public var shapes: [[String: Any]]
    public var symbols: [String: String]

    public static func parse(_ raw: Any?) -> DrawingSnapshot {
        let j = raw as? [String: Any] ?? [:]
        var symbols: [String: String] = [:]
        if let map = j["symbols"] as? [String: Any] {
            for (k, v) in map { if let code = v as? String { symbols[k] = code } }
        }
        return DrawingSnapshot(
            version: AdvanceJSON.int(j["version"]) ?? 0,
            shapes: j["shapes"] as? [[String: Any]] ?? [],
            symbols: symbols
        )
    }
}

extension Commander {
    public func fetchBook(since: Int? = nil) async throws -> BookSnapshot {
        let sid = try requireSite()
        var path = "/v1/sites/\(sid)/book"
        if let since, since > 0 { path += "?since=\(since)" }
        return BookSnapshot.parse(try await client.call("GET", path))
    }

    public func fetchPendingObservations() async throws -> (version: Int, pending: [PendingBookObservation]) {
        let sid = try requireSite()
        let j = try await client.call("GET", "/v1/sites/\(sid)/book/pending")
        let pending = (j["pending_observations"] as? [Any] ?? []).compactMap(PendingBookObservation.parse)
        return (AdvanceJSON.int(j["version"]) ?? 0, pending)
    }

    public func adoptBook(pointID: String, obsID: String?, value: [String: Any]?, idem: String) async throws -> [String: Any] {
        let sid = try requireSite()
        var body: [String: Any] = ["idem_key": idem]
        if let obsID { body["obs_id"] = obsID }
        if let value { body["value"] = value }
        return try await client.call("POST", "/v1/sites/\(sid)/book/points/\(AdvanceJSON.pathEncode(pointID))/adopt", json: body)
    }

    public func tombstoneBook(pointID: String, restore: Bool) async throws -> [String: Any] {
        let sid = try requireSite()
        return try await client.call(
            "POST", "/v1/sites/\(sid)/book/points/\(AdvanceJSON.pathEncode(pointID))/tombstone",
            json: ["restore": restore])
    }

    public func fetchConflicts() async throws -> [SiteConflict] {
        let sid = try requireSite()
        let any = try await client.callAny("GET", "/v1/sites/\(sid)/conflicts")
        let rows: [Any]
        if let list = any as? [Any] { rows = list }
        else if let j = any as? [String: Any] { rows = j["conflicts"] as? [Any] ?? [] }
        else { rows = [] }
        return rows.compactMap(SiteConflict.parse).filter { $0.status == "open" || $0.status.isEmpty }
    }

    public func resolveConflict(cid: String, choice: String, reason: String, value: [String: Any]? = nil) async throws -> Int {
        let sid = try requireSite()
        var body: [String: Any] = ["choice": choice, "reason": reason]
        if let value { body["value"] = value }
        let j = try await client.call("POST", "/v1/sites/\(sid)/conflicts/\(AdvanceJSON.pathEncode(cid))/resolve", json: body)
        return AdvanceJSON.int(j["version"]) ?? 0
    }

    public func createNewPoint(idem: String, name: String, lat: Double, lon: Double, n: Double, e: Double, h: Double?, rover: String?) async throws -> [String: Any] {
        let sid = try requireSite()
        var body: [String: Any] = ["idem_key": idem, "name": name, "lat": lat, "lon": lon, "n": n, "e": e]
        if let h { body["h"] = h }
        if let rover, !rover.isEmpty { body["rover_no"] = rover }
        return try await client.call("POST", "/v1/sites/\(sid)/newpoints", json: body)
    }

    public func withdrawNewPoint(pid: String) async throws {
        let sid = try requireSite()
        try await client.call("POST", "/v1/sites/\(sid)/newpoints/\(AdvanceJSON.pathEncode(pid))/withdraw", json: [String: Any]())
    }

    public func fetchDrawings() async throws -> DrawingSnapshot {
        let sid = try requireSite()
        return DrawingSnapshot.parse(try await client.call("GET", "/v1/sites/\(sid)/drawings"))
    }

    public func putDrawings(idem: String, baseVersion: Int, shapes: [[String: Any]], symbols: [[String: Any]]) async throws -> DrawingSnapshot {
        let sid = try requireSite()
        let body: [String: Any] = [
            "idem_key": idem,
            "base_version": baseVersion,
            "shapes": shapes,
            "symbols": symbols,
        ]
        return DrawingSnapshot.parse(try await client.call("PUT", "/v1/sites/\(sid)/drawings", json: body))
    }

    public func exportDrawingsDXF() async throws -> Data {
        let sid = try requireSite()
        return try await client.download("/v1/sites/\(sid)/drawings/export?format=dxf")
    }
}

import Foundation

/// 新点観測。押した場所はだいたいの目標で、合否は仮の位置とのずれでは見ない。
public enum NewPointObservation {
    /// 設計と比べない専用の作業区分。精度は通常の観測（杭打ち）並み。
    public static let workClass = "newpoint"
    public static let pidPrefix = "NP"

    public struct Identity: Equatable, Sendable {
        public var pid: String
        public var name: String
        /// 座標簿の uuid。本当の UUID。pid や NP1 は入れない。
        public var bookUUID: String
        public init(pid: String, name: String, bookUUID: String) {
            self.pid = pid; self.name = name; self.bookUUID = bookUUID
        }
    }

    public struct SendResult: Equatable, Sendable {
        public var identity: Identity
        public var manifestVersion: Int
        public var assignVersion: Int
        public init(identity: Identity, manifestVersion: Int, assignVersion: Int) {
            self.identity = identity; self.manifestVersion = manifestVersion; self.assignVersion = assignVersion
        }
    }

    /// 大文字小文字と前後の空白を無視して、既存の pid・名前・uuid と重ならない番号。取り下げた pid も避ける。
    public static func nextIdentity(existingPIDs: [String], existingNames: [String], existingUUIDs: [String], reserved: [String] = []) -> Identity {
        let used = Set((existingPIDs + existingNames + existingUUIDs + reserved).map(PointName.key).filter { !$0.isEmpty })
        var n = 1
        for raw in existingPIDs + existingNames + reserved {
            let k = PointName.key(raw)
            guard k.hasPrefix(pidPrefix), let v = Int(k.dropFirst(pidPrefix.count)) else { continue }
            n = max(n, v + 1)
        }
        while used.contains(PointName.key("\(pidPrefix)\(n)")) { n += 1 }
        let label = "\(pidPrefix)\(n)"
        var uuid = UUID().uuidString.lowercased()
        while used.contains(PointName.key(uuid)) { uuid = UUID().uuidString.lowercased() }
        return Identity(pid: label, name: label, bookUUID: uuid)
    }

    public static func isRealUUID(_ raw: String) -> Bool {
        UUID(uuidString: raw) != nil
    }

    /// 杭打ちと同じ精度。設計との比較は settings 側で切る。
    public static func stakeoutLikeClass() -> [String: Any] {
        ["h_m": 0.02, "v_m": 0.01, "solutions": ["fix"], "min_fix_ratio": 0.95, "max_pdop": 4.0, "min_duration_s": 5]
    }

    /// 前の版の criteria を保ったまま、newpoint 区分を足す。既にあればそのまま。
    public static func criteriaKeepingExisting(_ raw: [String: Any]?) -> [String: Any] {
        var criteria = raw ?? [:]
        var classes = criteria["classes"] as? [String: Any] ?? [:]
        if classes[workClass] == nil {
            classes[workClass] = stakeoutLikeClass()
            let version = (criteria["criteria_version"] as? NSNumber)?.intValue ?? 0
            criteria["criteria_version"] = version + 1
        }
        if criteria["format"] == nil { criteria["format"] = "artsx-criteria/1" }
        criteria["classes"] = classes
        return criteria
    }

    /// 前の版の settings を保ったまま、newpoint は設計と比べない。
    public static func settingsKeepingExisting(_ raw: [String: Any]?) -> [String: Any] {
        var settings = raw ?? [:]
        var tolerance = settings["design_tolerance"] as? [String: Any] ?? [:]
        var byClass = tolerance["by_class"] as? [String: Any] ?? [:]
        byClass[workClass] = NSNull()
        tolerance["by_class"] = byClass
        settings["design_tolerance"] = tolerance
        return settings
    }

    public static func plannedPoint(from pack: PackPoint, crs: String?) -> PlannedPoint {
        var n = pack.n, e = pack.e
        if (n == nil || e == nil), let lat = pack.lat, let lon = pack.lon,
           let plane = SitePlane.project(latitude: lat, longitude: lon, crs: crs) {
            n = plane.northing; e = plane.easting
        }
        return PlannedPoint(name: pack.name, northing: n, easting: e, pid: pack.pid, bookUUID: pack.uuid,
                            height: pack.h, workClass: pack.workClass)
    }

    /// 目録の点を計画へ。手元の新点（仮・実測）は、同じ pid なら仮の位置を残す。
    public static func mergePlan(server: [PlannedPoint], local: [PlannedPoint]) -> [PlannedPoint] {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [PlannedPoint] = server.map { point in
            guard let old = localByID[point.id], old.isNewPoint else { return point }
            var next = point
            next.provisionalNorthing = old.provisionalNorthing ?? next.provisionalNorthing
            next.provisionalEasting = old.provisionalEasting ?? next.provisionalEasting
            next.provisionalHeight = old.provisionalHeight ?? next.provisionalHeight
            next.bookUUID = old.bookUUID ?? next.bookUUID
            if old.newPointPhase == "measured" {
                next.newPointPhase = "measured"
                next.northing = old.northing ?? next.northing
                next.easting = old.easting ?? next.easting
                next.height = old.height ?? next.height
            } else if next.newPointPhase == nil {
                next.newPointPhase = old.newPointPhase
            }
            return next
        }
        let serverIDs = Set(server.map(\.id))
        for point in local where point.isNewPoint && !serverIDs.contains(point.id) {
            out.append(point)
        }
        return out
    }

    /// 目録の全点・設定・criteria・crs_version を保ったまま1点足し、そのあと割り振る。409 なら取り直してやり直す。
    public static func publishAndAssign(
        commander: Commander,
        identity: Identity,
        latitude: Double,
        longitude: Double,
        northing: Double,
        easting: Double,
        rover: String,
        currentAssign: [String: [String]]
    ) async throws -> SendResult {
        guard isRealUUID(identity.bookUUID) else { throw AdvanceStoreError.badNewPointUUID }
        guard PointName.key(identity.bookUUID) != PointName.key(identity.pid) else { throw AdvanceStoreError.badNewPointUUID }
        var lastError: Error = GatewayError.conflict("version_mismatch")
        for _ in 0..<4 {
            do {
                return try await publishOnce(
                    commander: commander, identity: identity, latitude: latitude, longitude: longitude,
                    northing: northing, easting: easting, rover: rover, currentAssign: currentAssign)
            } catch GatewayError.conflict("version_mismatch") {
                lastError = GatewayError.conflict("version_mismatch")
                continue
            } catch {
                throw error
            }
        }
        throw lastError
    }

    private static func publishOnce(
        commander: Commander,
        identity: Identity,
        latitude: Double,
        longitude: Double,
        northing: Double,
        easting: Double,
        rover: String,
        currentAssign: [String: [String]]
    ) async throws -> SendResult {
        let doc = try await commander.loadManifestDocument()
        let crsVersion = (try? await commander.fetchCRSVersion()) ?? 0
        var points = doc.json["points"] as? [[String: Any]] ?? []
        let usedPIDs = points.compactMap { $0["pid"] as? String }
        let usedNames = points.compactMap { $0["name"] as? String }
        let usedUUIDs = points.compactMap { $0["uuid"] as? String }
        var id = identity
        if usedPIDs.contains(where: { PointName.key($0) == PointName.key(id.pid) })
            || usedNames.contains(where: { PointName.key($0) == PointName.key(id.name) })
            || usedUUIDs.contains(where: { PointName.key($0) == PointName.key(id.bookUUID) }) {
            id = nextIdentity(existingPIDs: usedPIDs, existingNames: usedNames, existingUUIDs: usedUUIDs)
        }
        let added: [String: Any] = [
            "pid": id.pid,
            "name": id.name,
            "uuid": id.bookUUID,
            "work_class": workClass,
            "lat": latitude,
            "lon": longitude,
            "n": northing,
            "e": easting,
        ]
        points.append(added)
        let criteria = criteriaKeepingExisting(doc.json["criteria"] as? [String: Any])
        let settings = settingsKeepingExisting(doc.json["settings"] as? [String: Any])
        let files = doc.json["files"] as? [[String: Any]]
        let published = try await commander.publishManifest(
            baseVersion: doc.version, points: points, criteria: criteria, settings: settings, files: files,
            crsVersion: crsVersion > 0 ? crsVersion : nil)

        let board = try await commander.client.call("GET", "/v1/sites/\(try commander.requireSite())/board")
        let assignVersion = BoardTracker.int(board["assign_version"])
        var assign = currentAssign
        if assign.isEmpty {
            let states = try await commander.pointStates()
            for row in states.points {
                guard let r = row.rover, !r.isEmpty else { continue }
                assign[r, default: []].append(row.pid)
            }
        }
        let roverKey = PointName.key(rover)
        var mine = assign[roverKey] ?? assign[rover] ?? []
        if !mine.contains(where: { PointName.key($0) == PointName.key(id.pid) }) {
            mine.append(id.pid)
        }
        assign[roverKey] = mine
        if commander.assignBaseVersion == nil {
            _ = try await commander.loadAssignments()
        }
        // 版はボードの今の値を基準にする。読み込み済みなら assignBaseVersion を使う。
        if commander.assignBaseVersion != assignVersion {
            _ = try await commander.loadAssignments()
        }
        try await commander.assign(assign)
        return SendResult(identity: id, manifestVersion: published.version, assignVersion: commander.assignVersion)
    }
}

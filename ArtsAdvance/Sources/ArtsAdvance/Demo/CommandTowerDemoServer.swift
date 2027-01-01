import Foundation

/// 状態を持つデモ用の業務口。`demo.invalid` 以外へは出さない。
public final class CommandTowerDemoServer: @unchecked Sendable {
    public struct Reply: Sendable {
        public var status: Int
        public var json: Any
        public var data: Data?
        public var contentType: String
        public init(status: Int, json: Any, data: Data? = nil, contentType: String = "application/json") {
            self.status = status
            self.json = json
            self.data = data
            self.contentType = contentType
        }
    }

    public struct PendingObservation: Equatable, Sendable {
        public var candidate: ReviewCandidate
        public var markName: String
        public var solution: SolutionKind
        public var northing: Double
        public var easting: Double
        public var recordedAt: Date
    }

    private let lock = NSLock()
    private var clock: () -> Date
    private var startedAt: Date
    private var lastStep: Date
    private var closed = false
    private var assignVersion = 3
    private var changesetVersion = 0
    private var rovers: [Rover]
    private var requests: [Join]
    private var assignments: [String: String]
    private var donePoints: Set<String>
    private var adoptedPoints: Set<String>
    private var observations: [PendingObservation]
    private var deliveredObs: Set<String> = []
    private var tickets: [String: Ticket] = [:]
    private var login: Login?
    private var obsSerial = 0
    private var manifestVersion = 1
    private var manifestPoints: [[String: Any]] = []
    private var extraSpots: [String: CommandTowerDemoSite.Spot] = [:]
    private var measured: [String: MeasuredFix] = [:]
    private var reservedIDs: Set<String> = []
    private var bookVersion = 1
    private var tombstoned: Set<String> = []
    private var adoptedBook: [String: [String: Double]] = ["P1": ["N": 0, "E": 0]]
    private var conflicts: [[String: Any]] = []
    private var drawingVersion = 0
    private var drawingShapes: [[String: Any]] = []
    private var drawingSymbols: [String: String] = [:]
    private var drawingIdem: [String: [String: Any]] = [:]

    public init(now: Date = Date(), clock: (() -> Date)? = nil) {
        self.clock = clock ?? { Date() }
        self.startedAt = now
        self.lastStep = now
        self.rovers = Self.initialRovers(now: now)
        self.requests = Self.initialRequests
        self.assignments = Self.initialAssignments
        self.donePoints = ["P1", "P3"]
        self.adoptedPoints = ["P1"]
        self.observations = Self.seedObservations(now: now)
        self.manifestPoints = Self.initialManifestPoints()
        self.reservedIDs = Set(CommandTowerDemoSite.spots.map { PointName.key($0.name) })
        self.conflicts = [Self.seedConflict()]
    }

    public func reset(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        startedAt = now
        lastStep = now
        closed = false
        assignVersion = 3
        changesetVersion = 0
        rovers = Self.initialRovers(now: now)
        requests = Self.initialRequests
        assignments = Self.initialAssignments
        donePoints = ["P1", "P3"]
        adoptedPoints = ["P1"]
        observations = Self.seedObservations(now: now)
        deliveredObs = []
        tickets = [:]
        login = nil
        obsSerial = 0
        manifestVersion = 1
        manifestPoints = Self.initialManifestPoints()
        extraSpots = [:]
        measured = [:]
        reservedIDs = Set(CommandTowerDemoSite.spots.map { PointName.key($0.name) })
        bookVersion = 1
        tombstoned = []
        adoptedBook = ["P1": ["N": 0, "E": 0]]
        conflicts = [Self.seedConflict()]
        drawingVersion = 0
        drawingShapes = []
        drawingSymbols = [:]
        drawingIdem = [:]
    }

    /// 試験から位置を読む。
    public func roverSnapshot() -> [(no: String, lat: Double, lon: Double, heading: Double, hacc: Double, done: Int)] {
        lock.lock(); defer { lock.unlock() }
        stepLocked(to: clock())
        return rovers.map { ($0.no, $0.latitude, $0.longitude, $0.heading, $0.hacc, $0.done) }
    }

    public func pendingObservations() -> [PendingObservation] {
        lock.lock(); defer { lock.unlock() }
        stepLocked(to: clock())
        return observations.filter { !deliveredObs.contains($0.candidate.obsID) }
    }

    public func markDelivered(_ obsID: String) {
        lock.lock(); deliveredObs.insert(obsID); lock.unlock()
    }

    public func reply(method: String, path: String, body: [String: Any]?, query: String? = nil) -> Reply {
        lock.lock(); defer { lock.unlock() }
        let now = clock()
        stepLocked(to: now)
        if closed, path != "/v1/cases", !path.hasPrefix("/v1/login/") {
            if method == "GET", path.hasSuffix("/board") {
                return Reply(status: 409, json: ["error": "closed"])
            }
        }
        switch (method, path) {
        case ("GET", "/v1/me"):
            return Reply(status: 200, json: meJSON())
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/book"):
            return Reply(status: 200, json: bookJSON())
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/book/pending"):
            return Reply(status: 200, json: ["site_id": CommandTowerDemoSite.siteID, "version": bookVersion, "pending_observations": pendingBookJSON()])
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/conflicts"):
            return Reply(status: 200, json: conflicts.filter { ($0["status"] as? String) == "open" })
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/drawings"):
            return Reply(status: 200, json: drawingsJSON(includeCodes: true))
        case ("PUT", "/v1/sites/\(CommandTowerDemoSite.siteID)/drawings"):
            return putDrawings(body)
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/drawings/export"):
            return exportDXF(query: query)
        case ("POST", "/v1/sites/\(CommandTowerDemoSite.siteID)/newpoints"):
            return createNewPoint(body)
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/board"):
            return Reply(status: 200, json: boardJSON(now: now))
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/points"):
            return Reply(status: 200, json: pointsJSON())
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/requests"):
            return Reply(status: 200, json: requestsJSON())
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/observations"):
            return Reply(status: 200, json: observationsJSON())
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/manifest"):
            return Reply(status: 200, json: manifestReply())
        case ("POST", "/v1/sites/\(CommandTowerDemoSite.siteID)/manifest"):
            return publishManifest(body)
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/pack"):
            return Reply(status: 200, json: ["files": []])
        case ("GET", "/v1/sites/\(CommandTowerDemoSite.siteID)/crs"):
            return Reply(status: 200, json: ["crs": CommandTowerDemoSite.crs, "version": 1])
        case ("GET", "/v1/cases"):
            return Reply(status: 200, json: ["cases": [["code": "DEMO", "name": "デモの案件"]]])
        case ("PUT", "/v1/sites/\(CommandTowerDemoSite.siteID)/assignments"):
            return saveAssignments(body)
        case ("POST", "/v1/sites/\(CommandTowerDemoSite.siteID)/changesets"):
            return adoptChangeset(body)
        case ("POST", "/v1/sites/\(CommandTowerDemoSite.siteID)/close"):
            closed = true
            return Reply(status: 200, json: ["ok": true])
        case ("POST", "/v1/sites/\(CommandTowerDemoSite.siteID)/tickets"):
            return issueTicket(now: now)
        case ("POST", "/v1/login/qr"):
            return startLogin()
        default:
            break
        }
        if method == "POST", path.hasPrefix("/v1/sites/\(CommandTowerDemoSite.siteID)/requests/"), path.hasSuffix("/approve") {
            let rid = String(path.split(separator: "/").dropLast().last ?? "")
            return decideRequest(rid: rid, body: body, now: now)
        }
        if method == "POST", path.hasPrefix("/v1/sites/\(CommandTowerDemoSite.siteID)/members/"), path.hasSuffix("/remove") {
            let device = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
            return removeMember(deviceID: device.removingPercentEncoding ?? device)
        }
        if method == "DELETE", path.hasPrefix("/v1/sites/\(CommandTowerDemoSite.siteID)/tickets/") {
            let tid = String(path.split(separator: "/").last ?? "")
            tickets[tid] = nil
            return Reply(status: 200, json: ["ok": true])
        }
        if method == "GET", path.hasPrefix("/v1/login/qr/") {
            return pollLogin()
        }
        if method == "POST", path.hasPrefix("/v1/sites/\(CommandTowerDemoSite.siteID)/book/points/"), path.hasSuffix("/adopt") {
            let pid = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
            return adoptBook(pid: pid.removingPercentEncoding ?? pid, body: body)
        }
        if method == "POST", path.hasPrefix("/v1/sites/\(CommandTowerDemoSite.siteID)/book/points/"), path.hasSuffix("/tombstone") {
            let pid = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
            return tombstoneBook(pid: pid.removingPercentEncoding ?? pid, body: body)
        }
        if method == "POST", path.hasPrefix("/v1/sites/\(CommandTowerDemoSite.siteID)/conflicts/"), path.hasSuffix("/resolve") {
            let cid = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
            return resolveConflict(cid: cid, body: body)
        }
        return Reply(status: 404, json: ["error": "no_route"])
    }

    // MARK: 操作

    private func publishManifest(_ body: [String: Any]?) -> Reply {
        let base = (body?["base_version"] as? NSNumber)?.intValue ?? -1
        guard base == manifestVersion else { return Reply(status: 409, json: ["error": "version_mismatch"]) }
        let incoming = body?["points"] as? [[String: Any]] ?? []
        var nextSpots: [String: CommandTowerDemoSite.Spot] = extraSpots
        var nextPoints: [[String: Any]] = []
        var live = Set<String>()
        for point in incoming {
            guard let pid = point["pid"] as? String else { continue }
            let key = PointName.key(pid)
            live.insert(key)
            reservedIDs.insert(key)
            if let name = point["name"] as? String { reservedIDs.insert(PointName.key(name)) }
            if let uuid = point["uuid"] as? String { reservedIDs.insert(PointName.key(uuid)) }
            nextPoints.append(point)
            if CommandTowerDemoSite.spot(named: pid) == nil {
                let n = (point["n"] as? NSNumber)?.doubleValue
                let e = (point["e"] as? NSNumber)?.doubleValue
                let lat = (point["lat"] as? NSNumber)?.doubleValue
                let lon = (point["lon"] as? NSNumber)?.doubleValue
                let northing: Double
                let easting: Double
                if let n, let e {
                    northing = n; easting = e
                } else if let lat, let lon, let plane = SitePlane.project(latitude: lat, longitude: lon, crs: CommandTowerDemoSite.crs) {
                    northing = plane.northing; easting = plane.easting
                } else {
                    continue
                }
                let geo = CommandTowerDemoSite.geo(northing: northing, easting: easting)
                nextSpots[key] = CommandTowerDemoSite.Spot(
                    name: (point["name"] as? String) ?? pid,
                    northing: northing, easting: easting, latitude: geo.latitude, longitude: geo.longitude)
            }
        }
        extraSpots = nextSpots.filter { live.contains($0.key) || live.contains(PointName.key($0.value.name)) }
        assignments = assignments.filter { live.contains($0.key) }
        manifestPoints = nextPoints
        manifestVersion += 1
        retargetLocked()
        let packed = manifestJSON()
        return Reply(status: 200, json: ["version": manifestVersion, "manifest_sha256": packed.sha, "points_reset": 0])
    }

    private func manifestReply() -> [String: Any] {
        let packed = manifestJSON()
        return ["version": manifestVersion, "manifest_json": packed.json, "manifest_sha256": packed.sha]
    }

    private func manifestJSON() -> (json: String, sha: String) {
        let body: [String: Any] = [
            "format": "artsx-pack/1",
            "site_id": CommandTowerDemoSite.siteID,
            "version": manifestVersion,
            "crs": CommandTowerDemoSite.crs,
            "criteria": [
                "format": "artsx-criteria/1",
                "criteria_version": 1,
                "classes": [
                    "stakeout": NewPointObservation.stakeoutLikeClass(),
                    "newpoint": NewPointObservation.stakeoutLikeClass(),
                ],
            ],
            "settings": [
                "fix_loss_s": 60, "comm_loss_s": 180, "resurvey_gap_s": 600,
                "design_tolerance": ["by_class": ["newpoint": NSNull()]],
            ],
            "points": manifestPoints,
            "files": [],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return (json, SHA256Hex.of(Data(json.utf8)))
    }

    private func spotLocked(named name: String) -> CommandTowerDemoSite.Spot? {
        if let spot = CommandTowerDemoSite.spot(named: name) { return spot }
        if let spot = extraSpots[PointName.key(name)] { return spot }
        return extraSpots.values.first { PointName.key($0.name) == PointName.key(name) }
    }

    private func allSpotsLocked() -> [CommandTowerDemoSite.Spot] {
        CommandTowerDemoSite.spots + extraSpots.values.sorted { PointName.areInIncreasingOrder($0.name, $1.name) }
    }

    /// 目録の pid。新しい点は UUID、古い点は名前と同じ。
    private func pidLocked(for spot: CommandTowerDemoSite.Spot) -> String {
        if let row = manifestPoints.first(where: {
            PointName.key(($0["name"] as? String) ?? "") == PointName.key(spot.name)
                || PointName.key(($0["pid"] as? String) ?? "") == PointName.key(spot.name)
        }) {
            return (row["pid"] as? String) ?? spot.name
        }
        return spot.name
    }

    private func roverLocked(for spot: CommandTowerDemoSite.Spot) -> String? {
        assignments[PointName.key(pidLocked(for: spot))] ?? assignments[PointName.key(spot.name)]
    }

    private func measuredLocked(for spot: CommandTowerDemoSite.Spot) -> MeasuredFix? {
        measured[PointName.key(pidLocked(for: spot))] ?? measured[PointName.key(spot.name)]
    }

    private static func initialManifestPoints() -> [[String: Any]] {
        CommandTowerDemoSite.spots.map { spot in
            [
                "pid": spot.name, "name": spot.name, "work_class": "stakeout",
                "n": spot.northing, "e": spot.easting, "lat": spot.latitude, "lon": spot.longitude,
            ]
        }
    }

    private func saveAssignments(_ body: [String: Any]?) -> Reply {
        let base = (body?["base_version"] as? NSNumber)?.intValue ?? -1
        guard base == assignVersion else { return Reply(status: 409, json: ["error": "version_mismatch"]) }
        var next: [String: String] = [:]
        if let assign = body?["assign"] as? [String: [String]] {
            for (rover, points) in assign {
                for point in points { next[PointName.key(point)] = PointName.key(rover) }
            }
        } else if let assign = body?["assign"] as? [String: Any] {
            for (rover, value) in assign {
                for point in value as? [String] ?? [] { next[PointName.key(point)] = PointName.key(rover) }
            }
        }
        assignments = next
        assignVersion += 1
        retargetLocked()
        return Reply(status: 200, json: ["version": assignVersion])
    }

    private func adoptChangeset(_ body: [String: Any]?) -> Reply {
        let points = body?["points"] as? [[String: Any]] ?? []
        for point in points {
            if let name = point["name"] as? String {
                adoptedPoints.insert(PointName.key(name))
                donePoints.insert(PointName.key(name))
            }
        }
        changesetVersion += 1
        refreshCountsLocked()
        return Reply(status: 200, json: ["version": changesetVersion, "ok": true])
    }

    private func decideRequest(rid: String, body: [String: Any]?, now: Date) -> Reply {
        guard let index = requests.firstIndex(where: { $0.rid == rid }) else {
            return Reply(status: 404, json: ["error": "no_request"])
        }
        let approve = body?["approve"] as? Bool ?? false
        let request = requests.remove(at: index)
        guard approve else { return Reply(status: 200, json: ["ok": true]) }
        if rovers.count >= 10 { requests.insert(request, at: index); return Reply(status: 409, json: ["error": "cap_reached"]) }
        let wanted = (body?["rover_no"] as? String).map(PointName.key)
        let taken = Set(rovers.map(\.no))
        let roverNo = wanted.flatMap { taken.contains($0) ? nil : $0 } ?? nextFreeRover()
        guard let roverNo else {
            requests.insert(request, at: index)
            return Reply(status: 409, json: ["error": "rover_no_taken"])
        }
        let start = CommandTowerDemoSite.spot(named: "P5") ?? CommandTowerDemoSite.spots[0]
        rovers.append(Rover(
            no: roverNo, device: request.device, name: request.name,
            northing: start.northing - 8, easting: start.easting - 6,
            heading: 20, hacc: 0.02, battery: 80, fix: "FIX",
            source: "NTRIP", age: 1.1, correctionOK: true, lastAt: now, staleAfter: nil
        ))
        refreshCountsLocked()
        retargetLocked()
        return Reply(status: 200, json: ["rover_no": roverNo])
    }

    private func removeMember(deviceID: String) -> Reply {
        guard let index = rovers.firstIndex(where: { $0.device == deviceID }) else {
            return Reply(status: 404, json: ["error": "not_member"])
        }
        let no = rovers[index].no
        rovers.remove(at: index)
        assignments = assignments.filter { $0.value != no }
        assignVersion += 1
        return Reply(status: 200, json: ["ok": true])
    }

    private func issueTicket(now: Date) -> Reply {
        let tid = "tid-\(tickets.count + 1)"
        let ticket = String((0..<24).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        let qr = "artsx-join:v1:\(CommandTowerDemoSite.siteNo):\(ticket)"
        let expires = now.addingTimeInterval(600)
        tickets[tid] = Ticket(tid: tid, qr: qr, expires: expires)
        return Reply(status: 200, json: ["qr": qr, "tid": tid, "expires_at": iso(expires)])
    }

    private func startLogin() -> Reply {
        let qid = "0123456789abcdef0123456789abcdef"
        let token = "demoSurveyorToken0001"
        let qr = "login:v1:\(qid):\(token)"
        login = Login(qid: qid, qr: qr, token: "demo-surveyor-session")
        return Reply(status: 200, json: ["qr": qr, "qid": qid])
    }

    private func pollLogin() -> Reply {
        guard let login else { return Reply(status: 404, json: ["error": "no_login"]) }
        return Reply(status: 200, json: ["surveyor_token": login.token])
    }

    // MARK: 動き

    private func stepLocked(to now: Date) {
        guard !closed else { return }
        var remaining = now.timeIntervalSince(lastStep)
        guard remaining > 0 else { refreshLiveLocked(now: now); return }
        // 試験で時計を飛ばしても、歩きは細かく進める。一度に進める上限は 10 分。
        remaining = min(remaining, 600)
        var cursor = lastStep
        while remaining > 0 {
            let dt = min(1, remaining)
            cursor = cursor.addingTimeInterval(dt)
            for i in rovers.indices {
                walkLocked(index: i, dt: dt, now: cursor)
            }
            remaining -= dt
        }
        lastStep = now
        refreshCountsLocked()
        refreshLiveLocked(now: now)
    }

    private func walkLocked(index: Int, dt: TimeInterval, now: Date) {
        var rover = rovers[index]
        if rover.measureLeft > 0 {
            rover.measureLeft -= dt
            rover.hacc = max(0.008, rover.hacc * 0.92)
            rover.heading = (rover.heading + 8 * dt).truncatingRemainder(dividingBy: 360)
            if rover.measureLeft <= 0, let target = rover.target {
                finishMeasureLocked(rover: &rover, point: target, now: now)
            }
            place(&rover)
            rovers[index] = rover
            return
        }
        guard let targetName = rover.target, let spot = spotLocked(named: targetName) else {
            rover.target = nextTargetLocked(for: rover)
            place(&rover)
            rovers[index] = rover
            return
        }
        let dn = spot.northing - rover.northing
        let de = spot.easting - rover.easting
        let dist = hypot(dn, de)
        rover.heading = heading(north: dn, east: de)
        let step = rover.speed * dt
        if dist <= max(0.45, step) {
            rover.northing = spot.northing
            rover.easting = spot.easting
            rover.measureLeft = rover.measureSeconds
            rover.hacc = 0.04
        } else {
            rover.northing += dn / dist * step
            rover.easting += de / dist * step
            rover.hacc = 0.012 + 0.01 * abs(sin(now.timeIntervalSince(startedAt) + Double(index)))
        }
        rover.battery = max(12, rover.battery - Int(dt / 40))
        rover.age = 0.8 + 0.6 * abs(sin(now.timeIntervalSince(startedAt) / 7 + Double(index)))
        place(&rover)
        rovers[index] = rover
    }

    private func finishMeasureLocked(rover: inout Rover, point: String, now: Date) {
        let key = PointName.key(point)
        donePoints.insert(key)
        if let spot = spotLocked(named: point) {
            donePoints.insert(PointName.key(spot.name))
            donePoints.insert(PointName.key(pidLocked(for: spot)))
        }
        rover.measureLeft = 0
        rover.routeDone.insert(key)
        obsSerial += 1
        let spot = spotLocked(named: point)
        // 新点は仮の位置から数 m ずらして測る。ずれでは不合格にしない。
        let isNew = extraSpots[PointName.key(point)] != nil || extraSpots.values.contains { PointName.key($0.name) == key }
        let n = (spot?.northing ?? rover.northing) + (isNew ? 2.4 : 0.012)
        let e = (spot?.easting ?? rover.easting) + (isNew ? 1.1 : -0.008)
        if isNew {
            let geo = CommandTowerDemoSite.geo(northing: n, easting: e)
            let fix = MeasuredFix(obsID: "obs-demo-\(obsSerial)", n: n, e: e, h: 91.35, hKind: "ellipsoidal",
                                  lat: geo.latitude, lon: geo.longitude, at: iso(now))
            measured[key] = fix
            if let name = spot?.name { measured[PointName.key(name)] = fix }
            if let extraKey = extraSpots.first(where: { $0.key == key || PointName.key($0.value.name) == key })?.key,
               var stored = extraSpots[extraKey] {
                stored.northing = n; stored.easting = e; stored.latitude = geo.latitude; stored.longitude = geo.longitude
                extraSpots[extraKey] = stored
                measured[extraKey] = fix
            }
        }
        let solution: SolutionKind = rover.fix == "FLOAT" ? .float : (rover.fix == "単独" ? .standalone : .fix)
        let candidate = ReviewCandidate(
            obsID: "obs-demo-\(obsSerial)",
            pointUUID: "pt-\(key.lowercased())",
            pointName: spot?.name ?? point,
            roverNo: rover.no,
            solution: solution,
            horizontalAccuracyMeters: rover.hacc,
            northing: n, easting: e,
            deltaMeters: 0.018
        )
        observations.append(PendingObservation(
            candidate: candidate, markName: candidate.pointName, solution: solution,
            northing: n, easting: e, recordedAt: now
        ))
        rover.target = nextTargetLocked(for: rover)
        if rover.target == nil {
            rover.routeDone = []
            rover.target = nextTargetLocked(for: rover)
        }
    }

    private func nextTargetLocked(for rover: Rover) -> String? {
        let mine = assignments.filter { $0.value == rover.no }.map(\.key).sorted { PointName.areInIncreasingOrder($0, $1) }
        // 「ここを測って」の新点は、残りの計画点より先に向かう。
        if let next = mine.first(where: { extraSpots[$0] != nil && !isDoneLocked($0) && !rover.routeDone.contains($0) }) {
            return spotLocked(named: next)?.name ?? next
        }
        if let next = mine.first(where: { !isDoneLocked($0) && !rover.routeDone.contains($0) }) {
            return spotLocked(named: next)?.name ?? next
        }
        // 担当が終わっても止まらない。芝生の上の計画点を順に回る。
        let loop = CommandTowerDemoSite.spots.map(\.name)
        if let current = rover.target, let idx = loop.firstIndex(of: current) {
            return loop[(idx + 1) % loop.count]
        }
        return loop.first
    }

    private func retargetLocked() {
        for i in rovers.indices {
            let pendingNew = assignments.contains { $0.value == rovers[i].no && extraSpots[$0.key] != nil && !isDoneLocked($0.key) }
            if pendingNew {
                rovers[i].measureLeft = 0
                rovers[i].target = nextTargetLocked(for: rovers[i])
                continue
            }
            if let target = rovers[i].target, roverLocked(forTarget: target) == rovers[i].no, !isDoneLocked(target) {
                continue
            }
            rovers[i].target = nextTargetLocked(for: rovers[i])
        }
    }

    private func refreshCountsLocked() {
        for i in rovers.indices {
            let no = rovers[i].no
            let assigned = assignments.filter { $0.value == no }.map(\.key)
            rovers[i].assigned = assigned.count
            rovers[i].done = assigned.filter { donePoints.contains($0) }.count
            rovers[i].adopted = assigned.filter { adoptedPoints.contains($0) }.count
        }
    }

    private func refreshLiveLocked(now: Date) {
        for i in rovers.indices {
            rovers[i].lastAt = now
        }
    }

    private func place(_ rover: inout Rover) {
        let geo = CommandTowerDemoSite.geo(northing: rover.northing, easting: rover.easting)
        rover.latitude = geo.latitude
        rover.longitude = geo.longitude
    }

    private func heading(north: Double, east: Double) -> Double {
        var deg = atan2(east, north) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    private func nextFreeRover() -> String? {
        let taken = Set(rovers.map(\.no))
        return (1...10).map { String(format: "R%02d", $0) }.first { !taken.contains($0) }
    }

    // MARK: JSON

    private func boardJSON(now: Date) -> [String: Any] {
        [
            "site_id": CommandTowerDemoSite.siteID,
            "site_no": CommandTowerDemoSite.siteNo,
            "site_name": CommandTowerDemoSite.siteName,
            "crs": CommandTowerDemoSite.crs,
            "assign_version": assignVersion,
            "cap": 10,
            "rovers": rovers.map { roverJSON($0, now: now) },
        ]
    }

    private func roverJSON(_ rover: Rover, now: Date) -> [String: Any] {
        [
            "rover_no": rover.no,
            "device_id": rover.device,
            "stale": false,
            "at": iso(now),
            "assigned": rover.assigned,
            "done": rover.done,
            "adopted": rover.adopted,
            "status": [
                "fix": rover.fix,
                "lat": rover.latitude,
                "lon": rover.longitude,
                "heading": rover.heading,
                "hacc": rover.hacc,
                "battery": rover.battery,
                "correction": ["source": rover.source, "age_s": rover.age, "ok": rover.correctionOK],
            ],
        ]
    }

    private func pointsJSON() -> [String: Any] {
        [
            "assign_version": assignVersion,
            "points": allSpotsLocked().map { spot -> [String: Any] in
                let pid = pidLocked(for: spot)
                var row: [String: Any] = ["pid": pid, "name": spot.name]
                if let rover = roverLocked(for: spot) { row["rover_no"] = rover }
                if spot.name == "P1" { row["last_label"] = ["name": "K6", "name2": "2号機"] }
                if donePoints.contains(PointName.key(spot.name)) || donePoints.contains(PointName.key(pid)) {
                    row["state"] = "passed"; row["last_verdict"] = "pass"
                }
                if let fix = measuredLocked(for: spot) {
                    var m: [String: Any] = [:]
                    if let v = fix.obsID { m["obs_id"] = v }
                    if let v = fix.n { m["n"] = v }
                    if let v = fix.e { m["e"] = v }
                    if let v = fix.h { m["h"] = v }
                    if let v = fix.hKind { m["h_kind"] = v }
                    if let v = fix.lat { m["lat"] = v }
                    if let v = fix.lon { m["lon"] = v }
                    if let v = fix.at { m["at"] = v }
                    row["last_measured"] = m
                }
                return row
            },
        ]
    }

    private func requestsJSON() -> [String: Any] {
        [
            "children": rovers.count,
            "cap": 10,
            "requests": requests.map { ["rid": $0.rid, "device_id": $0.device, "name": $0.name, "at": $0.at] },
        ]
    }

    private func observationsJSON() -> [String: Any] {
        [
            "observations": observations.map { item -> [String: Any] in
                [
                    "obs_id": item.candidate.obsID,
                    "point_uuid": item.candidate.pointUUID,
                    "point_name": item.candidate.pointName,
                    "rover_no": item.candidate.roverNo,
                    "solution": item.solution.label,
                    "hacc": item.candidate.horizontalAccuracyMeters as Any,
                    "northing": item.northing,
                    "easting": item.easting,
                    "delta": item.candidate.deltaMeters as Any,
                    "recorded_at": iso(item.recordedAt),
                ]
            },
        ]
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: 初期値

    private struct Rover {
        var no: String
        var device: String
        var name: String
        var northing: Double
        var easting: Double
        var latitude: Double = 0
        var longitude: Double = 0
        var heading: Double
        var hacc: Double
        var battery: Int
        var fix: String
        var source: String
        var age: Double
        var correctionOK: Bool
        var lastAt: Date
        var staleAfter: Date?
        var assigned = 0
        var done = 0
        var adopted = 0
        var target: String?
        var measureLeft: TimeInterval = 0
        var measureSeconds: TimeInterval = 9
        var speed: Double = 1.15
        var routeDone: Set<String> = []
    }

    private struct Join {
        var rid: String
        var device: String
        var name: String
        var at: String
    }

    private struct Ticket {
        var tid: String
        var qr: String
        var expires: Date
    }

    private struct Login {
        var qid: String
        var qr: String
        var token: String
    }

    private static let initialAssignments: [String: String] = [
        "P1": "R01", "P2": "R01", "P3": "R01",
        "P4": "R02", "P5": "R02", "P6": "R02",
        "P7": "R03", "P8": "R03",
        "P9": "R04", "P10": "R04",
    ]

    private static let initialRequests: [Join] = [
        Join(rid: "req-a", device: "dev-a", name: "子機A", at: "08:10"),
        Join(rid: "req-b", device: "dev-b", name: "子機B", at: "08:16"),
    ]

    private static func initialRovers(now: Date) -> [Rover] {
        let starts: [(String, String, String, String, Double, Double, String, Double, Int)] = [
            ("R01", "dev-r01", "子機1", "P2", -90, -20, "FIX", 0.012, 86),
            ("R02", "dev-r02", "子機2", "P5", -50, 20, "FLOAT", 0.16, 54),
            ("R03", "dev-r03", "子機3", "P7", 10, -40, "単独", 1.2, 41),
            ("R04", "dev-r04", "子機4", "P9", 20, 50, "FIX", 0.02, 62),
        ]
        return starts.map { item in
            let origin = SitePlane.project(latitude: CommandTowerDemoSite.originLatitude, longitude: CommandTowerDemoSite.originLongitude, zone: CommandTowerDemoSite.zone)
            var rover = Rover(
                no: item.0, device: item.1, name: item.2,
                northing: (origin?.northing ?? 0) + item.4 * CommandTowerDemoSite.layoutScale,
                easting: (origin?.easting ?? 0) + item.5 * CommandTowerDemoSite.layoutScale,
                heading: 30, hacc: item.7, battery: item.8, fix: item.6,
                source: item.6 == "単独" ? "" : "NTRIP", age: item.6 == "FLOAT" ? 12 : 1.2,
                correctionOK: item.6 == "FIX", lastAt: now, staleAfter: nil,
                target: item.3, speed: item.0 == "R04" ? 2.4 : 3.2
            )
            let geo = CommandTowerDemoSite.geo(northing: rover.northing, easting: rover.easting)
            rover.latitude = geo.latitude
            rover.longitude = geo.longitude
            return rover
        }
    }

    private static func seedObservations(now: Date) -> [PendingObservation] {
        let p3 = CommandTowerDemoSite.spot(named: "P3")!
        let p6 = CommandTowerDemoSite.spot(named: "P6")!
        return [
            PendingObservation(
                candidate: ReviewCandidate(obsID: "obs-demo-seed-1", pointUUID: "pt-p3", pointName: "P3", roverNo: "R01",
                                           solution: .fix, horizontalAccuracyMeters: 0.012, northing: p3.northing + 0.01, easting: p3.easting, deltaMeters: 0.02),
                markName: "P3", solution: .fix, northing: p3.northing + 0.01, easting: p3.easting, recordedAt: now
            ),
            PendingObservation(
                candidate: ReviewCandidate(obsID: "obs-demo-seed-2", pointUUID: "pt-p6", pointName: "P6", roverNo: "R02",
                                           solution: .float, horizontalAccuracyMeters: 0.18, northing: p6.northing + 0.03, easting: p6.easting, deltaMeters: 0.05),
                markName: "P6", solution: .float, northing: p6.northing + 0.03, easting: p6.easting, recordedAt: now
            ),
        ]
    }

    private static func seedConflict() -> [String: Any] {
        [
            "cid": "demo-conflict-1",
            "site_id": CommandTowerDemoSite.siteID,
            "point_uuid": "P2",
            "point_id": "P2",
            "pid": "P2",
            "name": "P2",
            "kind": "adopt_vs_adopt",
            "server": ["N": 48.0, "E": 36.0],
            "incoming": ["N": 48.2, "E": 36.1],
            "server_json": "{\"N\":48,\"E\":36}",
            "incoming_json": "{\"N\":48.2,\"E\":36.1}",
            "server_by": "iPad-1",
            "incoming_by": "iPad-2",
            "opened_at": "2026-12-29T01:00:00Z",
            "status": "open",
        ]
    }

    private func meJSON() -> [String: Any] {
        [
            "device_id": "demo-pad", "kind": "ipad", "mode": "commander",
            "site_id": CommandTowerDemoSite.siteID, "site_no": CommandTowerDemoSite.siteNo,
            "crs": CommandTowerDemoSite.crs,
            "capabilities": [
                "advance_sync": 1, "book_read": true, "pending_observations": true, "conflicts": true, "newpoint": true,
                "drawings": true, "drawings_export": ["dxf"],
                "symbols": TowerSketchCodes.symbolCodes,
                "colors": TowerSketchCodes.colorCodes,
                "line_styles": TowerSketchCodes.lineStyleCodes,
            ],
        ]
    }

    private func bookJSON() -> [String: Any] {
        [
            "site_id": CommandTowerDemoSite.siteID,
            "version": bookVersion,
            "full": true,
            "crs": CommandTowerDemoSite.crs,
            "points": allSpotsLocked().compactMap { spot -> [String: Any]? in
                let pid = pidLocked(for: spot)
                let key = PointName.key(pid)
                let nameKey = PointName.key(spot.name)
                if tombstoned.contains(key) || tombstoned.contains(nameKey) {
                    return ["point_id": pid, "pid": pid, "point_uuid": pid, "name": spot.name, "tombstoned": true]
                }
                var row: [String: Any] = [
                    "point_id": pid, "pid": pid, "point_uuid": pid,
                    "legacy_short_id": pid == spot.name && spot.name.hasPrefix("P"),
                    "name": spot.name, "N": spot.northing, "E": spot.easting,
                    "lat": spot.latitude, "lon": spot.longitude, "tombstoned": false,
                    "position_source": (adoptedBook[key] ?? adoptedBook[nameKey]) == nil ? "design" : "adopted",
                ]
                if extraSpots[key] != nil || extraSpots.values.contains(where: { PointName.key($0.name) == nameKey }) {
                    row["work_class"] = "newpoint"
                }
                if let adopted = adoptedBook[key] ?? adoptedBook[nameKey] { row["adopted"] = adopted }
                if let fix = measuredLocked(for: spot) {
                    row["last_measured"] = ["obs_id": fix.obsID as Any, "N": fix.n as Any, "E": fix.e as Any, "height": fix.h as Any]
                    if adoptedBook[key] == nil && adoptedBook[nameKey] == nil { row["position_source"] = "measured" }
                }
                return row
            },
            "pending_observations": pendingBookJSON(),
            "open_conflicts": conflicts.filter { ($0["status"] as? String) == "open" }.count,
        ]
    }

    private func pendingBookJSON() -> [[String: Any]] {
        var seen = Set<String>()
        var rows: [[String: Any]] = []
        for item in observations {
            let obs = item.candidate.obsID
            guard seen.insert(obs).inserted else { continue }
            rows.append([
                "obs_id": obs, "point_id": item.candidate.pointUUID, "pid": item.markName,
                "point_name": item.markName, "rover_no": item.candidate.roverNo,
                "N": item.northing, "E": item.easting, "fix_state": item.solution == .fix ? "fix" : "float",
            ])
        }
        for (key, fix) in measured {
            guard adoptedBook[key] == nil, let obs = fix.obsID, seen.insert(obs).inserted else { continue }
            rows.append([
                "obs_id": obs, "point_id": key, "pid": key, "point_name": extraSpots[key]?.name ?? key,
                "N": fix.n as Any, "E": fix.e as Any, "height": fix.h as Any, "fix_state": "fix",
            ])
        }
        return rows
    }

    private func isDoneLocked(_ name: String) -> Bool {
        let key = PointName.key(name)
        if donePoints.contains(key) { return true }
        guard let spot = spotLocked(named: name) else { return false }
        return donePoints.contains(PointName.key(spot.name)) || donePoints.contains(PointName.key(pidLocked(for: spot)))
    }

    private func roverLocked(forTarget target: String) -> String? {
        if let rover = assignments[PointName.key(target)] { return rover }
        guard let spot = spotLocked(named: target) else { return nil }
        return roverLocked(for: spot)
    }

    private func adoptBook(pid: String, body: [String: Any]?) -> Reply {
        let key = PointName.key(pid)
        bookVersion += 1
        if let value = body?["value"] as? [String: Any] {
            adoptedBook[key] = [
                "N": (value["N"] as? NSNumber)?.doubleValue ?? 0,
                "E": (value["E"] as? NSNumber)?.doubleValue ?? 0,
            ]
        } else if let obs = body?["obs_id"] as? String,
                  let item = observations.first(where: { $0.candidate.obsID == obs }) {
            adoptedBook[key] = ["N": item.northing, "E": item.easting]
        } else if let fix = measured[key] {
            adoptedBook[key] = ["N": fix.n ?? 0, "E": fix.e ?? 0]
        }
        adoptedPoints.insert(key)
        donePoints.insert(key)
        return Reply(status: 200, json: ["point_id": pid, "pid": pid, "point_uuid": pid, "version": bookVersion, "state": "passed"])
    }

    private func tombstoneBook(pid: String, body: [String: Any]?) -> Reply {
        let key = PointName.key(pid)
        let restore = body?["restore"] as? Bool ?? false
        if restore { tombstoned.remove(key) } else { tombstoned.insert(key) }
        bookVersion += 1
        return Reply(status: 200, json: ["ok": true, "version": bookVersion, "point_id": pid])
    }

    private func resolveConflict(cid: String, body: [String: Any]?) -> Reply {
        guard let index = conflicts.firstIndex(where: { ($0["cid"] as? String) == cid }) else {
            return Reply(status: 404, json: ["error": "no_conflict"])
        }
        let reason = (body?["reason"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { return Reply(status: 400, json: ["error": "reason_required"]) }
        conflicts[index]["status"] = "resolved"
        bookVersion += 1
        return Reply(status: 200, json: ["version": bookVersion])
    }

    private func createNewPoint(_ body: [String: Any]?) -> Reply {
        let name = (body?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "NP1"
        let pid = UUID().uuidString.lowercased()
        let n = (body?["n"] as? NSNumber)?.doubleValue ?? 0
        let e = (body?["e"] as? NSNumber)?.doubleValue ?? 0
        let lat = (body?["lat"] as? NSNumber)?.doubleValue
        let lon = (body?["lon"] as? NSNumber)?.doubleValue
        let geo = CommandTowerDemoSite.geo(northing: n, easting: e)
        extraSpots[PointName.key(pid)] = CommandTowerDemoSite.Spot(
            name: name, northing: n, easting: e,
            latitude: lat ?? geo.latitude, longitude: lon ?? geo.longitude)
        manifestPoints.append([
            "pid": pid, "name": name, "uuid": pid, "work_class": "newpoint",
            "n": n, "e": e, "lat": lat ?? geo.latitude, "lon": lon ?? geo.longitude,
        ])
        if let rover = body?["rover_no"] as? String, !rover.isEmpty {
            assignments[PointName.key(pid)] = PointName.key(rover)
            assignVersion += 1
            retargetLocked()
        }
        bookVersion += 1
        return Reply(status: 200, json: [
            "pid": pid, "point_uuid": pid, "name": name, "work_class": "newpoint",
            "rover_no": body?["rover_no"] as Any, "state": "assigned",
            "pack_version": manifestVersion, "assign_version": assignVersion, "warnings": [],
        ])
    }

    private func drawingsJSON(includeCodes: Bool) -> [String: Any] {
        var json: [String: Any] = [
            "site_id": CommandTowerDemoSite.siteID,
            "version": drawingVersion,
            "shapes": drawingShapes.filter { ($0["deleted"] as? Bool) != true },
            "symbols": drawingSymbols,
        ]
        if includeCodes {
            json["codes"] = [
                "symbols": TowerSketchCodes.symbolCodes,
                "colors": TowerSketchCodes.colorCodes,
                "line_styles": TowerSketchCodes.lineStyleCodes,
            ]
        }
        return json
    }

    private func putDrawings(_ body: [String: Any]?) -> Reply {
        let idem = body?["idem_key"] as? String ?? ""
        if !idem.isEmpty, let replay = drawingIdem[idem] {
            var json = replay
            json["replayed"] = true
            return Reply(status: 200, json: json)
        }
        let base = (body?["base_version"] as? NSNumber)?.intValue ?? -1
        guard base == drawingVersion else {
            return Reply(status: 409, json: ["error": "version_mismatch", "current": drawingVersion])
        }
        for shape in body?["shapes"] as? [[String: Any]] ?? [] {
            guard let sid = shape["shape_id"] as? String else { continue }
            drawingShapes.removeAll { ($0["shape_id"] as? String) == sid }
            if (shape["deleted"] as? Bool) != true { drawingShapes.append(shape) }
        }
        for symbol in body?["symbols"] as? [[String: Any]] ?? [] {
            guard let pid = symbol["point_id"] as? String else { continue }
            if symbol["symbol_code"] is NSNull || symbol["symbol_code"] == nil {
                drawingSymbols[pid] = nil
            } else if let code = symbol["symbol_code"] as? String {
                drawingSymbols[pid] = code
            }
        }
        drawingVersion += 1
        let json = drawingsJSON(includeCodes: false)
        if !idem.isEmpty { drawingIdem[idem] = json }
        return Reply(status: 200, json: json)
    }

    private func exportDXF(query: String?) -> Reply {
        let format = query?.split(separator: "&").compactMap { part -> String? in
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, kv[0] == "format" else { return nil }
            return String(kv[1])
        }.first ?? "dxf"
        guard format == "dxf" else { return Reply(status: 400, json: ["error": "unsupported_format"]) }
        let text = "0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n"
        return Reply(status: 200, json: [:], data: Data(text.utf8), contentType: "application/dxf")
    }
}

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// デモの業務口。`demo.invalid` だけを受ける。
public final class CommandTowerDemoGateway: URLProtocol {
    nonisolated(unsafe) public static var server = CommandTowerDemoServer()

    public override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == CommandTowerDemoSite.host
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    public override func stopLoading() {}

    public override func startLoading() {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        var bodyData = request.httpBody
        if bodyData == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            bodyData = data
        }
        let body = bodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let reply = Self.server.reply(method: method, path: path, body: body, query: request.url?.query)
        let data = reply.data ?? ((try? JSONSerialization.data(withJSONObject: reply.json)) ?? Data("{}".utf8))
        let url = request.url ?? URL(string: "https://\(CommandTowerDemoSite.host)/")!
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": reply.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

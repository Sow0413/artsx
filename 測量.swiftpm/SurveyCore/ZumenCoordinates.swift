import Foundation

/// サーバーが返した座標の1点。`x` は北、`y` は東。入れ替えない。
public struct ZumenReturnedPoint: Equatable, Sendable {
    public var name: String
    public var northingMeters: Double
    public var eastingMeters: Double
    public var heightMeters: Double?

    public init(name: String, northingMeters: Double, eastingMeters: Double, heightMeters: Double?) {
        self.name = name
        self.northingMeters = northingMeters
        self.eastingMeters = eastingMeters
        self.heightMeters = heightMeters
    }
}

/// GET `/zahyo` で揃えた一覧。
public struct ZumenReturnedList: Equatable, Sendable {
    public var name: String
    public var sha256: String
    public var count: Int
    public var heightKind: String
    public var zone: Int?
    public var notes: [String]
    public var points: [ZumenReturnedPoint]

    public init(
        name: String,
        sha256: String,
        count: Int,
        heightKind: String,
        zone: Int?,
        notes: [String],
        points: [ZumenReturnedPoint]
    ) {
        self.name = name
        self.sha256 = sha256
        self.count = count
        self.heightKind = heightKind
        self.zone = zone
        self.notes = notes
        self.points = points
    }

    public var hidesGroundHeight: Bool {
        heightKind == "不明" || heightKind == "高さなし"
    }

    public var countMatches: Bool { count == points.count }

    /// 北=X、東=Y のまま座標簿の行にする。CSV には直さない。地上高の印は付けない。
    public func bookEntries(zone: Int, recordedAt: Date = Date()) -> [CoordinateBookEntry] {
        points.compactMap { point in
            guard let geo = PlaneRectangular.inverse(
                northingMeters: point.northingMeters,
                eastingMeters: point.eastingMeters,
                zone: zone
            ) else { return nil }
            let height = hidesGroundHeight ? nil : point.heightMeters
            let ellipsoidal = heightKind == "楕円体高" ? height : nil
            let orthometric = heightKind == "標高" ? height : nil
            return CoordinateBookEntry(
                name: point.name,
                latitudeDegrees: geo.latitudeDegrees,
                longitudeDegrees: geo.longitudeDegrees,
                ellipsoidalHeightMeters: ellipsoidal,
                orthometricHeightMeters: orthometric,
                horizontalAccuracyMeters: 0,
                verticalAccuracyMeters: nil,
                satelliteCount: nil,
                fixDurationSeconds: 0,
                recordedAt: recordedAt,
                kind: "図面座標",
                source: "zumen",
                poleHeightApplied: nil
            )
        }
    }

    /// 既存の座標簿の取り込みが読む CSV。北=X、東=Y。地上高の印は付けない。
    public func bookCSV() -> Data {
        var lines = ["点名,北,東,標高,楕円体高"]
        let writeHeight = !hidesGroundHeight
        for point in points {
            let height = writeHeight ? point.heightMeters : nil
            let ortho: String
            let ellip: String
            if let height {
                if heightKind == "楕円体高" {
                    ortho = ""
                    ellip = Self.plain(height)
                } else if heightKind == "標高" {
                    ortho = Self.plain(height)
                    ellip = ""
                } else {
                    ortho = ""
                    ellip = ""
                }
            } else {
                ortho = ""
                ellip = ""
            }
            lines.append("\(Self.csv(point.name)),\(Self.plain(point.northingMeters)),\(Self.plain(point.eastingMeters)),\(ortho),\(ellip)")
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    private static func csv(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return raw
    }

    private static func plain(_ value: Double) -> String {
        String(value)
    }
}

public enum ZumenCoordinatePage {
    public static func parse(_ body: Data) -> (
        name: String,
        sha256: String,
        count: Int,
        heightKind: String,
        zone: Int?,
        notes: [String],
        start: Int,
        next: Int?,
        points: [ZumenReturnedPoint]
    )? {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        guard let sha = obj["sha256"] as? String, !sha.isEmpty else { return nil }
        let name = obj["na"] as? String ?? ""
        let count = intValue(obj["kazu"]) ?? 0
        let heightKind = obj["takasa_shurui"] as? String ?? "不明"
        let zone = intValue(obj["kei"])
        let notes = ZumenReply.stringList(obj["chui"])
        let start = intValue(obj["kara"]) ?? 0
        let next = intValue(obj["tsugi"])
        let rows = obj["ten"] as? [[String: Any]] ?? []
        var points: [ZumenReturnedPoint] = []
        for row in rows {
            guard let pointName = row["na"] as? String, !pointName.isEmpty,
                  let north = doubleValue(row["x"]),
                  let east = doubleValue(row["y"]) else { continue }
            let height: Double?
            if row["z"] == nil || row["z"] is NSNull {
                height = nil
            } else {
                height = doubleValue(row["z"])
            }
            points.append(ZumenReturnedPoint(
                name: pointName,
                northingMeters: north,
                eastingMeters: east,
                heightMeters: height
            ))
        }
        return (name, sha.lowercased(), count, heightKind, zone, notes, start, next, points)
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if raw == nil || raw is NSNull { return nil }
        if let n = raw as? Int { return n }
        if let n = raw as? Double { return Int(n) }
        if let n = raw as? NSNumber { return n.intValue }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if raw == nil || raw is NSNull { return nil }
        if let n = raw as? Double { return n }
        if let n = raw as? Int { return Double(n) }
        if let n = raw as? NSNumber { return n.doubleValue }
        return nil
    }
}

public enum ZumenZoneGate {
    /// 利用者が選んだ現場の系と、返った系が違う時は取り込まない。
    public static func conflict(returned: Int?, site: Int?, siteChosen: Bool) -> String? {
        guard siteChosen, let site, let returned, site != returned else { return nil }
        return ZumenCopy.zoneMismatch(returned: returned, site: site)
    }
}

public enum ZumenBookImport {
    public struct Result: Equatable, Sendable {
        public var added: [CoordinateBookEntry]
        public var skippedNames: [String]

        public init(added: [CoordinateBookEntry], skippedNames: [String]) {
            self.added = added
            self.skippedNames = skippedNames
        }
    }

    /// 同じ名前でも座標が違えば別の記録として入れる。同じ名前で同じ座標の点は入れない。既存の行は変えない。
    public static func prepare(entries: [CoordinateBookEntry], existing: [CoordinateBookEntry]) -> Result {
        var kept = existing
        var added: [CoordinateBookEntry] = []
        var skipped: [String] = []
        for raw in entries {
            var entry = CoordinateBookIdentity.ensuringRecordID(raw)
            if CoordinateBookIdentity.containsIdentical(entry, in: kept) {
                skipped.append(entry.name)
                continue
            }
            if kept.contains(where: { CoordinateBookIdentity.resolvedRecordID($0) == entry.recordID }) {
                entry.recordID = CoordinateBookIdentity.newRecordID()
            }
            kept.append(entry)
            added.append(entry)
        }
        return Result(added: added, skippedNames: skipped)
    }

    public static func nameKey(_ name: String) -> String {
        CoordinateBookIdentity.nameKey(name)
    }
}

public enum ZumenCoordinateFetch {
    public static let pageSize = 5000
    public static let restartLimit = 3

    public enum Outcome: Equatable, Sendable {
        case list(ZumenReturnedList)
        /// 口の無い古いサーバー、または座標がまだ無い。
        case unavailable
        case failed(ZumenFailure)
    }

    /// `tsugi` が null まで取る。途中で sha256 が変わったら初めから取り直す。
    public static func fetchAll(
        site: String,
        client: ZumenClient,
        includeSurveyor: Bool,
        uploadedSHA256: String?
    ) async -> Outcome {
        var restarts = 0
        while true {
            switch await fetchOnce(site: site, client: client, includeSurveyor: includeSurveyor) {
            case .unavailable:
                return .unavailable
            case let .failed(failure):
                return .failed(failure)
            case let .changed(sha):
                _ = sha
                restarts += 1
                if restarts > restartLimit {
                    return .failed(ZumenFailure(name: "", reason: "座標の一覧が途中で変わりました。もう一度送ってください。"))
                }
            case let .list(list):
                if let uploaded = uploadedSHA256?.lowercased(), !uploaded.isEmpty, uploaded != list.sha256 {
                    return .failed(ZumenFailure(name: list.name, reason: ZumenCopy.hashMismatch))
                }
                return .list(list)
            }
        }
    }

    private enum PageWalk {
        case list(ZumenReturnedList)
        case unavailable
        case failed(ZumenFailure)
        case changed(String)
    }

    private static func fetchOnce(site: String, client: ZumenClient, includeSurveyor: Bool) async -> PageWalk {
        var start = 0
        var collected: [ZumenReturnedPoint] = []
        var header: (name: String, sha256: String, count: Int, heightKind: String, zone: Int?, notes: [String])?
        while true {
            switch await client.getCoordinates(site: site, start: start, count: pageSize, includeSurveyor: includeSurveyor) {
            case let .failure(failure):
                return .failed(failure)
            case let .success(pair):
                let code = pair.0
                let body = pair.1
                if code == 404 { return .unavailable }
                if let reason = ZumenReply.ayamari(code: code, body: body) {
                    return .failed(ZumenFailure(name: "", reason: reason))
                }
                guard let page = ZumenCoordinatePage.parse(body) else {
                    return .failed(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
                }
                if let header, header.sha256 != page.sha256 {
                    return .changed(page.sha256)
                }
                if header == nil {
                    header = (page.name, page.sha256, page.count, page.heightKind, page.zone, page.notes)
                }
                collected.append(contentsOf: page.points)
                if let next = page.next {
                    guard next > start else {
                        return .failed(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
                    }
                    start = next
                    continue
                }
                guard let header else {
                    return .failed(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
                }
                let list = ZumenReturnedList(
                    name: header.name,
                    sha256: header.sha256,
                    count: header.count,
                    heightKind: header.heightKind,
                    zone: header.zone,
                    notes: header.notes,
                    points: collected
                )
                if header.count != collected.count {
                    return .failed(ZumenFailure(name: header.name, reason: ZumenCopy.countMismatch))
                }
                return .list(list)
            }
        }
    }
}

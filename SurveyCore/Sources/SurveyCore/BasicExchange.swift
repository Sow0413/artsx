import Foundation

/// 座標簿の CSV / SIMA を読み戻す。書き出しと同じ列を受け取る。
public enum CoordinateExchange {
    public static func parse(data: Data, filename: String, zone: Int) -> [CoordinateBookEntry] {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS) else { return [] }
        if looksLikeSIMA(text, filename: filename) {
            return parseSIMA(text, zone: zone)
        }
        return parseCSV(text, zone: zone)
    }

    public static func parseCSV(_ text: String, zone: Int) -> [CoordinateBookEntry] {
        let rows = text.split(whereSeparator: \.isNewline).map { String($0) }.filter { !$0.isEmpty }
        guard let header = rows.first else { return [] }
        let columns = split(header)
        let index = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1, $0) })
        return rows.dropFirst().compactMap { row in
            let fields = split(row)
            func field(_ name: String) -> String {
                guard let offset = index[name], offset < fields.count else { return "" }
                return fields[offset]
            }
            let name = field("点名")
            guard !name.isEmpty else { return nil }
            let latitude = Double(field("緯度"))
            let longitude = Double(field("経度"))
            let north = Double(field("北"))
            let east = Double(field("東"))
            let geo: (latitudeDegrees: Double, longitudeDegrees: Double)?
            if let latitude, let longitude {
                geo = (latitude, longitude)
            } else if let north, let east {
                geo = PlaneRectangular.inverse(northingMeters: north, eastingMeters: east, zone: zone)
            } else {
                geo = nil
            }
            guard let geo else { return nil }
            return CoordinateBookEntry(
                name: name,
                latitudeDegrees: geo.latitudeDegrees,
                longitudeDegrees: geo.longitudeDegrees,
                ellipsoidalHeightMeters: Double(field("楕円体高")),
                orthometricHeightMeters: Double(field("標高")),
                horizontalAccuracyMeters: Double(field("水平精度m")) ?? 0,
                verticalAccuracyMeters: Double(field("高さ精度m")),
                satelliteCount: nil,
                fixDurationSeconds: Double(field("秒数")) ?? 0,
                recordedAt: ObservationCondition.stamp.date(from: field("観測時刻")) ?? Date(),
                kind: field("種類").nilIfEmpty,
                source: field("出典").nilIfEmpty,
                solution: solution(field("解")),
                receiverLabel: field("機器").nilIfEmpty,
                satelliteNote: field("衛星").nilIfEmpty,
                name2: field("名前2").nilIfEmpty,
                poleHeightApplied: appliedFlag(field("ポール高適用"))
            )
        }
    }

    /// 最初の平面点。緯度経度だけの CSV は nil。
    public static func firstPlane(data: Data, filename: String) -> (northing: Double, easting: Double)? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS) else { return nil }
        if text.contains("latitude_deg") { return nil }
        if looksLikeSIMA(text, filename: filename) {
            for raw in text.split(whereSeparator: \.isNewline) {
                let fields = split(String(raw))
                guard fields.first == "A01", fields.count >= 5,
                      let north = Double(fields[3]), let east = Double(fields[4]) else { continue }
                return (north, east)
            }
            return nil
        }
        let rows = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        guard let header = rows.first else { return nil }
        let columns = split(header)
        let index = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1, $0) })
        guard let northIndex = index["北"], let eastIndex = index["東"] else { return nil }
        for row in rows.dropFirst() {
            let fields = split(row)
            guard northIndex < fields.count, eastIndex < fields.count,
                  let north = Double(fields[northIndex]), let east = Double(fields[eastIndex]) else { continue }
            return (north, east)
        }
        return nil
    }

    public static func parseSIMA(_ text: String, zone: Int) -> [CoordinateBookEntry] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let fields = split(String(raw))
            guard fields.first == "A01", fields.count >= 6 else { return nil }
            let name = fields[2]
            guard !name.isEmpty, let north = Double(fields[3]), let east = Double(fields[4]) else { return nil }
            guard let geo = PlaneRectangular.inverse(northingMeters: north, eastingMeters: east, zone: zone) else { return nil }
            return CoordinateBookEntry(
                name: name,
                latitudeDegrees: geo.latitudeDegrees,
                longitudeDegrees: geo.longitudeDegrees,
                ellipsoidalHeightMeters: nil,
                horizontalAccuracyMeters: 0,
                verticalAccuracyMeters: nil,
                satelliteCount: nil,
                fixDurationSeconds: 0,
                recordedAt: Date(),
                kind: "取込",
                source: "SIMA"
            )
        }
    }

    /// SIMA は行の先頭が A01。CSV の点名に A01 が入っていても、SIMA とは見ない。
    /// 1行目が見出しなら CSV とみなす。点名がちょうど A01 でも同じ。
    public static func looksLikeSIMA(_ text: String, filename: String) -> Bool {
        if filename.lowercased().hasSuffix("sima") || filename.lowercased().hasSuffix("sim") { return true }
        let lines = text.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        if let first = lines.first, looksLikeCSVHeader(first) { return false }
        return lines.contains { $0.hasPrefix("A01,") }
    }

    private static func looksLikeCSVHeader(_ line: String) -> Bool {
        let fields = split(line)
        if fields.contains("点名") { return true }
        if fields.contains("緯度"), fields.contains("経度") { return true }
        if fields.contains("北"), fields.contains("東") { return true }
        return false
    }

    private static func split(_ line: String) -> [String] {
        line.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
    }

    private static func appliedFlag(_ raw: String) -> Bool? {
        switch raw {
        case "1", "true", "TRUE": return true
        case "0", "false", "FALSE": return false
        default: return nil
        }
    }

    private static func solution(_ label: String) -> FixQuality? {
        switch label {
        case "FIX": return .rtkFix
        case "FLOAT": return .float
        case "DGPS": return .dgps
        case "CLAS": return .clas
        case "単独": return .standalone
        default: return nil
        }
    }
}

/// プロジェクトと座標簿だけを1ファイルにする。再インストールのあとは、このファイルから戻す。
public struct BasicBackup: Codable, Equatable, Sendable {
    public static let format = "artsx-basic-1"
    public var format: String
    public var projects: [Item]

    public struct Item: Codable, Equatable, Sendable {
        public var project: SurveyProject
        public var points: [CoordinateBookEntry]
        /// この現場の接頭辞。古いバックアップには無い。
        public var prefix: String?
        /// 接頭辞ごとの使用済み最大番号。古いバックアップには無い。
        public var sequence: [String: Int]?

        public init(project: SurveyProject, points: [CoordinateBookEntry], prefix: String? = nil, sequence: [String: Int]? = nil) {
            self.project = project
            self.points = points
            self.prefix = prefix
            self.sequence = sequence
        }
    }

    public init(format: String = BasicBackup.format, projects: [Item]) {
        self.format = format
        self.projects = projects
    }

    public static func capture(at root: URL) -> BasicBackup {
        let site = root.deletingLastPathComponent()
        let prefixes = PointPrefixStore.load(from: site)
        let sequences = PointSequenceStore.load(from: site)
        let projects = (try? ProjectStore.list(at: root)) ?? []
        let items = projects.map { project in
            let stored = prefixes.prefix(project: project.name, record: nil)
            return Item(
                project: project,
                points: ProjectStore.coordinateBookEntries(projectName: project.name, at: root),
                prefix: stored.isEmpty ? nil : stored,
                sequence: sequences.highWater[project.name]
            )
        }
        return BasicBackup(projects: items)
    }

    public func data() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(self)
    }

    public static func load(_ data: Data) -> BasicBackup? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(BasicBackup.self, from: data)
    }

    @discardableResult
    public func restore(at root: URL) throws -> Int {
        guard format == Self.format else { throw ProjectStoreError.unreadable }
        var count = 0
        let site = root.deletingLastPathComponent()
        var prefixes = PointPrefixStore.load(from: site)
        var sequences = PointSequenceStore.load(from: site)
        for item in projects {
            if (try? ProjectStore.projectDirectory(item.project.name, at: root)) == nil {
                _ = try ProjectStore.create(name: item.project.name, at: root, now: item.project.createdAt)
            }
            try ProjectStore.save(item.project, at: root)
            if !item.points.isEmpty {
                try ProjectStore.saveCoordinates(item.points, projectName: item.project.name, at: root)
            }
            if let prefix = item.prefix, let clean = PointNamer.normalizePrefix(prefix) {
                prefixes.setPrefix(clean, project: item.project.name, record: nil)
            }
            if let sequence = item.sequence {
                var siteSequence = sequences.highWater[item.project.name] ?? [:]
                for (prefix, number) in sequence {
                    siteSequence[prefix] = max(siteSequence[prefix] ?? 0, number)
                }
                sequences.highWater[item.project.name] = siteSequence
            } else {
                let prefix = item.prefix ?? PointNamer.defaultPrefix
                sequences.note(project: item.project.name, prefix: prefix, names: item.points.map(\.name))
            }
            count += item.points.count
        }
        try? prefixes.save(to: site)
        try? sequences.save(to: site)
        return count
    }
}

/// 今の RTK 位置から、座標簿の点または入力した座標までの案内。姿勢センサは使わない。
public struct BasicStakeoutGuide: Equatable, Sendable {
    public var distanceMeters: Double
    public var azimuthDegrees: Double
    public var northMeters: Double
    public var eastMeters: Double
    public var heightMeters: Double?
    public var solution: FixQuality

    public var line: String {
        let height: String
        if let heightMeters, let shown = CoordinateText.cutFill(current: heightMeters, design: 0) {
            height = " \(shown)"
        } else {
            height = " 高さは未確認"
        }
        let quality: String
        switch solution {
        case .rtkFix: quality = "FIX"
        case .float: quality = "FLOAT"
        case .dgps: quality = "DGPS"
        case .clas: quality = "CLAS"
        case .standalone, .none: quality = "単独"
        }
        return String(
            format: "%.2fm 方位 %.1f° 北 %+.2fm 東 %+.2fm%@ %@",
            distanceMeters, azimuthDegrees, northMeters, eastMeters, height, quality
        )
    }
}

public enum BasicStakeout {
    public static func guide(
        from position: GeodeticPosition,
        to target: CoordinateBookEntry,
        zone: Int,
        targetEasting: Double? = nil,
        targetNorthing: Double? = nil,
        currentOrthometric: Double? = nil,
        designOrthometric: Double? = nil,
        currentOrthometricSource: String? = nil,
        designOrthometricSource: String? = nil,
        currentGroundReady: Bool = false
    ) -> BasicStakeoutGuide? {
        let height = CoordinateText.stakeoutDifference(
            currentEllipsoidal: position.ellipsoidalHeightMeters,
            currentOrthometric: currentOrthometric,
            designEllipsoidal: target.ellipsoidalHeightMeters,
            designOrthometric: designOrthometric ?? target.orthometricHeightMeters,
            currentOrthometricSource: currentOrthometricSource,
            designOrthometricSource: designOrthometricSource ?? (target.orthometricHeightMeters == nil ? nil : "kbm"),
            currentGroundReady: currentGroundReady,
            designGroundApplied: target.poleHeightApplied
        )
        if let targetEasting, let targetNorthing, targetEasting.isFinite, targetNorthing.isFinite,
           let here = PlaneRectangular.forward(
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            zone: zone
           ) {
            let north = targetNorthing - here.northingMeters
            let east = targetEasting - here.eastingMeters
            return BasicStakeoutGuide(
                distanceMeters: (north * north + east * east).squareRoot(),
                azimuthDegrees: azimuth(north: north, east: east),
                northMeters: north,
                eastMeters: east,
                heightMeters: height,
                solution: position.fixQuality
            )
        }
        guard let inverse = GRS80Geodesic.inverse(
            latitude1: position.latitudeDegrees,
            longitude1: position.longitudeDegrees,
            latitude2: target.latitudeDegrees,
            longitude2: target.longitudeDegrees
        ) else { return nil }
        guard let here = PlaneRectangular.forward(
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            zone: zone
        ), let there = PlaneRectangular.forward(
            latitudeDegrees: target.latitudeDegrees,
            longitudeDegrees: target.longitudeDegrees,
            zone: zone
        ) else { return nil }
        return BasicStakeoutGuide(
            distanceMeters: inverse.distanceMeters,
            azimuthDegrees: inverse.azimuthDegrees,
            northMeters: there.northingMeters - here.northingMeters,
            eastMeters: there.eastingMeters - here.eastingMeters,
            heightMeters: height,
            solution: position.fixQuality
        )
    }

    /// 北を0°、東を90°。平面の差から出す。測地の逆計算は使わない。
    private static func azimuth(north: Double, east: Double) -> Double {
        guard north != 0 || east != 0 else { return 0 }
        var degrees = atan2(east, north) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

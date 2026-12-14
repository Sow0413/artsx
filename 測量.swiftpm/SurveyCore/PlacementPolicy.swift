import Foundation

public enum ZoneSource: String, Codable, Sendable, Equatable {
    /// 人が系を選んだ。
    case chosen
    /// 図面 meta やファイルの EPSG、系の列。
    case epsg
    /// 都道府県から決めた。
    case prefecture
    /// 現在地や重心からの仮。
    case automatic
}

public enum ZoneLock {
    /// 人が選んだ系と meta の EPSG だけ、自動では上書きしない。
    public static func allows(_ incoming: ZoneSource, over current: ZoneSource?) -> Bool {
        switch incoming {
        case .chosen:
            return true
        case .epsg:
            return current != .chosen
        case .prefecture, .automatic:
            return current != .chosen && current != .epsg
        }
    }
}

public struct ControlCSVZoneDecision: Equatable, Sendable {
    public var zone: Int?
    public var source: ZoneSource?
    public var candidates: [Int]
    public var note: String?

    public init(zone: Int?, source: ZoneSource?, candidates: [Int], note: String?) {
        self.zone = zone
        self.source = source
        self.candidates = candidates
        self.note = note
    }
}

public enum ControlCSVZone {
    /// EPSG か系の列があればそれを使う。無ければ確定せず、重心の系を候補の先頭に置く。
    public static func decide(
        latitudes: [Double],
        longitudes: [Double],
        epsg: Int?,
        zoneColumn: Int?
    ) -> ControlCSVZoneDecision {
        if let epsg, let zone = SiteDXF.zone(forEPSG: epsg) {
            return ControlCSVZoneDecision(zone: zone, source: .epsg, candidates: [zone], note: nil)
        }
        if let zoneColumn, PlaneRectangular.zone(zoneColumn) != nil {
            return ControlCSVZoneDecision(zone: zoneColumn, source: .epsg, candidates: [zoneColumn], note: nil)
        }
        let count = min(latitudes.count, longitudes.count)
        var latitude = 0.0
        var longitude = 0.0
        var used = 0
        for index in 0..<count {
            let lat = latitudes[index]
            let lon = longitudes[index]
            guard lat.isFinite, lon.isFinite else { continue }
            latitude += lat
            longitude += lon
            used += 1
        }
        guard used > 0 else {
            return ControlCSVZoneDecision(zone: nil, source: nil, candidates: [], note: "系を選んでください。")
        }
        let meanLatitude = latitude / Double(used)
        let meanLongitude = longitude / Double(used)
        var candidates = PlaneZoneCatalog.zones(nearLatitude: meanLatitude, longitude: meanLongitude)
        if let centroid = PlaneZoneCatalog.centroidZone(latitudes: latitudes, longitudes: longitudes) {
            candidates.removeAll { $0 == centroid }
            candidates.insert(centroid, at: 0)
        }
        return ControlCSVZoneDecision(zone: nil, source: nil, candidates: candidates, note: "系を選んでください。")
    }

    /// 見出しの epsg または zone／系。最初のデータ行の値を読む。
    public static func declaredZone(in text: String) -> (epsg: Int?, zone: Int?) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let header = lines.first else { return (nil, nil) }
        let titles = header.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespaces)
        }
        let data = lines.dropFirst().first?.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        } ?? []
        func value(_ names: [String]) -> Int? {
            guard let index = titles.firstIndex(where: { title in
                names.contains(title) || names.contains(title.lowercased())
            }), index < data.count else { return nil }
            return Int(data[index])
        }
        return (value(["epsg"]), value(["zone", "系"]))
    }
}

public struct ZoneSelection: Equatable, Sendable {
    public var notice: String?
    public var usesAlignment: Bool

    public init(notice: String?, usesAlignment: Bool) {
        self.notice = notice
        self.usesAlignment = usesAlignment
    }
}

public enum ZoneConflict {
    public static func notice(alignmentZone: Int, projectZone: Int) -> String {
        "合わせは\(alignmentZone)系で作りました。現場は\(projectZone)系になっています。"
    }

    /// 系が違うときは知らせて、合わせをまだ適用しない。
    public static func onSelect(projectZone: Int?, alignmentZone: Int?) -> ZoneSelection {
        guard let alignmentZone else {
            return ZoneSelection(notice: nil, usesAlignment: false)
        }
        guard let projectZone else {
            return ZoneSelection(notice: nil, usesAlignment: true)
        }
        guard projectZone != alignmentZone else {
            return ZoneSelection(notice: nil, usesAlignment: true)
        }
        return ZoneSelection(notice: notice(alignmentZone: alignmentZone, projectZone: projectZone), usesAlignment: false)
    }
}

public enum AlignmentChoice {
    /// 最後に使った id。無ければ createdAt が最新。
    public static func current(_ records: [AlignmentRecord], lastUsedID: String?) -> AlignmentRecord? {
        if let lastUsedID, let match = records.first(where: { $0.id == lastUsedID }) {
            return match
        }
        return records.max { lhs, rhs in
            if lhs.createdAt == rhs.createdAt {
                if lhs.name == rhs.name { return lhs.version < rhs.version }
                return lhs.name < rhs.name
            }
            return lhs.createdAt < rhs.createdAt
        }
    }
}

public enum AlignmentSaveGate {
    /// 残差の数と対応点の数が同じときだけ保存する。
    public static func allows(residualCount: Int, pairCount: Int) -> Bool {
        pairCount >= 2 && residualCount == pairCount
    }
}

public enum AlignmentRefit {
    /// 固定中でも、残差の数が対応点と違うときは今の対応点から計算し直す。
    public static func fit(
        frozen: Bool,
        held: SimilarityFit?,
        pairs: [AlignmentPair],
        zone: Int,
        lockScale: Bool
    ) -> SimilarityFit? {
        if frozen, let held, held.residualsMeters.count == pairs.count {
            return held
        }
        return AlignmentSolver.fit(pairs: pairs, zone: zone, lockScale: lockScale)
    }
}

public enum MapCompose {
    /// 地図の重ねは、吸着と同じく有効な記録の composesAxis。
    public static func forMap(heldAlignmentIsSet: Bool, activeComposesAxis: Bool) -> Bool {
        _ = heldAlignmentIsSet
        return activeComposesAxis
    }
}

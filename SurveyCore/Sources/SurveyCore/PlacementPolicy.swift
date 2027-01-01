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
        "合わせは\(WorldCrsRegistry.label(alignmentZone))で作りました。現場は\(WorldCrsRegistry.label(projectZone))になっています。"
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
    /// 日本の系どうしは今までどおり全部。世界の座標系が絡む時は、同じ座標系で作った合わせだけを使う。
    public static func usable(_ records: [AlignmentRecord], zone: Int?) -> [AlignmentRecord] {
        guard let zone else { return records }
        let first = SiteCrsDefinition.firstID
        return records.filter { $0.zone == zone || ($0.zone < first && zone < first) }
    }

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

    /// 数に加え、計算した系と現場の系が同じときだけ保存する。
    public static func allows(residualCount: Int, pairCount: Int, fitZone: Int, siteZone: Int) -> Bool {
        allows(residualCount: residualCount, pairCount: pairCount) && fitZone == siteZone
    }
}

public struct ZoneStep: Equatable, Sendable {
    public var zone: Int
    public var source: ZoneSource?
    public var trustedZone: Int?
    public var alignmentApplied: Bool
    public var notice: String?

    public init(zone: Int, source: ZoneSource?, trustedZone: Int?, alignmentApplied: Bool, notice: String?) {
        self.zone = zone
        self.source = source
        self.trustedZone = trustedZone
        self.alignmentApplied = alignmentApplied
        self.notice = notice
    }
}

public enum SiteZoneFlow {
    public static func resolved(_ source: ZoneSource?) -> ZoneSource {
        source ?? .automatic
    }

    /// 自動と、出どころの無い古い現場は仮。人が選んだ系・EPSG・都道府県は確定に見せる。
    public static func looksConfirmed(_ source: ZoneSource?) -> Bool {
        switch resolved(source) {
        case .automatic: return false
        case .chosen, .epsg, .prefecture: return true
        }
    }

    /// 置くときは、覚えた系の出どころをそのまま渡す。空なら自動。
    public static func placeSource(trusted: ZoneSource?) -> ZoneSource {
        resolved(trusted)
    }

    public static func placeSheet(siteZone: Int, siteSource: ZoneSource?, trustedZone: Int, trustedSource: ZoneSource?) -> ZoneStep {
        let source = placeSource(trusted: trustedSource)
        guard ZoneLock.allows(source, over: resolved(siteSource)) else {
            return ZoneStep(zone: siteZone, source: siteSource, trustedZone: siteZone, alignmentApplied: false, notice: nil)
        }
        return ZoneStep(zone: trustedZone, source: source, trustedZone: trustedZone, alignmentApplied: false, notice: nil)
    }

    /// 錠で拒まれたときは trustedZone も現場の系も動かさない。
    public static func applyExplicit(
        siteZone: Int,
        siteSource: ZoneSource?,
        trustedZone: Int?,
        requested: Int,
        source: ZoneSource
    ) -> ZoneStep {
        let step = changeZone(
            zone: siteZone,
            source: siteSource,
            alignmentZone: nil,
            alignmentApplied: false,
            requested: requested,
            requestedSource: source
        )
        let trusted = step.zone == requested ? requested : trustedZone
        return ZoneStep(
            zone: step.zone,
            source: step.source,
            trustedZone: trusted,
            alignmentApplied: step.alignmentApplied,
            notice: step.notice
        )
    }

    /// 固定した合わせと系が違うときは、知らせて系を変えない。合わせも外さない。
    public static func changeZone(
        zone: Int,
        source: ZoneSource?,
        alignmentZone: Int?,
        alignmentApplied: Bool,
        requested: Int,
        requestedSource: ZoneSource
    ) -> ZoneStep {
        guard ZoneLock.allows(requestedSource, over: resolved(source)) else {
            return ZoneStep(zone: zone, source: source, trustedZone: zone, alignmentApplied: alignmentApplied, notice: nil)
        }
        if alignmentApplied, let alignmentZone, alignmentZone != requested {
            return ZoneStep(
                zone: zone,
                source: source,
                trustedZone: zone,
                alignmentApplied: true,
                notice: ZoneConflict.notice(alignmentZone: alignmentZone, projectZone: requested)
            )
        }
        return ZoneStep(zone: requested, source: requestedSource, trustedZone: requested, alignmentApplied: alignmentApplied, notice: nil)
    }

    /// override が false のときは系を書かない。書くときは合わせとの食い違いを知らせて止める。
    public static func refreshZone(
        override: Bool,
        zone: Int,
        source: ZoneSource?,
        alignmentZone: Int?,
        alignmentApplied: Bool,
        decidedZone: Int?,
        decidedSource: ZoneSource
    ) -> ZoneStep {
        guard override, let decidedZone else {
            return ZoneStep(zone: zone, source: source, trustedZone: zone, alignmentApplied: alignmentApplied, notice: nil)
        }
        return changeZone(
            zone: zone,
            source: source,
            alignmentZone: alignmentZone,
            alignmentApplied: alignmentApplied,
            requested: decidedZone,
            requestedSource: decidedSource
        )
    }

    /// 人がボタンで選んだ系は chosen。自動の判断は automatic。
    public static func planeBookSource(personChose: Bool, current: ZoneSource?) -> ZoneSource {
        if personChose { return .chosen }
        return resolved(current)
    }
}

public struct SheetHold: Equatable, Sendable {
    public var trustedZone: Int?
    public var trustedSource: ZoneSource?
    public var candidateZone: Int?
    public var candidateSource: ZoneSource?

    public init(trustedZone: Int?, trustedSource: ZoneSource?, candidateZone: Int?, candidateSource: ZoneSource?) {
        self.trustedZone = trustedZone
        self.trustedSource = trustedSource
        self.candidateZone = candidateZone
        self.candidateSource = candidateSource
    }
}

public struct SheetPlace: Equatable, Sendable {
    public var placed: Bool
    public var zone: Int
    public var source: ZoneSource?
    public var trustedZone: Int?
    public var trustedSource: ZoneSource?
    public var notice: String?

    public init(placed: Bool, zone: Int, source: ZoneSource?, trustedZone: Int?, trustedSource: ZoneSource?, notice: String?) {
        self.placed = placed
        self.zone = zone
        self.source = source
        self.trustedZone = trustedZone
        self.trustedSource = trustedSource
        self.notice = notice
    }
}

public struct AxisStep: Equatable, Sendable {
    public var axis: DrawingAxis
    public var shouldRefresh: Bool

    public init(axis: DrawingAxis, shouldRefresh: Bool) {
        self.axis = axis
        self.shouldRefresh = shouldRefresh
    }
}

public enum SheetZoneGate {
    /// meta の系は候補だけ。trustedZone は書かない。
    public static func hold(trustedZone: Int?, trustedSource: ZoneSource?, sidecarZone: Int?) -> SheetHold {
        SheetHold(
            trustedZone: trustedZone,
            trustedSource: trustedSource,
            candidateZone: sidecarZone,
            candidateSource: sidecarZone == nil ? nil : .epsg
        )
    }

    /// 図面が宣言した系と現場の系が違うときは置かない。
    public static func place(
        siteZone: Int,
        siteSource: ZoneSource?,
        trustedZone: Int?,
        trustedSource: ZoneSource?,
        declaredZone: Int?,
        declaredSource: ZoneSource?
    ) -> SheetPlace {
        if let declaredZone, declaredZone != siteZone {
            return SheetPlace(
                placed: false,
                zone: declaredZone,
                source: siteSource,
                trustedZone: trustedZone,
                trustedSource: trustedSource,
                notice: ZoneConflict.notice(alignmentZone: declaredZone, projectZone: siteZone)
            )
        }
        let zone = trustedZone ?? siteZone
        let source = SiteZoneFlow.placeSource(trusted: trustedSource)
        guard ZoneLock.allows(source, over: SiteZoneFlow.resolved(siteSource)) else {
            return SheetPlace(
                placed: false,
                zone: siteZone,
                source: siteSource,
                trustedZone: trustedZone,
                trustedSource: trustedSource,
                notice: ZoneConflict.notice(alignmentZone: zone, projectZone: siteZone)
            )
        }
        return SheetPlace(
            placed: true,
            zone: zone,
            source: source,
            trustedZone: zone,
            trustedSource: source,
            notice: nil
        )
    }

    /// 軸は系が変わらなくても入れる。入れたら描き直す。
    public static func applyAxis(current: DrawingAxis, decided: DrawingAxis?, zoneWillChange: Bool) -> AxisStep {
        _ = zoneWillChange
        guard let decided, decided != current else {
            return AxisStep(axis: current, shouldRefresh: false)
        }
        return AxisStep(axis: decided, shouldRefresh: true)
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

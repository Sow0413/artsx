import Combine
import Foundation
import SurveyCore

enum DrawingPick: Equatable {
    case idle
    case drawingVertex
    case mapPoint
}

struct DrawingCamera: Equatable {
    var centerX = 0.0
    var centerY = 0.0
    var pointsPerUnit = 1.0
    var rotationDegrees = 0.0
    var fittedID: String?
}

/// 図面タブの状態。DXF の原本は設計フォルダに置き、合わせは別の版として足す。
final class DrawingSession: ObservableObject {
    @Published private(set) var projects: [SurveyProject] = []
    @Published private(set) var project: SurveyProject? {
        didSet {
            // 前の現場の標高を持ち込まない。
            guard project?.name != oldValue?.name else { return }
            showHeights(project.flatMap { try? ProjectStore.projectDirectory($0.name, at: projectsRoot) }.flatMap { SiteCrsStore.heights($0) })
        }
    }
    /// 日本の平面直角の現場で使う標高のデータ。
    @Published private(set) var heights: SiteHeights?
    @Published private(set) var document: DrawingDocument?
    @Published private(set) var fileName: String?
    @Published var zone = 9
    @Published var axis: DrawingAxis = .cadEastNorth
    @Published private(set) var zoneChoices: [Int] = Array(1...19)
    @Published private(set) var placementNote: String?
    /// 系が分かれる都道県で選んだ区域（告示第9号の言葉）。都道府県を変えたら消す。
    @Published private(set) var zoneArea: String?
    @Published private(set) var warning: ZoneWarning?
    @Published private(set) var suggestion: ZoneSuggestion?
    @Published private(set) var pairs: [AlignmentPair] = []
    @Published var lockScale = false
    @Published private(set) var fit: SimilarityFit?
    @Published private(set) var alignments: [AlignmentRecord] = []
    @Published private(set) var activeAlignmentID: String?
    @Published var alignmentName = "手合わせ"
    @Published private(set) var message: String?
    /// 合わせの系と現場の系が違うとき。人が選ぶまで合わせは適用しない。
    @Published private(set) var zoneConflict: String?
    @Published var pick: DrawingPick = .idle
    @Published private(set) var pending: PlanarPoint?
    @Published private(set) var inspection: DrawingInspect?
    @Published private(set) var mapPaths: [GeographicPath] = []
    @Published private(set) var mapRevision = 0
    @Published private(set) var overlayCapped = false
    /// 地図の範囲照会。描画のたびに図面全体は走査しない。
    private(set) var mapIndex = DrawingMapIndex.empty
    @Published var camera = DrawingCamera()
    @Published private(set) var backgroundVerdict: BackgroundVerdict?
    @Published private(set) var backgroundBusy = false
    @Published private(set) var activeRecordFolder: String?
    @Published private(set) var activeRecordKind: String?
    @Published private(set) var activeRecordName: String?
    @Published private(set) var operatorEntityID: Int?
    /// この現場の計画高（床掘底）。無いときはオペ画面に楕円体高を出す。
    @Published var designHeightMeters: Double?
    /// 作業半径。既定は 20t の目安 9m。project.json に保存する。
    @Published private(set) var machineRadiusMeters = MachineCatalog.twentyTon.radiusMeters
    @Published private(set) var cautionMeters = ProximityLimits.defaultCautionMeters
    @Published private(set) var proximityMarginMeters = ProximityLimits.defaultMarginMeters
    @Published private(set) var approachLeadMeters = ApproachCallout.defaultLeadMeters
    @Published private(set) var approachRepeatSeconds = ApproachCallout.defaultRepeatSeconds
    @Published private(set) var machinePresetID: String? = MachineCatalog.twentyTon.id
    /// 地盤または機体から目まで。端末を目の高さで持つときは下がりに足さない。
    @Published private(set) var eyeHeightMeters = 2.0
    @Published private(set) var sightDatum: SightDatum = .ground
    @Published private(set) var phoneAtEyes = true
    /// 測点間隔。既定 20m。
    @Published private(set) var stationIntervalMeters = OperatorStation.intervalMeters
    /// 中心線の始点を No. いくつにするか。
    @Published private(set) var stationOrigin = 0
    /// 追加距離付きの中心線。無いときは測点を出さない。
    @Published private(set) var stationLine: StationLine?
    /// 集計に書く天候。測っていないときは空。
    @Published private(set) var weatherLabel = ""
    /// 図面の読込。解析が終わる前から、プロジェクト自体は使える。
    @Published private(set) var importProgress: WorkProgress?

    var onProjectCommitted: (() -> Void)?

    let projectsRoot: URL
    private var reference: (latitude: Double, longitude: Double, name: String)?
    private var referenceStamp: (latitude: Double, longitude: Double)?
    private var loadGeneration = 0
    private var mapGeneration = 0
    /// 図面タップのスナップ。新しいタップが来たら、古い結果は捨てる。
    private var drawingTapTask: Task<Void, Never>?
    private var drawingTapGeneration = 0
    /// 点名合わせのあと、図面の XY を公共座標へ写す。無いあいだは現場座標を地図に載せない。
    private var heldAlignment: Similarity2D?
    /// 保存した配置を使っているあいだは、変換を計算し直さない。
    private var placementFrozen = false
    /// 系の食い違いで、まだ適用していない合わせ。
    private var pendingAlignment: AlignmentRecord?
    /// いまの fit を計算した系。保存は、現場の系と一致するときだけ。
    private var fitZone: Int?
    /// 地図への重ねが更新されたとき。試験の画面合わせだけが使う。
    var onMapPaths: (() -> Void)?
    /// 読めなかったとき。渡す文は、利用者に出す一文。
    var onImportFailed: ((String) -> Void)?

    init(projectsRoot: URL) {
        self.projectsRoot = projectsRoot
        reload()
    }

    var activeTransform: Similarity2D? {
        if placementFrozen, let heldAlignment { return heldAlignment }
        if pairs.count >= 2 { return fit?.transform }
        return alignments.first { $0.id == activeAlignmentID }?.restoredTransform
    }

    /// 地図に出す、保存した配置。合わせ直すまではこの文字列のまま。
    var placementReadout: String? {
        guard placementFrozen, let heldAlignment else { return nil }
        return String(
            format: "配置 東 %.3f 北 %.3f 縮尺 %.6f",
            heldAlignment.translationEasting,
            heldAlignment.translationNorthing,
            heldAlignment.scale
        )
    }

    var accuracy: AlignmentAccuracy {
        AlignmentAccuracy.decide(pairs.map(\.kind))
    }

    /// 2組以上の手合わせが優先。なければ、使っている合わせの札。cm は座標簿の札だけ。
    var stakeoutAccuracy: AlignmentAccuracy? {
        if placementFrozen, let tag = alignments.first(where: { $0.id == activeAlignmentID })?.accuracyTag {
            return tag
        }
        if pairs.count >= 2 { return AlignmentAccuracy.decide(pairs.map(\.kind)) }
        if pairs.isEmpty {
            return alignments.first { $0.id == activeAlignmentID }?.accuracyTag
        }
        return nil
    }

    var activeComposesAxis: Bool {
        if pairs.count >= 2 { return false }
        return alignments.first { $0.id == activeAlignmentID }?.composesAxis ?? false
    }

    func reload() {
        projects = (try? ProjectStore.list(at: projectsRoot)) ?? []
    }

    /// 現場を外す。図面と配置は地図から下ろし、ファイルは消さない。
    func deselect() {
        loadGeneration += 1
        project = nil
        document = nil
        fileName = nil
        pairs = []
        fit = nil
        heldAlignment = nil
        placementFrozen = false
        pendingAlignment = nil
        zoneConflict = nil
        activeAlignmentID = nil
        mapIndex = .empty
        mapPaths = []
        overlayCapped = false
        mapRevision += 1
        onProjectCommitted?()
    }

    func renameProject(to rawName: String) {
        guard let current = project else {
            message = "先にプロジェクトを選んでください。"
            return
        }
        do {
            let renamed = try ProjectStore.rename(current, to: rawName, at: projectsRoot)
            reload()
            if let match = projects.first(where: { $0.name == renamed.name }) {
                select(match)
            }
            message = "\(renamed.name) に変えました。"
        } catch let error as ProjectStoreError {
            message = error.description
        } catch {
            message = "名前を変えられませんでした。"
        }
    }

    func createProject(named rawName: String) {
        do {
            let created = try ProjectStore.create(name: rawName, at: projectsRoot)
            reload()
            select(created)
            message = "\(created.name) を作りました。"
        } catch let error as ProjectStoreError {
            message = error.description
        } catch {
            message = "プロジェクトを作れませんでした。"
        }
    }

    /// 別の現場の系を引き継がない。保存が無いときだけ初期の 9 系に戻す。
    func select(_ selected: SurveyProject) {
        loadGeneration += 1
        let generation = loadGeneration
        let stored = (try? ProjectStore.list(at: projectsRoot))?.first(where: { $0.id == selected.id }) ?? selected
        project = stored
        let committedZone = stored.zone
        zone = committedZone ?? 9
        axis = stored.axis
        heldAlignment = nil
        placementFrozen = false
        alignments = (try? ProjectStore.alignments(projectName: selected.name, at: projectsRoot)) ?? []
        pairs = []
        fit = nil
        pending = nil
        inspection = nil
        pendingAlignment = nil
        zoneConflict = nil
        let active = AlignmentChoice.current(AlignmentChoice.usable(alignments, zone: committedZone), lastUsedID: stored.lastAlignmentID)
        let choice = ZoneConflict.onSelect(projectZone: committedZone, alignmentZone: active?.zone)
        zoneConflict = choice.notice
        if let active, choice.usesAlignment {
            restoreSaved(active)
            if committedZone == nil {
                zone = active.zone
                axis = active.axis
            }
        } else if let active, choice.notice != nil {
            pendingAlignment = active
            message = choice.notice
        }
        document = nil
        fileName = nil
        if choice.usesAlignment {
            persistProject()
        }
        camera.fittedID = nil
        importProgress = nil
        applyCab(from: stored)
        refresh()
        refreshPlacement(latitude: nil, longitude: nil, overrideZone: false)
        onProjectCommitted?()
        guard let drawing = stored.drawings.last else { return }
        let drawingName = drawing.fileName
        let projectName = selected.name
        let root = projectsRoot
        importProgress = WorkProgress(label: "図面を読んでいます", fraction: 0.05)
        DispatchQueue.global(qos: .userInitiated).async {
            let data: Data
            do {
                data = try ProjectStore.originalDXF(fileName: drawingName, projectName: projectName, at: root)
            } catch {
                DispatchQueue.main.async {
                    guard generation == self.loadGeneration else { return }
                    self.importProgress = nil
                    self.message = "保存してある図面を読めませんでした。"
                }
                return
            }
            do {
                let parsed = try DrawingImport.load(data, fileName: drawingName) { progress in
                    DispatchQueue.main.async {
                        guard generation == self.loadGeneration else { return }
                        self.importProgress = progress
                    }
                }
                DispatchQueue.main.async {
                    guard generation == self.loadGeneration else { return }
                    self.adopt(parsed, fileName: drawingName)
                }
            } catch {
                DispatchQueue.main.async {
                    guard generation == self.loadGeneration else { return }
                    self.importProgress = nil
                    let ext = (drawingName as NSString).pathExtension.lowercased()
                    self.message = ext == "sfc" ? "保存してある SFC を読めませんでした。" : "保存してある DXF を読めませんでした。"
                }
            }
        }
    }

    func importFile(
        data: Data,
        fileName rawName: String,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) {
        guard let snapshot = project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        let root = projectsRoot
        let ext = (rawName as NSString).pathExtension.lowercased()
        importProgress = WorkProgress(label: "図面を読んでいます", fraction: 0.05)
        message = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var current = snapshot
            do {
                let parsed = try DrawingImport.load(data, fileName: rawName) { progress in
                    DispatchQueue.main.async {
                        guard generation == self.loadGeneration else { return }
                        self.importProgress = progress
                    }
                }
                if ext == "sfc" {
                    current.axis = .cadEastNorth
                }
                let stored = try ProjectStore.importDXF(
                    data: data,
                    fileName: rawName,
                    into: &current,
                    at: root,
                    codePage: parsed.codePage,
                    unsupported: parsed.unsupportedCounts
                )
                var note = "設計に \(stored) を置きました。"
                if ext != "sfc" { note += "元の DXF は変えていません。" }
                if let unit = parsed.unitWarning { note += unit }
                if let notice = parsed.readNotice { note += notice }
                if !parsed.unsupportedSummary.isEmpty { note += "読めない要素: \(parsed.unsupportedSummary)。" }
                let draft = current
                let base = note
                DispatchQueue.main.async {
                    guard generation == self.loadGeneration else { return }
                    self.project = draft
                    self.onProjectCommitted?()
                    if ext == "sfc" { self.axis = .cadEastNorth }
                    self.reload()
                    self.adopt(parsed, fileName: stored)
                    self.refreshPlacement(latitude: latitude, longitude: longitude, overrideZone: ext == "sfc")
                    if let placementNote = self.placementNote {
                        self.message = [base, placementNote].joined(separator: " ")
                    } else {
                        self.message = base
                    }
                }
            } catch let error as DXFError {
                self.failImport(generation, error.description)
            } catch let error as SFCError {
                self.failImport(generation, error.description)
            } catch {
                self.failImport(generation, "図面を読めませんでした。")
            }
        }
    }

    /// 試験で、解析済みの図面をその場で地図へ載せる。
    func installParsed(
        _ parsed: DrawingDocument,
        data: Data,
        fileName rawName: String,
        zone nextZone: Int?,
        axis nextAxis: DrawingAxis?
    ) -> String {
        guard var current = project else { return "先に現場を作ってください。" }
        if let nextZone, ZoneLock.allows(.epsg, over: current.zoneSource) || current.zone == nextZone {
            zone = nextZone
            current.zone = nextZone
            if current.zoneSource != .chosen {
                current.zoneSource = .epsg
            }
        }
        if let nextAxis {
            axis = nextAxis
            current.axis = nextAxis
        }
        do {
            let stored = try ProjectStore.importDXF(
                data: data,
                fileName: rawName,
                into: &current,
                at: projectsRoot,
                codePage: parsed.codePage,
                unsupported: parsed.unsupportedCounts
            )
            project = current
            onProjectCommitted?()
            reload()
            if let nextZone, project?.zone == nextZone {
                zone = nextZone
            }
            if let nextAxis { axis = nextAxis }
            adopt(parsed, fileName: stored)
            mapGeneration += 1
            let waiting = awaitsAlignment
            var note = "設計に \(stored) を置きました。"
            if let unit = parsed.unitWarning { note += unit }
            if let notice = parsed.readNotice { note += notice }
            if waiting {
                mapIndex = .empty
                mapPaths = []
                overlayCapped = false
                mapRevision += 1
                note += "仮置き。"
            } else {
                mapIndex = DrawingMapIndex.build(
                    document: parsed,
                    zone: zone,
                    axis: axis,
                    transform: heldAlignment ?? activeTransform,
                    composesAxis: MapCompose.forMap(
                        heldAlignmentIsSet: heldAlignment != nil,
                        activeComposesAxis: activeComposesAxis
                    )
                )
                let fitted = mapIndex.fitted()
                mapPaths = fitted.paths
                overlayCapped = fitted.capped
                mapRevision += 1
                if fitted.capped { note += "見えている範囲だけ描きます。" }
            }
            message = note
            return note
        } catch {
            let text = "図面を置けませんでした。"
            message = text
            return text
        }
    }

    /// 合わせた図面を、選んだ系の経緯度で地図に載せる。
    func placeAligned(_ document: DrawingDocument, transform: Similarity2D, zone number: Int) {
        heldAlignment = transform
        zone = number
        axis = .cadEastNorth
        project?.zone = number
        project?.zoneSource = .chosen
        project?.axis = .cadEastNorth
        mapGeneration += 1
        mapIndex = DrawingMapIndex.build(
            document: document,
            zone: number,
            axis: .cadEastNorth,
            transform: transform,
            composesAxis: false
        )
        let fitted = mapIndex.fitted()
        mapPaths = fitted.paths
        overlayCapped = fitted.capped
        mapRevision += 1
        persistHeldAlignment()
    }

    /// 選んだ系をプロジェクトに残す。再描画は、図面が既にあるときだけ。
    /// 自動や都道府県は、人が選んだ系と meta の EPSG を上書きしない。
    /// 固定した合わせと系が違うときは知らせて、系も合わせも変えない。
    @discardableResult
    func noteCommittedZone(_ number: Int, source: ZoneSource = .chosen) -> Bool {
        guard PlaneRectangular.isKnown(number) else { return false }
        let recordZone = placementFrozen ? alignments.first { $0.id == activeAlignmentID }?.zone : nil
        let step = SiteZoneFlow.changeZone(
            zone: zone,
            source: project?.zoneSource,
            alignmentZone: recordZone,
            alignmentApplied: placementFrozen && recordZone != nil,
            requested: number,
            requestedSource: source
        )
        if let notice = step.notice {
            zoneConflict = notice
            message = notice
            return false
        }
        guard step.zone == number else { return false }
        let changed = zone != number
        zone = number
        project?.zone = number
        project?.zoneSource = step.source ?? source
        if changed { fitZone = number }
        persistProject()
        if changed, document != nil {
            refresh()
        }
        return true
    }

    func setPrefecture(_ raw: String?, latitude: Double?, longitude: Double?) {
        if zone >= SiteCrsDefinition.firstID { return }
        let name = raw.flatMap { PlaneZoneCatalog.named($0)?.name }
        zoneArea = nil
        project?.prefecture = name
        persistProject()
        refreshPlacement(latitude: latitude, longitude: longitude, overrideZone: true)
    }

    /// 区域を選ぶと系が決まる。決めた系は人が選んだ系と同じ扱いで保存する。
    func chooseZoneArea(_ id: String) {
        guard let area = PlaneZoneAreas.areas.first(where: { $0.id == id }) else { return }
        if zone >= SiteCrsDefinition.firstID { return }
        if let prefecture = project?.prefecture, PlaneZoneCatalog.named(prefecture)?.name != area.prefecture { return }
        if !zoneChoices.contains(area.zone) { zoneChoices = (zoneChoices + [area.zone]).sorted() }
        zoneArea = area.id
        setZone(area.zone)
        placementNote = "\(area.label)は\(PlaneZoneLabel.button(area.zone))です。"
    }

    /// 現在地の経緯度を告示の区域に当てた候補。系は変えない。人が区域を選ぶと確定する。
    func positionZone(latitude: Double?, longitude: Double?) -> PlaneZoneCandidates? {
        guard let latitude, let longitude else { return nil }
        guard let record = project?.prefecture.flatMap({ PlaneZoneCatalog.named($0) }) else { return nil }
        if record.decidesZone || !record.contains(latitude: latitude, longitude: longitude) { return nil }
        guard let found = PlaneZoneAreas.candidatesFor(latitude: latitude, longitude: longitude, prefecture: record.name) else { return nil }
        return found.areas.isEmpty ? nil : found
    }

    func zoneAreaOptions(latitude: Double?, longitude: Double?) -> [PlaneZoneArea] {
        let all = project?.prefecture.map { PlaneZoneAreas.areas(prefecture: $0) } ?? []
        guard let first = positionZone(latitude: latitude, longitude: longitude)?.areas else { return all }
        return first + all.filter { area in !first.contains(area) }
    }

    func setZone(_ number: Int) {
        guard PlaneRectangular.isKnown(number) else { return }
        noteCommittedZone(number, source: .chosen)
        refresh()
        rebuildStationLine()
    }

    /// 国と座標系の画面で、人が確かめて確定した。位置が変わっても、ここ以外では変えない。
    private func showHeights(_ next: SiteHeights?) {
        heights = next
        WorldCrsRegistry.heights = next
    }

    /// 日本の平面直角の現場の標高を決める。nil なら楕円体高のまま。
    @discardableResult
    func setHeights(_ next: SiteHeights?) -> Bool {
        guard let current = project else {
            message = "先にプロジェクトを作ってください。"
            return false
        }
        do {
            try SiteCrsStore.saveHeights(next, directory: ProjectStore.projectDirectory(current.name, at: projectsRoot))
        } catch {
            message = "標高のデータを保存できませんでした。"
            return false
        }
        showHeights(next)
        return true
    }

    func confirmCrs(_ definition: SiteCrsDefinition, geoid: CrsGeoidGrid?) -> Bool {
        guard let current = project else {
            message = "先にプロジェクトを作ってください。"
            return false
        }
        do {
            let directory = try ProjectStore.projectDirectory(current.name, at: projectsRoot)
            _ = try SiteCrsStore.confirm(current, definition: definition, geoid: geoid, directory: directory)
        } catch {
            message = (error as? CrsError)?.message ?? "座標系を保存できませんでした。"
            return false
        }
        // 前の座標系で作った図面の合わせは使えない。記録は残し、使うのをやめる。
        let dropped = dropAlignment()
        guard noteCommittedZone(definition.id, source: .chosen) else { return false }
        project?.crs = definition
        persistProject()
        zoneChoices = [definition.id]
        placementNote = "\(definition.name)で確定しています。"
        refresh()
        rebuildStationLine()
        message = "\(definition.name)に決めました。" + (dropped ? "前の座標系で作った図面の合わせは使っていません。合わせ直してください。" : "")
        return true
    }

    /// 使っている図面の合わせを外す。合わせが無ければ false。
    private func dropAlignment() -> Bool {
        guard activeAlignmentID != nil || !pairs.isEmpty else { return false }
        releaseFreeze()
        activeAlignmentID = nil
        pairs = []
        fit = nil
        project?.lastAlignmentID = nil
        return true
    }

    func refreshPlacement(latitude: Double?, longitude: Double?, overrideZone: Bool) {
        // 世界の座標系で確定した現場は、都道府県や図面の位置から系を変えない。
        if zone >= SiteCrsDefinition.firstID {
            zoneChoices = [zone]
            placementNote = "\(WorldCrsRegistry.label(zone))で確定しています。"
            return
        }
        guard let document, !document.bounds.isEmpty else {
            if let name = project?.prefecture, let record = PlaneZoneCatalog.named(name) {
                zoneChoices = record.zones
                placementNote = record.decidesZone
                    ? "\(record.name)は\(record.zones[0])系です。"
                    : "\(record.name)は\(record.zones.map { "\($0)系" }.joined(separator: "・"))です。"
                if record.decidesZone, let decided = record.zones.first {
                    let recordZone = placementFrozen ? alignments.first { $0.id == activeAlignmentID }?.zone : nil
                    let step = SiteZoneFlow.refreshZone(
                        override: overrideZone,
                        zone: zone,
                        source: project?.zoneSource,
                        alignmentZone: recordZone,
                        alignmentApplied: placementFrozen && recordZone != nil,
                        decidedZone: decided,
                        decidedSource: .prefecture
                    )
                    if let notice = step.notice {
                        zoneConflict = notice
                        message = notice
                    } else if step.zone != zone {
                        _ = noteCommittedZone(step.zone, source: .prefecture)
                    }
                }
            }
            return
        }
        let placement = PlanePlacementChooser.choose(
            x: document.bounds.midX,
            y: document.bounds.midY,
            prefecture: project?.prefecture,
            latitude: latitude,
            longitude: longitude
        )
        var choices = placement.zones
        if !choices.contains(zone) { choices.append(zone) }
        zoneChoices = choices.sorted()
        placementNote = placement.note
        let incoming: ZoneSource = {
            if let name = project?.prefecture, PlaneZoneCatalog.named(name)?.decidesZone == true {
                return .prefecture
            }
            return .automatic
        }()
        let recordZone = placementFrozen ? alignments.first { $0.id == activeAlignmentID }?.zone : nil
        let step = SiteZoneFlow.refreshZone(
            override: overrideZone,
            zone: zone,
            source: project?.zoneSource,
            alignmentZone: recordZone,
            alignmentApplied: placementFrozen && recordZone != nil,
            decidedZone: placement.decidedZone,
            decidedSource: incoming
        )
        if let notice = step.notice {
            zoneConflict = notice
            message = notice
            return
        }
        let zoneWillChange = step.zone != zone && placement.decidedZone == step.zone
        if zoneWillChange, let decided = placement.decidedZone {
            _ = noteCommittedZone(decided, source: incoming)
        }
        let axisStep = SheetZoneGate.applyAxis(
            current: axis,
            decided: placement.decidedAxis,
            zoneWillChange: zoneWillChange
        )
        if axisStep.axis != axis {
            axis = axisStep.axis
            project?.axis = axis
            persistProject()
        }
        if axisStep.shouldRefresh {
            refresh()
        }
    }

    func setAxis(_ next: DrawingAxis) {
        axis = next
        project?.axis = next
        persistProject()
        refresh()
        rebuildStationLine()
    }

    func toggleLayer(_ name: String, visible: Bool) {
        document = document?.settingLayer(name, visible: visible)
        refreshMap()
    }

    func setRole(_ role: DrawingLayerRole, visible: Bool) {
        document = document?.settingRole(role, visible: visible)
        refreshMap()
    }

    func operatorGuide(at position: GeodeticPosition?) -> OperatorGuide? {
        guard let position, position.isPlottable else { return nil }
        if let stationLine {
            return stationLine.locate(latitudeDegrees: position.latitudeDegrees, longitudeDegrees: position.longitudeDegrees)
        }
        guard let alignment = operatorPlaneLine(), alignment.count >= 2 else { return nil }
        guard let plane = PlaneRectangular.forward(
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            zone: zone
        ) else { return nil }
        let here = PlanarPoint(x: plane.eastingMeters, y: plane.northingMeters)
        return OperatorStation.guide(
            point: here,
            alignment: alignment,
            interval: stationIntervalMeters,
            originStation: stationOrigin
        )
    }

    func setDesignHeight(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        designHeightMeters = trimmed.isEmpty ? nil : Double(trimmed)
    }

    func setMachineRadius(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 0.5, value <= 200 else {
            message = "作業半径は 0.5m から 200m です。"
            return
        }
        let rounded = MachineReach.roundTenths(value)
        machineRadiusMeters = rounded
        machinePresetID = MachineCatalog.presets.first { abs($0.radiusMeters - rounded) < 0.05 }?.id
        storeCab()
        message = "作業半径を \(String(format: "%.1f", rounded))m にしました。"
    }

    func selectMachinePreset(_ id: String?) {
        if let id, let preset = MachineCatalog.named(id) {
            machinePresetID = preset.id
            machineRadiusMeters = preset.radiusMeters
            message = "\(preset.label) の作業半径 \(String(format: "%.0f", preset.radiusMeters))m（目安）にしました。"
        } else {
            machinePresetID = nil
            message = "作業半径は手入力です。"
        }
        storeCab()
    }

    func setEyeHeight(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 0, value <= 20 else {
            message = "視線高は 0m から 20m です。"
            return
        }
        eyeHeightMeters = MachineReach.roundTenths(value)
        storeCab()
    }

    func setSightDatum(_ datum: SightDatum) {
        sightDatum = datum
        storeCab()
    }

    func setPhoneAtEyes(_ atEyes: Bool) {
        phoneAtEyes = atEyes
        storeCab()
    }

    /// 図面のタップ、無ければ選んだ基準点を目標にする。
    func operatorTarget(control: ControlPoint?) -> (latitude: Double, longitude: Double)? {
        if let inspection, let latitude = inspection.latitudeDegrees, let longitude = inspection.longitudeDegrees {
            return (latitude, longitude)
        }
        if let control {
            return (control.latitudeDegrees, control.longitudeDegrees)
        }
        return nil
    }

    func reachGraphics(latitude: Double, longitude: Double) -> (center: PlanarPoint, radius: Double, ranges: [ReachRange], rings: [ReachRing])? {
        guard let placed = DrawingPlacement.user(
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            horizontalAccuracyMeters: 1,
            zone: zone,
            axis: axis,
            transform: activeTransform,
            composesAxis: activeComposesAxis
        ) else { return nil }
        let scale = abs(activeTransform?.scale ?? 1)
        let radius = machineRadiusMeters / max(scale, 1e-9)
        let ranges = excavationRanges(center: placed.point, radius: radius)
        let rings = ranges.compactMap { range -> ReachRing? in
            let coordinates = range.points.compactMap {
                DrawingPlacement.geographic($0, zone: zone, axis: axis, transform: activeTransform, composesAxis: activeComposesAxis)
            }
            guard coordinates.count >= 2, coordinates.count == range.points.count else { return nil }
            let closed = coordinates.count >= 3
            return ReachRing(coordinates: coordinates, coverage: range.coverage, closed: closed)
        }
        return (placed.point, radius, ranges, rings)
    }

    private func excavationRanges(center: PlanarPoint, radius: Double) -> [ReachRange] {
        guard let document else { return [] }
        return document.entities.compactMap { entity in
            guard isExcavation(entity, in: document) else { return nil }
            let points = entity.stroke
            guard points.count >= 2 else { return nil }
            let coverage = MachineReach.coverage(of: points, closed: false, center: center, radius: radius)
            return ReachRange(points: points, coverage: coverage)
        }
    }

    private func isExcavation(_ entity: DrawingEntity, in document: DrawingDocument) -> Bool {
        guard entity.stroke.count >= 2 else { return false }
        let name = entity.layer
        if name.contains("掘削") || name.contains("床掘") || name.contains("法面") { return true }
        let role = document.layers.first { $0.name == entity.layer }?.role
        guard role == .design else { return false }
        switch entity.primitive {
        case let .polyline(_, closed, _):
            return closed
        case .circle:
            return true
        default:
            return false
        }
    }

    private func applyCab(from project: SurveyProject) {
        if let radius = project.machineRadiusMeters, radius > 0 {
            machineRadiusMeters = radius
        } else {
            machineRadiusMeters = MachineCatalog.twentyTon.radiusMeters
        }
        if let preset = project.machinePreset, MachineCatalog.named(preset) != nil {
            machinePresetID = preset
        } else if project.machineRadiusMeters == nil {
            machinePresetID = MachineCatalog.twentyTon.id
        } else {
            machinePresetID = nil
        }
        if let eye = project.eyeHeightMeters, eye >= 0 {
            eyeHeightMeters = eye
        } else {
            eyeHeightMeters = 2
        }
        sightDatum = project.sightDatum ?? .ground
        phoneAtEyes = project.phoneAtEyes ?? true
        let limits = ProximityLimits.resolved(caution: project.cautionMeters, margin: project.proximityMarginMeters)
        cautionMeters = limits.cautionMeters
        proximityMarginMeters = limits.marginMeters
        approachLeadMeters = ApproachCallout.lead(from: project.approachLeadMeters)
        approachRepeatSeconds = ApproachCallout.repeatSeconds(from: project.approachRepeatSeconds)
        if let interval = project.stationIntervalMeters, interval > 0 {
            stationIntervalMeters = interval
        } else {
            stationIntervalMeters = OperatorStation.intervalMeters
        }
        stationOrigin = project.stationOrigin ?? 0
        stationLine = project.stationLine
        weatherLabel = project.weather ?? ""
    }

    func setSiteAid(_ aid: SiteAid) {
        guard var current = project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        current.siteAid = aid.isBlank ? nil : aid
        project = current
        persistProject()
    }

    func setSiteFence(_ fence: SiteFence?) {
        guard var current = project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        current.siteFence = fence
        project = current
        persistProject()
    }

    func setWorkHours(_ hours: WorkHours?) {
        guard var current = project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        current.workHours = hours
        project = current
        persistProject()
    }

    func setWeather(_ label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        weatherLabel = trimmed
        guard var current = project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        current.weather = trimmed.isEmpty ? nil : trimmed
        project = current
        persistProject()
    }

    private func storeCab() {
        guard var current = project else { return }
        current.machineRadiusMeters = machineRadiusMeters
        current.machinePreset = machinePresetID
        current.eyeHeightMeters = eyeHeightMeters
        current.sightDatum = sightDatum
        current.phoneAtEyes = phoneAtEyes
        current.cautionMeters = cautionMeters
        current.proximityMarginMeters = proximityMarginMeters
        current.approachLeadMeters = approachLeadMeters
        current.approachRepeatSeconds = approachRepeatSeconds
        project = current
        persistProject()
    }

    func setCautionMeters(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 1, value <= 500 else {
            message = "注意の距離は 1m から 500m です。"
            return
        }
        cautionMeters = MachineReach.roundTenths(value)
        storeCab()
        message = "注意の距離を \(String(format: "%.1f", cautionMeters))m にしました。"
    }

    func setProximityMargin(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 0, value <= 50 else {
            message = "半径の余裕は 0m から 50m です。"
            return
        }
        proximityMarginMeters = MachineReach.roundTenths(value)
        storeCab()
        message = "半径の余裕を \(String(format: "%.1f", proximityMarginMeters))m にしました。"
    }

    func setApproachLead(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 0, value <= 200 else {
            message = "声をかける距離は、半径に足して 0m から 200m です。"
            return
        }
        approachLeadMeters = MachineReach.roundTenths(value)
        storeCab()
        message = "半径の \(String(format: "%.1f", approachLeadMeters))m 手前で声をかけます。"
    }

    func setApproachRepeat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 5, value <= 600 else {
            message = "読み上げの間隔は 5秒から 600秒です。"
            return
        }
        approachRepeatSeconds = value.rounded()
        storeCab()
        message = "同じ相手への読み上げは \(Int(approachRepeatSeconds))秒あけます。近づいたら、その前にもう一度言います。"
    }

    private func operatorPlaneLine() -> [PlanarPoint]? {
        guard let operatorEntityID else { return nil }
        return planeVertices(entityID: operatorEntityID)
    }

    private func planeVertices(entityID: Int) -> [PlanarPoint]? {
        guard let document, let entity = document.entities.first(where: { $0.id == entityID }) else { return nil }
        let plane = entity.stroke.compactMap { vertex -> PlanarPoint? in
            planePoint(vertex)
        }
        return plane.count >= 2 ? plane : nil
    }

    private func planePoint(_ point: PlanarPoint) -> PlanarPoint? {
        guard let geo = DrawingPlacement.geographic(
            point,
            zone: zone,
            axis: axis,
            transform: activeTransform,
            composesAxis: activeComposesAxis
        ), let projected = PlaneRectangular.forward(
            latitudeDegrees: geo.latitudeDegrees,
            longitudeDegrees: geo.longitudeDegrees,
            zone: zone
        ) else { return nil }
        return PlanarPoint(x: projected.eastingMeters, y: projected.northingMeters)
    }

    private func stationLabels(near vertices: [PlanarPoint]) -> [StationAnchor] {
        guard let document else { return [] }
        var labels: [StationAnchor] = []
        for entity in document.entities {
            guard case let .text(origin, string, _, _) = entity.primitive else { continue }
            guard StationName.chainageMeters(in: string, interval: stationIntervalMeters) != nil else { continue }
            guard let plane = planePoint(origin) else { continue }
            guard let hit = OperatorStation.project(plane, onto: vertices), abs(hit.offset) <= 40 else { continue }
            labels.append(StationAnchor(name: string, point: plane))
        }
        return labels
    }

    private func verticesLength(_ vertices: [PlanarPoint]) -> Double {
        guard vertices.count >= 2 else { return 0 }
        return OperatorStation.geometricChainage(vertices).last ?? 0
    }

    private func rebuildStationLine() {
        guard let existing = stationLine else { return }
        switch existing.source {
        case .polyline:
            guard let operatorEntityID, let vertices = planeVertices(entityID: operatorEntityID) else { return }
            stationLine = StationLine.polyline(
                vertices: vertices,
                zone: zone,
                intervalMeters: stationIntervalMeters,
                originStation: stationOrigin,
                name: existing.name,
                anchors: stationLabels(near: vertices),
                id: existing.id
            )
        case .anchors:
            guard let project else { return }
            let entries = ProjectStore.coordinateBookEntries(projectName: project.name, at: projectsRoot)
            let anchors = entries.compactMap { entry -> StationAnchor? in
                guard StationName.chainageMeters(in: entry.name, interval: stationIntervalMeters) != nil else { return nil }
                guard let plane = PlaneRectangular.forward(
                    latitudeDegrees: entry.latitudeDegrees,
                    longitudeDegrees: entry.longitudeDegrees,
                    zone: zone
                ) else { return nil }
                return StationAnchor(name: entry.name, point: PlanarPoint(x: plane.eastingMeters, y: plane.northingMeters))
            }.sorted { left, right in
                let leftChain = StationName.chainageMeters(in: left.name, interval: stationIntervalMeters) ?? 0
                let rightChain = StationName.chainageMeters(in: right.name, interval: stationIntervalMeters) ?? 0
                return leftChain < rightChain
            }
            if let rebuilt = StationLine.namedPoints(
                anchors: anchors,
                zone: zone,
                intervalMeters: stationIntervalMeters,
                originStation: stationOrigin,
                name: existing.name,
                id: existing.id
            ) {
                stationLine = rebuilt
            }
        }
    }

    private func storeStation() {
        guard var current = project else { return }
        current.stationIntervalMeters = stationIntervalMeters
        current.stationOrigin = stationOrigin
        current.stationLine = stationLine
        project = current
        persistProject()
    }

    private func nearestLineID(to point: PlanarPoint) -> Int? {
        guard let document else { return nil }
        var best: (id: Int, distance: Double)?
        for entity in document.entities {
            let stroke = entity.stroke
            guard stroke.count >= 2 else { continue }
            for index in 0..<(stroke.count - 1) {
                let distance = distanceToSegment(point, stroke[index], stroke[index + 1])
                if best == nil || distance < best!.distance {
                    best = (entity.id, distance)
                }
            }
        }
        return best?.id
    }

    private func strokeLength(_ entity: DrawingEntity) -> Double {
        let stroke = entity.stroke
        guard stroke.count >= 2 else { return 0 }
        var total = 0.0
        for index in 0..<(stroke.count - 1) {
            total += stroke[index].distance(to: stroke[index + 1])
        }
        return total
    }

    private func distanceToSegment(_ point: PlanarPoint, _ start: PlanarPoint, _ end: PlanarPoint) -> Double {
        let vx = end.x - start.x
        let vy = end.y - start.y
        let lengthSquared = vx * vx + vy * vy
        if lengthSquared < 1e-12 { return point.distance(to: start) }
        var t = ((point.x - start.x) * vx + (point.y - start.y) * vy) / lengthSquared
        if t < 0 { t = 0 }
        if t > 1 { t = 1 }
        return point.distance(to: PlanarPoint(x: start.x + t * vx, y: start.y + t * vy))
    }

    func report(_ text: String) {
        message = text
    }

    func beginMapPick() -> Bool {
        guard pending != nil else {
            message = "先に図面の点をタップしてください。"
            return false
        }
        pick = .mapPoint
        return true
    }

    func beginVertexPick() {
        pick = .drawingVertex
        inspection = nil
        message = "対応づける図面の点をタップしてください。"
    }

    func cancelPick() {
        cancelDrawingTap()
        pick = .idle
        pending = nil
    }

    func takeDrawingTap(_ point: PlanarPoint, tolerance: Double) {
        guard let document else { return }
        cancelDrawingTap()
        let generation = drawingTapGeneration
        let zone = zone
        let axis = axis
        let transform = activeTransform
        let composesAxis = activeComposesAxis
        let fromLatitude = reference?.latitude
        let fromLongitude = reference?.longitude
        let mode = pick
        let fileName = fileName
        drawingTapTask = Task.detached(priority: .userInitiated) { [weak self] in
            let hit = DrawingSnap.nearest(in: document, to: point, tolerance: tolerance)
            if Task.isCancelled { return }
            await MainActor.run { [weak self] in
                guard let self, self.drawingTapGeneration == generation else { return }
                guard self.fileName == fileName else { return }
                guard let hit else {
                    self.message = "交点・端点・点の近くをタップしてください。"
                    return
                }
                if mode == .drawingVertex {
                    self.pending = hit.point
                    self.pick = .idle
                    self.message = "対応する場所を、地図・現在地・座標簿から選んでください。"
                    return
                }
                self.inspection = DrawingPlacement.inspect(
                    point: hit.point,
                    zone: zone,
                    axis: axis,
                    transform: transform,
                    fromLatitude: fromLatitude,
                    fromLongitude: fromLongitude,
                    composesAxis: composesAxis,
                    snapLabel: hit.kind.label
                )
            }
        }
    }

    private func cancelDrawingTap() {
        drawingTapGeneration += 1
        drawingTapTask?.cancel()
        drawingTapTask = nil
    }

    func setStationInterval(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value >= 1, value <= 1000 else {
            message = "測点間隔は 1m から 1000m です。"
            return
        }
        stationIntervalMeters = MachineReach.roundTenths(value)
        rebuildStationLine()
        storeStation()
        message = "測点間隔を \(String(format: "%.1f", stationIntervalMeters))m にしました。"
    }

    func setStationOrigin(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Int(trimmed), value >= 0, value <= 9999 else {
            message = "起点の測点番号は 0 から 9999 です。"
            return
        }
        stationOrigin = value
        rebuildStationLine()
        storeStation()
        message = "起点を No.\(value) にしました。"
    }

    func adoptOperatorLine() {
        guard let inspection else {
            message = "先に図面の線をタップしてください。"
            return
        }
        let tapped = PlanarPoint(x: inspection.drawingX, y: inspection.drawingY)
        operatorEntityID = nearestLineID(to: tapped)
        guard let operatorEntityID, let vertices = planeVertices(entityID: operatorEntityID) else {
            message = "線が見つかりません。"
            return
        }
        let labels = stationLabels(near: vertices)
        guard let line = StationLine.polyline(
            vertices: vertices,
            zone: zone,
            intervalMeters: stationIntervalMeters,
            originStation: stationOrigin,
            anchors: labels
        ) else {
            message = "中心線にできませんでした。"
            return
        }
        stationLine = line
        storeStation()
        let length = String(format: "%.0f", verticesLength(vertices))
        message = labels.isEmpty
            ? "中心線にしました。追加距離 \(length)m。起点は No.\(stationOrigin) です。"
            : "中心線にしました。近くの測点名 \(labels.count) 個で追加距離を張りました。"
    }

    /// 座標簿のうち、No.23 や No.23+5 の名前の点を順につないで中心線にする。
    func adoptNamedStations() {
        guard let project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        let entries = ProjectStore.coordinateBookEntries(projectName: project.name, at: projectsRoot)
        let anchors = entries.compactMap { entry -> StationAnchor? in
            guard StationName.chainageMeters(in: entry.name, interval: stationIntervalMeters) != nil else { return nil }
            guard let plane = PlaneRectangular.forward(
                latitudeDegrees: entry.latitudeDegrees,
                longitudeDegrees: entry.longitudeDegrees,
                zone: zone
            ) else { return nil }
            return StationAnchor(name: entry.name, point: PlanarPoint(x: plane.eastingMeters, y: plane.northingMeters))
        }.sorted { left, right in
            let leftChain = StationName.chainageMeters(in: left.name, interval: stationIntervalMeters) ?? 0
            let rightChain = StationName.chainageMeters(in: right.name, interval: stationIntervalMeters) ?? 0
            return leftChain < rightChain
        }
        guard let line = StationLine.namedPoints(
            anchors: anchors,
            zone: zone,
            intervalMeters: stationIntervalMeters,
            originStation: stationOrigin
        ) else {
            message = "測点名の点が2つ以上要ります。名前は No.23 や No.23+5 です。"
            return
        }
        operatorEntityID = nil
        stationLine = line
        storeStation()
        message = "測点 \(anchors.count) 点を中心線にしました。追加距離 \(String(format: "%.0f", abs(line.lengthMeters)))m。"
    }

    func addTarget(kind: AlignmentTargetKind, latitude: Double, longitude: Double, label: String) {
        guard let pending else {
            message = "先に図面の点をタップしてください。"
            return
        }
        releaseFreeze()
        pairs.append(AlignmentPair(
            drawingX: pending.x,
            drawingY: pending.y,
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            kind: kind,
            label: label
        ))
        self.pending = nil
        pick = .idle
        refresh()
        message = pairs.count < 2 ? "もう1組、図面の点を選んでください。" : "対応は \(pairs.count) 組です。"
    }

    func removePair(_ id: String) {
        releaseFreeze()
        pairs.removeAll { $0.id == id }
        refresh()
    }

    func setLockScale(_ locked: Bool) {
        guard locked != lockScale else { return }
        releaseFreeze()
        lockScale = locked
        refresh()
    }

    func saveAlignment() {
        guard let project, let fileName else {
            message = "先に図面を読み込んでください。"
            return
        }
        guard let fit, AlignmentSaveGate.allows(
            residualCount: fit.residualsMeters.count,
            pairCount: pairs.count,
            fitZone: fitZone ?? zone,
            siteZone: zone
        ) else {
            message = (fitZone ?? zone) != zone
                ? "合わせは\(WorldCrsRegistry.label(fitZone ?? zone))で作りました。現場は\(WorldCrsRegistry.label(zone))になっています。"
                : (pairs.count < 2
                    ? "対応は2組以上にしてください。"
                    : "対応点と残差が一致しないので、保存しません。合わせ直してください。")
            return
        }
        let accuracy = AlignmentAccuracy.decide(pairs.map(\.kind))
        let record = AlignmentRecord(
            name: alignmentName,
            version: 0,
            createdAt: Date(),
            zone: zone,
            axis: axis,
            lockScale: lockScale,
            transform: fit.transform,
            pairs: pairs,
            residualsMeters: fit.residualsMeters,
            rmsMeters: fit.rmsMeters,
            accuracyTag: accuracy,
            stakeoutNotice: accuracy.notice,
            drawingFileName: fileName
        )
        do {
            let stored = try ProjectStore.saveAlignment(record, projectName: project.name, at: projectsRoot)
            alignments = (try? ProjectStore.alignments(projectName: project.name, at: projectsRoot)) ?? alignments
            restoreSaved(stored)
            persistProject()
            message = "合わせ「\(stored.name)」の版 \(stored.version) を設計に置きました。元の図面は変えていません。"
        } catch let error as ProjectStoreError {
            message = error.description
        } catch {
            message = "合わせを保存できませんでした。"
        }
    }

    func use(_ record: AlignmentRecord) {
        zone = record.zone
        axis = record.axis
        alignmentName = record.name
        project?.zone = record.zone
        project?.zoneSource = .chosen
        project?.axis = record.axis
        zoneConflict = nil
        pendingAlignment = nil
        restoreSaved(record)
        persistProject()
        refreshMap()
    }

    /// 人が、合わせを作った系を現場の系にする。
    func adoptAlignmentZone() {
        guard let record = pendingAlignment else { return }
        zone = record.zone
        axis = record.axis
        project?.zone = record.zone
        project?.zoneSource = .chosen
        project?.axis = record.axis
        zoneConflict = nil
        pendingAlignment = nil
        restoreSaved(record)
        persistProject()
        refreshMap()
        message = "合わせの\(WorldCrsRegistry.label(record.zone))を使います。"
    }

    /// 人が、現場の系を残し、食い違う合わせは適用しない。
    func keepSiteZone() {
        pendingAlignment = nil
        zoneConflict = nil
        message = "現場の系のままにします。"
    }

    func presentZoneConflict(_ text: String) {
        zoneConflict = text
        message = text
    }

    func clearZoneConflict() {
        zoneConflict = nil
    }

    /// 保存した配置を捨て、人が選び直したときだけ計算する。
    func beginRealign() {
        placementFrozen = false
        heldAlignment = nil
        pairs = []
        fit = nil
        activeAlignmentID = nil
        message = "合わせ直します。対応点を2組以上選んで、保存してください。"
        refresh()
    }

    @discardableResult
    func addFieldRecord(date: String, kind: String, name: String, pointPrefix: String? = nil) -> String? {
        guard let project else {
            message = "先にプロジェクトを作ってください。"
            return nil
        }
        do {
            let note = try ProjectStore.addRecord(
                date: date,
                kind: kind,
                name: name,
                projectName: project.name,
                at: projectsRoot,
                pointPrefix: pointPrefix
            )
            activeRecordFolder = note.folderName
            activeRecordKind = note.kind
            activeRecordName = note.name
            message = "記録 \(note.folderName) を作りました。"
            return note.folderName
        } catch let error as ProjectStoreError {
            message = error.description
        } catch {
            message = "記録を作れませんでした。"
        }
        return nil
    }

    func checkBackground() {
        guard let document else {
            message = "先に図面を読み込んでください。"
            return
        }
        guard document.has(.background) else {
            message = "背景レイヤがありません。地形・背景・BGD などの名前だけを地理院ベクトルと照合します。"
            return
        }
        backgroundBusy = true
        message = "地理院ベクトルと照合しています。"
        let zone = zone
        let axis = axis
        let snapshot = document
        Task {
            do {
                let reference = try await GSIVectorFetch.reference(document: snapshot, zone: zone)
                let verdict = BackgroundChecker.judge(document: snapshot, reference: reference, currentAxis: axis)
                await MainActor.run {
                    self.backgroundVerdict = verdict
                    self.backgroundBusy = false
                    self.message = verdict.message
                }
            } catch {
                await MainActor.run {
                    self.backgroundBusy = false
                    self.backgroundVerdict = nil
                    self.message = "地理院ベクトルを取れませんでした。"
                }
            }
        }
    }

    func applyBackgroundAlignment() {
        guard var current = project, let fileName, let verdict = backgroundVerdict,
              case let .shifted(_, _, transform, rms) = verdict.outcome else {
            message = "自動で合わせるずれはありません。"
            return
        }
        axis = verdict.axis
        current.axis = verdict.axis
        project = current
        pairs = []
        fit = nil
        pending = nil
        let record = AlignmentRecord(
            name: "背景合わせ",
            version: 0,
            createdAt: Date(),
            zone: zone,
            axis: verdict.axis,
            lockScale: true,
            transform: transform,
            pairs: [],
            residualsMeters: [],
            rmsMeters: rms,
            accuracyTag: .mapGrade,
            stakeoutNotice: AlignmentAccuracy.stakeoutNotice,
            drawingFileName: fileName,
            composesAxis: true
        )
        do {
            let stored = try ProjectStore.saveAlignment(record, projectName: current.name, at: projectsRoot)
            alignments = (try? ProjectStore.alignments(projectName: current.name, at: projectsRoot)) ?? alignments
            restoreSaved(stored)
            persistProject()
            refresh()
            message = "背景のずれで合わせました。札は\(AlignmentAccuracy.mapGrade.rawValue)です。\(AlignmentAccuracy.stakeoutNotice)"
        } catch let error as ProjectStoreError {
            message = error.description
        } catch {
            message = "合わせを保存できませんでした。"
        }
    }

    func noteReference(latitude: Double, longitude: Double, name: String) {
        if let previous = referenceStamp, reference?.name == name,
           let gap = GRS80Geodesic.inverse(
            latitude1: previous.latitude,
            longitude1: previous.longitude,
            latitude2: latitude,
            longitude2: longitude
           ), gap.distanceMeters < 30 {
            return
        }
        reference = (latitude, longitude, name)
        referenceStamp = (latitude, longitude)
        refreshWarning()
        if inspection != nil, let point = inspectionPoint {
            inspection = DrawingPlacement.inspect(
                point: point,
                zone: zone,
                axis: axis,
                transform: activeTransform,
                fromLatitude: latitude,
                fromLongitude: longitude,
                composesAxis: activeComposesAxis,
                snapLabel: inspection?.snapLabel
            )
        }
    }

    func fit(in size: CGSize) {
        guard let document, size.width > 1, size.height > 1 else { return }
        let token = "\(project?.id ?? "")-\(fileName ?? "")-\(document.entities.count)"
        guard camera.fittedID != token else { return }
        camera.centerX = document.bounds.isEmpty ? 0 : document.bounds.midX
        camera.centerY = document.bounds.isEmpty ? 0 : document.bounds.midY
        let span = max(document.bounds.width, document.bounds.height, 1)
        camera.pointsPerUnit = Double(min(size.width, size.height)) * 0.82 / span
        camera.rotationDegrees = 0
        camera.fittedID = token
    }

    func showWholeDrawing() {
        camera.fittedID = nil
    }

    private var inspectionPoint: PlanarPoint? {
        guard let inspection else { return nil }
        return PlanarPoint(x: inspection.drawingX, y: inspection.drawingY)
    }

    private func adopt(_ parsed: DrawingDocument, fileName: String) {
        importProgress = nil
        document = parsed
        self.fileName = fileName
        camera.fittedID = nil
        backgroundVerdict = nil
        refresh()
    }

    private func failImport(_ generation: Int, _ text: String) {
        DispatchQueue.main.async {
            guard generation == self.loadGeneration else { return }
            self.importProgress = nil
            self.message = text
            self.onImportFailed?(text)
        }
    }

    /// 位置合わせが要ると書かれた図面でも、系を決めて置いたあとは地図から外さない。
    private var awaitsAlignment: Bool {
        guard let document else { return false }
        return document.unitWarning?.contains("位置合わせが必要") == true
            && heldAlignment == nil
            && activeTransform == nil
            && project?.zone == nil
    }

    private func persistHeldAlignment() {
        guard let heldAlignment, let project, let fileName else {
            persistProject()
            return
        }
        let record = AlignmentRecord(
            name: "配置",
            version: 0,
            createdAt: Date(),
            zone: zone,
            axis: axis,
            lockScale: true,
            transform: heldAlignment,
            pairs: [],
            residualsMeters: [],
            rmsMeters: 0,
            accuracyTag: .mapGrade,
            stakeoutNotice: AlignmentAccuracy.stakeoutNotice,
            drawingFileName: fileName,
            composesAxis: false
        )
        if let stored = try? ProjectStore.saveAlignment(record, projectName: project.name, at: projectsRoot) {
            alignments = (try? ProjectStore.alignments(projectName: project.name, at: projectsRoot)) ?? alignments
            restoreSaved(stored)
        }
        persistProject()
    }

    /// ディスクの変換・対応点・残差・札を、計算せずに置く。
    private func restoreSaved(_ record: AlignmentRecord) {
        activeAlignmentID = record.id
        pairs = record.pairs
        lockScale = record.lockScale
        let transform = record.restoredTransform
        heldAlignment = transform
        placementFrozen = true
        fit = SimilarityFit(
            transform: transform,
            residualsMeters: record.residualsMeters,
            rmsMeters: record.rmsMeters
        )
        project?.lastAlignmentID = record.id
        fitZone = record.zone
    }

    /// 対応点を足す・外す・縮尺固定を変えたら、保存した変換を捨てて計算し直す。
    private func releaseFreeze() {
        guard placementFrozen else { return }
        placementFrozen = false
        heldAlignment = nil
    }

    /// 図面が宣言した系を、現場の確定した系を書き換えずに地図の札へ出す。
    func showUncommittedZone(_ number: Int) {
        guard PlaneRectangular.isKnown(number) else { return }
        zone = number
    }

    /// 人が選んでいない、残った系。meta の EPSG は上書きできる。
    func noteLeftoverZone(_ number: Int) {
        guard PlaneRectangular.isKnown(number) else { return }
        zone = number
        project?.zone = number
        project?.zoneSource = .automatic
        persistProject()
    }

    /// 拒んだ図面は地図に残さない。読み込み中の採用も捨てる。
    func concealUnplacedSheet() {
        loadGeneration += 1
        document = nil
        fileName = nil
        mapIndex = .empty
        mapPaths = []
        overlayCapped = false
        mapRevision += 1
    }

    private func persistProject() {
        guard let project else { return }
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = project
        }
        try? ProjectStore.save(project, at: projectsRoot)
        if let fileName {
            try? ProjectStore.writeZoneTag(
                for: fileName,
                zone: zone,
                axis: axis,
                projectName: project.name,
                at: projectsRoot
            )
        }
    }

    private func refresh() {
        fit = AlignmentRefit.fit(
            frozen: placementFrozen,
            held: fit,
            pairs: pairs,
            zone: zone,
            lockScale: lockScale
        )
        if !placementFrozen, fit != nil {
            fitZone = zone
        }
        suggestion = pairs.isEmpty || zone >= SiteCrsDefinition.firstID ? nil : ZoneAdvisor.suggest(pairs: pairs.map {
            (drawingX: $0.drawingX, drawingY: $0.drawingY, latitude: $0.latitudeDegrees, longitude: $0.longitudeDegrees)
        })
        refreshWarning()
        refreshMap()
    }

    private func refreshWarning() {
        guard activeTransform == nil, let document, let reference, !document.bounds.isEmpty else {
            warning = nil
            return
        }
        warning = ZoneAdvisor.placement(
            drawingX: document.bounds.midX,
            drawingY: document.bounds.midY,
            zone: zone,
            axis: axis,
            referenceLatitude: reference.latitude,
            referenceLongitude: reference.longitude,
            referenceName: reference.name
        )
    }

    private func refreshMap() {
        mapGeneration += 1
        let generation = mapGeneration
        guard let document else {
            mapIndex = .empty
            mapPaths = []
            overlayCapped = false
            mapRevision += 1
            return
        }
        let zone = zone
        let axis = axis
        let transform = heldAlignment ?? activeTransform
        let composes = MapCompose.forMap(
            heldAlignmentIsSet: heldAlignment != nil,
            activeComposesAxis: activeComposesAxis
        )
        let provisional = awaitsAlignment
        if provisional {
            DispatchQueue.main.async {
                guard generation == self.mapGeneration else { return }
                self.mapIndex = .empty
                self.mapPaths = []
                self.overlayCapped = false
                self.mapRevision += 1
            }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let index = DrawingMapIndex.build(
                document: document,
                zone: zone,
                axis: axis,
                transform: transform,
                composesAxis: composes
            )
            let fitted = index.fitted()
            DispatchQueue.main.async {
                guard generation == self.mapGeneration else { return }
                self.mapIndex = index
                self.mapPaths = fitted.paths
                self.overlayCapped = fitted.capped
                self.mapRevision += 1
                self.onMapPaths?()
            }
        }
    }
}

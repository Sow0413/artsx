import Foundation

public struct ProjectSheet: Codable, Equatable, Sendable {
    public var fileName: String
    public var kind: String
    public var byteCount: Int

    public init(fileName: String, kind: String, byteCount: Int) {
        self.fileName = fileName
        self.kind = kind
        self.byteCount = byteCount
    }
}

public struct ProjectDrawing: Codable, Equatable, Sendable {
    public var fileName: String
    public var importedAt: Date
    public var codePage: String
    public var unsupported: [String: Int]

    public init(fileName: String, importedAt: Date, codePage: String, unsupported: [String: Int]) {
        self.fileName = fileName
        self.importedAt = importedAt
        self.codePage = codePage
        self.unsupported = unsupported
    }
}

public struct SurveyProject: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var createdAt: Date
    public var zone: Int?
    public var axis: DrawingAxis
    public var drawings: [ProjectDrawing]
    /// 先に選んだ都道府県。無い古いプロジェクトは nil。
    public var prefecture: String?
    /// 作業半径の機種。手入力のときは nil。
    public var machinePreset: String?
    /// 作業半径。メートル。無い古いプロジェクトは nil。
    public var machineRadiusMeters: Double?
    /// 地盤または機体から目までの高さ。既定は画面側で 2.0m。
    public var eyeHeightMeters: Double?
    public var sightDatum: SightDatum?
    /// 端末を目の高さで持つ。false のとき、端末の高さに視線高を足す。
    public var phoneAtEyes: Bool?
    /// 測点間隔。無いときは 20m。
    public var stationIntervalMeters: Double?
    /// 中心線の始点の測点番号。無いときは 0。
    public var stationOrigin: Int?
    /// 追加距離を張った中心線。将来の位置共有でも、この値を渡せば測点を出せる。
    public var stationLine: StationLine?
    /// 接近の注意を出す距離。無いときは 50m。
    public var cautionMeters: Double?
    /// 作業半径に足す余裕。iPhone の誤差分。無いときは 5m。
    public var proximityMarginMeters: Double?
    /// 声をかける位置。作業半径に足すメートル。無いときは 10m。
    public var approachLeadMeters: Double?
    /// 同じ相手への読み上げを繰り返すまでの秒。無いときは 30秒。
    public var approachRepeatSeconds: Double?
    /// 現場の天候。集計の列に使う。測っていないときは nil。
    public var weather: String?
    /// AED、担架、救急箱、住所、連絡先。古いプロジェクトは nil。
    public var siteAid: SiteAid?
    /// 位置を共有してよい範囲。無いプロジェクトは共有しない。
    public var siteFence: SiteFence?
    /// 位置を共有してよい時間。無いプロジェクトは共有しない。
    public var workHours: WorkHours?
    /// 系を誰が決めたか。古いプロジェクトは nil。
    public var zoneSource: ZoneSource?
    /// 最後に使った合わせ。無いときは createdAt が最新の記録。
    public var lastAlignmentID: String?
    /// 日本の平面直角でない現場の座標系。値を全部持つので、一覧の版が上がっても変わらない。zone にはこの番号が入る。
    public var crs: SiteCrsDefinition?

    public init(
        id: String = UUID().uuidString,
        name: String,
        createdAt: Date,
        zone: Int? = nil,
        axis: DrawingAxis = .cadEastNorth,
        drawings: [ProjectDrawing] = [],
        prefecture: String? = nil,
        machinePreset: String? = nil,
        machineRadiusMeters: Double? = nil,
        eyeHeightMeters: Double? = nil,
        sightDatum: SightDatum? = nil,
        phoneAtEyes: Bool? = nil,
        stationIntervalMeters: Double? = nil,
        stationOrigin: Int? = nil,
        stationLine: StationLine? = nil,
        cautionMeters: Double? = nil,
        proximityMarginMeters: Double? = nil,
        approachLeadMeters: Double? = nil,
        approachRepeatSeconds: Double? = nil,
        weather: String? = nil,
        siteAid: SiteAid? = nil,
        siteFence: SiteFence? = nil,
        workHours: WorkHours? = nil,
        zoneSource: ZoneSource? = nil,
        lastAlignmentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.zone = zone
        self.axis = axis
        self.drawings = drawings
        self.prefecture = prefecture
        self.machinePreset = machinePreset
        self.machineRadiusMeters = machineRadiusMeters
        self.eyeHeightMeters = eyeHeightMeters
        self.sightDatum = sightDatum
        self.phoneAtEyes = phoneAtEyes
        self.stationIntervalMeters = stationIntervalMeters
        self.stationOrigin = stationOrigin
        self.stationLine = stationLine
        self.cautionMeters = cautionMeters
        self.proximityMarginMeters = proximityMarginMeters
        self.approachLeadMeters = approachLeadMeters
        self.approachRepeatSeconds = approachRepeatSeconds
        self.weather = weather
        self.siteAid = siteAid
        self.siteFence = siteFence
        self.workHours = workHours
        self.zoneSource = zoneSource
        self.lastAlignmentID = lastAlignmentID
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, createdAt, zone, axis, drawings, prefecture
        case machinePreset, machineRadiusMeters, eyeHeightMeters, sightDatum, phoneAtEyes
        case stationIntervalMeters, stationOrigin, stationLine
        case cautionMeters, proximityMarginMeters, approachLeadMeters, approachRepeatSeconds, weather
        case siteAid, siteFence, workHours, zoneSource, lastAlignmentID, crs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        zone = try container.decodeIfPresent(Int.self, forKey: .zone)
        axis = try container.decodeIfPresent(DrawingAxis.self, forKey: .axis) ?? .cadEastNorth
        drawings = try container.decodeIfPresent([ProjectDrawing].self, forKey: .drawings) ?? []
        prefecture = try container.decodeIfPresent(String.self, forKey: .prefecture)
        machinePreset = try container.decodeIfPresent(String.self, forKey: .machinePreset)
        machineRadiusMeters = try container.decodeIfPresent(Double.self, forKey: .machineRadiusMeters)
        eyeHeightMeters = try container.decodeIfPresent(Double.self, forKey: .eyeHeightMeters)
        sightDatum = try container.decodeIfPresent(SightDatum.self, forKey: .sightDatum)
        phoneAtEyes = try container.decodeIfPresent(Bool.self, forKey: .phoneAtEyes)
        stationIntervalMeters = try container.decodeIfPresent(Double.self, forKey: .stationIntervalMeters)
        stationOrigin = try container.decodeIfPresent(Int.self, forKey: .stationOrigin)
        stationLine = try container.decodeIfPresent(StationLine.self, forKey: .stationLine)
        cautionMeters = try container.decodeIfPresent(Double.self, forKey: .cautionMeters)
        proximityMarginMeters = try container.decodeIfPresent(Double.self, forKey: .proximityMarginMeters)
        approachLeadMeters = try container.decodeIfPresent(Double.self, forKey: .approachLeadMeters)
        approachRepeatSeconds = try container.decodeIfPresent(Double.self, forKey: .approachRepeatSeconds)
        weather = try container.decodeIfPresent(String.self, forKey: .weather)
        siteAid = try container.decodeIfPresent(SiteAid.self, forKey: .siteAid)
        siteFence = try container.decodeIfPresent(SiteFence.self, forKey: .siteFence)
        workHours = try container.decodeIfPresent(WorkHours.self, forKey: .workHours)
        zoneSource = try container.decodeIfPresent(ZoneSource.self, forKey: .zoneSource)
        lastAlignmentID = try container.decodeIfPresent(String.self, forKey: .lastAlignmentID)
        crs = try container.decodeIfPresent(SiteCrsDefinition.self, forKey: .crs)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(zone, forKey: .zone)
        try container.encode(axis, forKey: .axis)
        try container.encode(drawings, forKey: .drawings)
        try container.encodeIfPresent(prefecture, forKey: .prefecture)
        try container.encodeIfPresent(machinePreset, forKey: .machinePreset)
        try container.encodeIfPresent(machineRadiusMeters, forKey: .machineRadiusMeters)
        try container.encodeIfPresent(eyeHeightMeters, forKey: .eyeHeightMeters)
        try container.encodeIfPresent(sightDatum, forKey: .sightDatum)
        try container.encodeIfPresent(phoneAtEyes, forKey: .phoneAtEyes)
        try container.encodeIfPresent(stationIntervalMeters, forKey: .stationIntervalMeters)
        try container.encodeIfPresent(stationOrigin, forKey: .stationOrigin)
        try container.encodeIfPresent(stationLine, forKey: .stationLine)
        try container.encodeIfPresent(cautionMeters, forKey: .cautionMeters)
        try container.encodeIfPresent(proximityMarginMeters, forKey: .proximityMarginMeters)
        try container.encodeIfPresent(approachLeadMeters, forKey: .approachLeadMeters)
        try container.encodeIfPresent(approachRepeatSeconds, forKey: .approachRepeatSeconds)
        try container.encodeIfPresent(weather, forKey: .weather)
        try container.encodeIfPresent(siteAid, forKey: .siteAid)
        try container.encodeIfPresent(siteFence, forKey: .siteFence)
        try container.encodeIfPresent(workHours, forKey: .workHours)
        try container.encodeIfPresent(zoneSource, forKey: .zoneSource)
        try container.encodeIfPresent(lastAlignmentID, forKey: .lastAlignmentID)
        try container.encodeIfPresent(crs, forKey: .crs)
    }
}

public struct ProjectRecordNote: Codable, Equatable, Sendable {
    public var date: String
    public var kind: String
    public var name: String
    public var createdAt: Date
    /// この記録で点名の頭に使うアルファベット。無い記録は nil。
    public var pointPrefix: String?

    public init(date: String, kind: String, name: String, createdAt: Date, pointPrefix: String? = nil) {
        self.date = date
        self.kind = kind
        self.name = name
        self.createdAt = createdAt
        self.pointPrefix = pointPrefix
    }

    public var folderName: String { "\(date)_\(kind)_\(name)" }
}

public struct ConversionTag: Codable, Equatable, Sendable {
    public var fileName: String
    public var zone: Int?
    public var axis: DrawingAxis
    public var note: String

    public init(fileName: String, zone: Int?, axis: DrawingAxis, note: String) {
        self.fileName = fileName
        self.zone = zone
        self.axis = axis
        self.note = note
    }

    public static let keptOriginal = "受け取った図面ファイルはそのまま残している。座標の読み方だけをこの札に書く。"
}

public struct CoordinateBookPreview: Sendable, Equatable {
    public var count: Int
    public var sample: [CoordinateBookEntry]

    public init(count: Int, sample: [CoordinateBookEntry]) {
        self.count = count
        self.sample = sample
    }
}

/// 基準点として座標簿に残す1点。点名の連番は、この名前を飛ばす。
public struct CoordinateBookEntry: Codable, Equatable, Sendable, Identifiable {
    /// この行の識別子。点名が同じでも別の記録として残す。
    public var recordID: String
    public var name: String
    public var latitudeDegrees: Double
    public var longitudeDegrees: Double
    public var ellipsoidalHeightMeters: Double?
    /// 標高。ジオイドが無い記録は nil のまま。楕円体高とは混ぜない。
    public var orthometricHeightMeters: Double?
    public var horizontalAccuracyMeters: Double
    public var verticalAccuracyMeters: Double?
    public var satelliteCount: Int?
    public var fixDurationSeconds: TimeInterval
    public var recordedAt: Date
    public var kind: String?
    public var source: String?
    public var stage: PositionStage?
    public var solution: FixQuality?
    public var pdop: Double?
    public var correctionAgeSeconds: Double?
    public var correctionSource: String?
    public var epochCount: Int?
    public var receiverLabel: String?
    public var satelliteNote: String?
    /// 測った端末の名前。受信機名とは別。古い記録は nil。
    public var name2: String?
    /// ポール高または下レーザーを引いて地上高にしたか。古い記録は nil（分からない）。
    public var poleHeightApplied: Bool?

    public var id: String { CoordinateBookIdentity.resolvedRecordID(self) }

    public init(
        name: String,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        ellipsoidalHeightMeters: Double?,
        orthometricHeightMeters: Double? = nil,
        horizontalAccuracyMeters: Double,
        verticalAccuracyMeters: Double?,
        satelliteCount: Int?,
        fixDurationSeconds: TimeInterval,
        recordedAt: Date,
        kind: String? = nil,
        source: String? = nil,
        stage: PositionStage? = nil,
        solution: FixQuality? = nil,
        pdop: Double? = nil,
        correctionAgeSeconds: Double? = nil,
        correctionSource: String? = nil,
        epochCount: Int? = nil,
        receiverLabel: String? = nil,
        satelliteNote: String? = nil,
        name2: String? = nil,
        poleHeightApplied: Bool? = nil,
        recordID: String = CoordinateBookIdentity.newRecordID()
    ) {
        self.recordID = recordID
        self.name = name
        self.latitudeDegrees = latitudeDegrees
        self.longitudeDegrees = longitudeDegrees
        self.ellipsoidalHeightMeters = ellipsoidalHeightMeters
        self.orthometricHeightMeters = orthometricHeightMeters
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
        self.verticalAccuracyMeters = verticalAccuracyMeters
        self.satelliteCount = satelliteCount
        self.fixDurationSeconds = fixDurationSeconds
        self.recordedAt = recordedAt
        self.kind = kind
        self.source = source
        self.stage = stage
        self.solution = solution
        self.pdop = pdop
        self.correctionAgeSeconds = correctionAgeSeconds
        self.correctionSource = correctionSource
        self.epochCount = epochCount
        self.receiverLabel = receiverLabel
        self.satelliteNote = satelliteNote
        self.name2 = name2
        self.poleHeightApplied = poleHeightApplied
    }

    private enum CodingKeys: String, CodingKey {
        case recordID, name, latitudeDegrees, longitudeDegrees
        case ellipsoidalHeightMeters, orthometricHeightMeters
        case horizontalAccuracyMeters, verticalAccuracyMeters, satelliteCount
        case fixDurationSeconds, recordedAt, kind, source, stage, solution
        case pdop, correctionAgeSeconds, correctionSource, epochCount
        case receiverLabel, satelliteNote, name2, poleHeightApplied
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        latitudeDegrees = try container.decode(Double.self, forKey: .latitudeDegrees)
        longitudeDegrees = try container.decode(Double.self, forKey: .longitudeDegrees)
        ellipsoidalHeightMeters = try container.decodeIfPresent(Double.self, forKey: .ellipsoidalHeightMeters)
        orthometricHeightMeters = try container.decodeIfPresent(Double.self, forKey: .orthometricHeightMeters)
        horizontalAccuracyMeters = try container.decode(Double.self, forKey: .horizontalAccuracyMeters)
        verticalAccuracyMeters = try container.decodeIfPresent(Double.self, forKey: .verticalAccuracyMeters)
        satelliteCount = try container.decodeIfPresent(Int.self, forKey: .satelliteCount)
        fixDurationSeconds = try container.decode(TimeInterval.self, forKey: .fixDurationSeconds)
        recordedAt = try container.decode(Date.self, forKey: .recordedAt)
        kind = try container.decodeIfPresent(String.self, forKey: .kind)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        stage = try container.decodeIfPresent(PositionStage.self, forKey: .stage)
        solution = try container.decodeIfPresent(FixQuality.self, forKey: .solution)
        pdop = try container.decodeIfPresent(Double.self, forKey: .pdop)
        correctionAgeSeconds = try container.decodeIfPresent(Double.self, forKey: .correctionAgeSeconds)
        correctionSource = try container.decodeIfPresent(String.self, forKey: .correctionSource)
        epochCount = try container.decodeIfPresent(Int.self, forKey: .epochCount)
        receiverLabel = try container.decodeIfPresent(String.self, forKey: .receiverLabel)
        satelliteNote = try container.decodeIfPresent(String.self, forKey: .satelliteNote)
        name2 = try container.decodeIfPresent(String.self, forKey: .name2)
        poleHeightApplied = try container.decodeIfPresent(Bool.self, forKey: .poleHeightApplied)
        if let stored = try container.decodeIfPresent(String.self, forKey: .recordID)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
            recordID = stored
        } else {
            recordID = CoordinateBookIdentity.legacyRecordID(
                name: name,
                recordedAt: recordedAt,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(CoordinateBookIdentity.resolvedRecordID(self), forKey: .recordID)
        try container.encode(name, forKey: .name)
        try container.encode(latitudeDegrees, forKey: .latitudeDegrees)
        try container.encode(longitudeDegrees, forKey: .longitudeDegrees)
        try container.encodeIfPresent(ellipsoidalHeightMeters, forKey: .ellipsoidalHeightMeters)
        try container.encodeIfPresent(orthometricHeightMeters, forKey: .orthometricHeightMeters)
        try container.encode(horizontalAccuracyMeters, forKey: .horizontalAccuracyMeters)
        try container.encodeIfPresent(verticalAccuracyMeters, forKey: .verticalAccuracyMeters)
        try container.encodeIfPresent(satelliteCount, forKey: .satelliteCount)
        try container.encode(fixDurationSeconds, forKey: .fixDurationSeconds)
        try container.encode(recordedAt, forKey: .recordedAt)
        try container.encodeIfPresent(kind, forKey: .kind)
        try container.encodeIfPresent(source, forKey: .source)
        try container.encodeIfPresent(stage, forKey: .stage)
        try container.encodeIfPresent(solution, forKey: .solution)
        try container.encodeIfPresent(pdop, forKey: .pdop)
        try container.encodeIfPresent(correctionAgeSeconds, forKey: .correctionAgeSeconds)
        try container.encodeIfPresent(correctionSource, forKey: .correctionSource)
        try container.encodeIfPresent(epochCount, forKey: .epochCount)
        try container.encodeIfPresent(receiverLabel, forKey: .receiverLabel)
        try container.encodeIfPresent(satelliteNote, forKey: .satelliteNote)
        try container.encodeIfPresent(name2, forKey: .name2)
        try container.encodeIfPresent(poleHeightApplied, forKey: .poleHeightApplied)
    }
}

public enum ProjectStoreError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case alreadyExists
    case missingProject
    case unreadable

    public var description: String {
        switch self {
        case .emptyName: return "名前を入れてください。"
        case .alreadyExists: return "同じ名前のプロジェクトがあります。"
        case .missingProject: return "プロジェクトが見つかりません。"
        case .unreadable: return "プロジェクトを読めませんでした。"
        }
    }
}

/// `ルート/プロジェクト名/` の下に、座標簿・記録・点群・設計・下敷き・出す を作る。
public enum ProjectStore {
    public static let childFolders = ["座標簿", "記録", "点群", "設計", "下敷き", "出す"]

    public static func create(name: String, at root: URL, now: Date = Date()) throws -> SurveyProject {
        guard let safe = safeComponent(name) else { throw ProjectStoreError.emptyName }
        let directory = root.appendingPathComponent(safe, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            throw ProjectStoreError.alreadyExists
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for folder in childFolders {
            try FileManager.default.createDirectory(at: directory.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        }
        let project = SurveyProject(name: safe, createdAt: now)
        try write(project, to: directory.appendingPathComponent("project.json"))
        return project
    }

    public static func list(at root: URL) throws -> [SurveyProject] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        return try urls.compactMap { url in
            let json = url.appendingPathComponent("project.json")
            guard FileManager.default.fileExists(atPath: json.path) else { return nil }
            let project = try read(SurveyProject.self, from: json)
            SiteCrsStore.activate(project, directory: url)
            return project
        }.sorted { $0.name < $1.name }
    }

    public static func save(_ project: SurveyProject, at root: URL) throws {
        let directory = try projectDirectory(project.name, at: root)
        try write(SiteCrsStore.aligned(project), to: directory.appendingPathComponent("project.json"))
    }

    /// フォルダごと名前を変える。座標簿の中身はそのまま。
    public static func rename(_ project: SurveyProject, to rawName: String, at root: URL) throws -> SurveyProject {
        guard let safe = safeComponent(rawName) else { throw ProjectStoreError.emptyName }
        if safe == project.name { return project }
        let from = try projectDirectory(project.name, at: root)
        let destination = root.appendingPathComponent(safe, isDirectory: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            throw ProjectStoreError.alreadyExists
        }
        try FileManager.default.moveItem(at: from, to: destination)
        var renamed = project
        renamed.name = safe
        try write(renamed, to: destination.appendingPathComponent("project.json"))
        return renamed
    }

    public static func deleteCoordinate(recordID: String, projectName: String, at root: URL) throws {
        let directory = try projectDirectory(projectName, at: root)
        try CoordinateBookStore.delete(recordID: recordID, projectDirectory: directory)
    }

    /// 同じ名前の行が1件だけのときに使う。複数あるときは記録の識別子で消す。
    public static func deleteCoordinate(name: String, projectName: String, at root: URL) throws {
        let directory = try projectDirectory(projectName, at: root)
        try CoordinateBookStore.delete(name: name, projectDirectory: directory)
    }

    /// 受け取ったバイト列を設計フォルダへそのまま置く。中身は書き換えない。
    public static func importDXF(
        data: Data,
        fileName: String,
        into project: inout SurveyProject,
        at root: URL,
        codePage: String,
        unsupported: [String: Int],
        now: Date = Date()
    ) throws -> String {
        let directory = try projectDirectory(project.name, at: root)
        let design = directory.appendingPathComponent("設計", isDirectory: true)
        let stored = uniqueFileName(preferred: fileName, in: design)
        try data.write(to: design.appendingPathComponent(stored))
        project.drawings.append(ProjectDrawing(
            fileName: stored,
            importedAt: now,
            codePage: codePage,
            unsupported: unsupported
        ))
        try save(project, at: root)
        try writeZoneTag(for: stored, zone: project.zone, axis: project.axis, projectName: project.name, at: root)
        return stored
    }

    /// 出すの1段目。図面の原本を現場の下敷きへ置き、最新の1枚を sheet.json に覚える。
    public static func saveSheet(
        data: Data,
        fileName: String,
        kind: String,
        projectName: String,
        at root: URL
    ) throws -> ProjectSheet {
        let directory = try projectDirectory(projectName, at: root)
        let folder = directory.appendingPathComponent("下敷き", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stored = uniqueFileName(preferred: fileName, in: folder)
        try data.write(to: folder.appendingPathComponent(stored))
        let record = ProjectSheet(fileName: stored, kind: kind, byteCount: data.count)
        try write(record, to: folder.appendingPathComponent("sheet.json"))
        return record
    }

    public static func loadSheet(projectName: String, at root: URL) -> ProjectSheet? {
        guard let directory = try? projectDirectory(projectName, at: root) else { return nil }
        let url = directory.appendingPathComponent("下敷き", isDirectory: true).appendingPathComponent("sheet.json")
        return try? read(ProjectSheet.self, from: url)
    }

    public static func saveInstrument(_ instrument: SiteInstrument, projectName: String, at root: URL) throws {
        let directory = try projectDirectory(projectName, at: root)
        try write(instrument, to: directory.appendingPathComponent("器械.json"))
    }

    public static func loadInstrument(projectName: String, at root: URL) -> SiteInstrument {
        guard let directory = try? projectDirectory(projectName, at: root) else { return SiteInstrument() }
        let url = directory.appendingPathComponent("器械.json")
        return (try? read(SiteInstrument.self, from: url)) ?? SiteInstrument()
    }

    public static func saveLocalization(_ record: SiteLocalizationRecord, projectName: String, at root: URL) throws {
        let directory = try projectDirectory(projectName, at: root)
        try write(record, to: directory.appendingPathComponent("合わせ.json"))
    }

    public static func loadLocalization(projectName: String, at root: URL) -> SiteLocalizationRecord? {
        guard let directory = try? projectDirectory(projectName, at: root) else { return nil }
        let url = directory.appendingPathComponent("合わせ.json")
        return try? read(SiteLocalizationRecord.self, from: url)
    }

    public static func clearLocalization(projectName: String, at root: URL) {
        guard let directory = try? projectDirectory(projectName, at: root) else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("合わせ.json"))
    }

    public static func sheetData(projectName: String, at root: URL) -> Data? {
        guard let record = loadSheet(projectName: projectName, at: root),
              let directory = try? projectDirectory(projectName, at: root) else { return nil }
        let url = directory.appendingPathComponent("下敷き", isDirectory: true).appendingPathComponent(record.fileName)
        return try? Data(contentsOf: url)
    }

    public static func originalDXF(fileName: String, projectName: String, at root: URL) throws -> Data {
        let directory = try projectDirectory(projectName, at: root)
        let url = directory.appendingPathComponent("設計", isDirectory: true).appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { throw ProjectStoreError.unreadable }
        return data
    }

    public static func writeZoneTag(for fileName: String, zone: Int?, axis: DrawingAxis, projectName: String, at root: URL) throws {
        let directory = try projectDirectory(projectName, at: root)
        let tag = ConversionTag(fileName: fileName, zone: zone, axis: axis, note: ConversionTag.keptOriginal)
        let base = (fileName as NSString).deletingPathExtension
        let url = directory
            .appendingPathComponent("設計", isDirectory: true)
            .appendingPathComponent("\(safeComponent(base) ?? "図面").変換.json")
        try write(tag, to: url)
    }

    public static func saveAlignment(_ record: AlignmentRecord, projectName: String, at root: URL) throws -> AlignmentRecord {
        guard let safe = safeComponent(record.name) else { throw ProjectStoreError.emptyName }
        let directory = try projectDirectory(projectName, at: root)
        let folder = directory
            .appendingPathComponent("設計", isDirectory: true)
            .appendingPathComponent("合わせ", isDirectory: true)
            .appendingPathComponent(safe, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let version = (try alignmentVersions(in: folder).max() ?? 0) + 1
        var stored = record
        stored.version = version
        stored.name = safe
        try write(stored, to: folder.appendingPathComponent("v\(version).json"))
        return stored
    }

    public static func alignments(projectName: String, at root: URL) throws -> [AlignmentRecord] {
        let directory = try projectDirectory(projectName, at: root)
        let folder = directory
            .appendingPathComponent("設計", isDirectory: true)
            .appendingPathComponent("合わせ", isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        var records: [AlignmentRecord] = []
        for name in names {
            let versions = try alignmentVersions(in: name)
            for version in versions {
                let url = name.appendingPathComponent("v\(version).json")
                if let record = try? read(AlignmentRecord.self, from: url) {
                    records.append(record)
                }
            }
        }
        return records.sorted { lhs, rhs in
            if lhs.name == rhs.name { return lhs.version < rhs.version }
            return lhs.name < rhs.name
        }
    }

    public static func addRecord(
        date: String,
        kind: String,
        name: String,
        projectName: String,
        at root: URL,
        now: Date = Date(),
        pointPrefix: String? = nil
    ) throws -> ProjectRecordNote {
        guard let safeDate = safeComponent(date), let safeKind = safeComponent(kind), let safeName = safeComponent(name) else {
            throw ProjectStoreError.emptyName
        }
        let note = ProjectRecordNote(
            date: safeDate,
            kind: safeKind,
            name: safeName,
            createdAt: now,
            pointPrefix: pointPrefix
        )
        let directory = try projectDirectory(projectName, at: root)
        let folder = directory
            .appendingPathComponent("記録", isDirectory: true)
            .appendingPathComponent(note.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(note, to: folder.appendingPathComponent("record.json"))
        return note
    }

    public static func setRecordPrefix(
        folder: String,
        prefix: String?,
        projectName: String,
        at root: URL
    ) throws {
        guard let safeFolder = safeComponent(folder) else { throw ProjectStoreError.emptyName }
        let directory = try projectDirectory(projectName, at: root)
        let url = directory
            .appendingPathComponent("記録", isDirectory: true)
            .appendingPathComponent(safeFolder, isDirectory: true)
            .appendingPathComponent("record.json")
        guard FileManager.default.fileExists(atPath: url.path) else { throw ProjectStoreError.missingProject }
        var note = try read(ProjectRecordNote.self, from: url)
        note.pointPrefix = prefix
        try write(note, to: url)
    }

    public static func recordNote(folder: String, projectName: String, at root: URL) throws -> ProjectRecordNote {
        guard let safeFolder = safeComponent(folder) else { throw ProjectStoreError.emptyName }
        let directory = try projectDirectory(projectName, at: root)
        let url = directory
            .appendingPathComponent("記録", isDirectory: true)
            .appendingPathComponent(safeFolder, isDirectory: true)
            .appendingPathComponent("record.json")
        return try read(ProjectRecordNote.self, from: url)
    }

    /// 座標簿へ1点を足す。同じ記録の識別子ならその行だけを直す。同じ名前の別記録は残す。
    public static func saveCoordinate(_ entry: CoordinateBookEntry, projectName: String, at root: URL) throws {
        try saveCoordinates([entry], projectName: projectName, at: root)
    }

    public static func saveCoordinates(_ entries: [CoordinateBookEntry], projectName: String, at root: URL) throws {
        let directory = try projectDirectory(projectName, at: root)
        try CoordinateBookStore.upsert(entries, projectDirectory: directory)
    }

    public static func coordinateBookEntries(projectName: String, at root: URL) -> [CoordinateBookEntry] {
        guard let directory = try? projectDirectory(projectName, at: root) else { return [] }
        if CoordinateBookStore.exists(projectDirectory: directory) {
            return CoordinateBookStore.entries(projectDirectory: directory)
        }
        return jsonCoordinateEntries(in: directory)
    }

    public static func coordinateBookNames(projectName: String, at root: URL) -> Set<String> {
        guard let directory = try? projectDirectory(projectName, at: root) else { return [] }
        if CoordinateBookStore.exists(projectDirectory: directory) {
            return CoordinateBookStore.names(projectDirectory: directory)
        }
        return Set(jsonCoordinateEntries(in: directory).map(\.name))
    }

    /// 保存済みの座標簿は SQLite で絞る。観測と既知点は件数が小さいのでメモリで足す。
    public static func filteredCoordinates(
        projectName: String,
        at root: URL,
        query: CoordinateBookQuery,
        observations: [FieldObservation],
        known: [ControlPoint],
        siteBook: [CoordinateBookEntry],
        setup: SiteDeliverySetup? = nil
    ) -> [CoordinateBookEntry] {
        guard let directory = try? projectDirectory(projectName, at: root) else {
            return CoordinateBookQuery.apply(
                CoordinateBookIndex.collect(book: siteBook, observations: observations, known: known, setup: setup),
                query: query
            )
        }
        let stored = CoordinateBookStore.exists(projectDirectory: directory)
            ? CoordinateBookStore.filter(query, projectDirectory: directory)
            : CoordinateBookQuery.apply(jsonCoordinateEntries(in: directory), query: query)
        let extras = CoordinateBookQuery.apply(
            CoordinateBookIndex.collect(book: siteBook, observations: observations, known: known, setup: setup),
            query: query
        )
        return mergeBook(stored: stored, extras: extras)
    }

    /// 画面に出す分だけ。全件は読み出さない。
    public static func coordinateBookPreview(
        projectName: String,
        at root: URL,
        query: CoordinateBookQuery,
        observations: [FieldObservation],
        known: [ControlPoint],
        siteBook: [CoordinateBookEntry],
        sampleLimit: Int = 8,
        setup: SiteDeliverySetup? = nil
    ) -> CoordinateBookPreview {
        let extras = CoordinateBookQuery.apply(
            CoordinateBookIndex.collect(book: siteBook, observations: observations, known: known, setup: setup),
            query: query
        )
        guard let directory = try? projectDirectory(projectName, at: root) else {
            return CoordinateBookPreview(count: extras.count, sample: Array(extras.prefix(sampleLimit)))
        }
        if !CoordinateBookStore.exists(projectDirectory: directory) {
            let stored = CoordinateBookQuery.apply(jsonCoordinateEntries(in: directory), query: query)
            let merged = mergeBook(stored: stored, extras: extras)
            return CoordinateBookPreview(count: merged.count, sample: Array(merged.prefix(sampleLimit)))
        }
        let storedCount = CoordinateBookStore.matchCount(query, projectDirectory: directory)
        let storedSample = CoordinateBookStore.filter(query, projectDirectory: directory, limit: sampleLimit)
        var extrasKept: [CoordinateBookEntry] = []
        var count = storedCount
        for entry in extras {
            let sameName = CoordinateBookStore.entries(named: entry.name, projectDirectory: directory)
            if CoordinateBookIdentity.containsIdentical(entry, in: sameName) { continue }
            extrasKept.append(entry)
            count += 1
        }
        let sample = CoordinateBookIdentity.ordered(storedSample + extrasKept)
        return CoordinateBookPreview(count: count, sample: Array(sample.prefix(sampleLimit)))
    }

    /// 保存済みの行は全部残す。観測や既知点は、同じ名前で同じ座標の行が無いときだけ足す。
    private static func mergeBook(stored: [CoordinateBookEntry], extras: [CoordinateBookEntry]) -> [CoordinateBookEntry] {
        var merged = stored
        for entry in extras {
            if CoordinateBookIdentity.containsIdentical(entry, in: stored) { continue }
            merged.append(entry)
        }
        return CoordinateBookIdentity.ordered(merged)
    }

    private static func jsonCoordinateEntries(in directory: URL) -> [CoordinateBookEntry] {
        let folder = directory.appendingPathComponent("座標簿", isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return CoordinateBookIdentity.ordered(urls.compactMap { url in
            guard url.pathExtension.lowercased() == "json" else { return nil }
            return try? read(CoordinateBookEntry.self, from: url)
        })
    }

    public static func exportDirectory(projectName: String, at root: URL) throws -> URL {
        let directory = try projectDirectory(projectName, at: root)
        let folder = directory.appendingPathComponent("出す", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    public static func projectDirectory(_ name: String, at root: URL) throws -> URL {
        guard let safe = safeComponent(name) else { throw ProjectStoreError.emptyName }
        let directory = root.appendingPathComponent(safe, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else { throw ProjectStoreError.missingProject }
        return directory
    }

    private static func alignmentVersions(in folder: URL) throws -> [Int] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).compactMap { url in
            let stem = url.deletingPathExtension().lastPathComponent
            guard stem.hasPrefix("v") else { return nil }
            return Int(stem.dropFirst())
        }
    }

    private static func uniqueFileName(preferred: String, in directory: URL) -> String {
        let cleaned = safeComponent(preferred) ?? "図面.dxf"
        let ext = (cleaned as NSString).pathExtension
        let base = (cleaned as NSString).deletingPathExtension
        var candidate = cleaned
        var number = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base)-\(number)" : "\(base)-\(number).\(ext)"
            number += 1
        }
        return candidate
    }

    static func safeComponent(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." || trimmed == ".." { return nil }
        let cleaned = String(trimmed.map { character in
            "/\\:?%*|\"<>".contains(character) ? "_" : character
        })
        if cleaned.isEmpty { return nil }
        return cleaned
    }

    /// この現場の基準点ファイル。座標簿フォルダに置き、別の現場とは混ぜない。
    public static func controlCatalogURL(projectName: String, at root: URL, fileName: String = "control-points.csv") throws -> URL {
        let directory = try projectDirectory(projectName, at: root)
        let folder = directory.appendingPathComponent("座標簿", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(fileName)
    }

    public static func saveControlCatalog(_ data: Data, projectName: String, at root: URL, fileName: String = "control-points.csv") throws {
        let url = try controlCatalogURL(projectName: projectName, at: root, fileName: fileName)
        try data.write(to: url, options: .atomic)
    }

    public static func loadControlCatalog(projectName: String, at root: URL) -> (data: Data, fileName: String)? {
        for fileName in ["control-points.json", "control-points.csv"] {
            guard let url = try? controlCatalogURL(projectName: projectName, at: root, fileName: fileName),
                  let data = try? Data(contentsOf: url),
                  !data.isEmpty else { continue }
            return (data, fileName)
        }
        return nil
    }

    /// 昔の共有ファイルは、その点を既に持っている現場だけが引き取る。
    public static func legacyCatalogBelongs(catalogNames: Set<String>, bookNames: Set<String>) -> Bool {
        !catalogNames.isEmpty && catalogNames.isSubset(of: bookNames)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: url)
        return try decoder.decode(type, from: data)
    }
}

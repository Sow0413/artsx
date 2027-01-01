import Foundation
import SurveyCore

/// 受け取ったスナップショット1件。受け取った時刻ごとに残す。
public struct ReceivedSnapshot: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var receivedAt: String
    public var fileSHA256: String
    public var fileName: String
    public var siteID: String
    public var crs: String
    public var createdAt: String
    public var imported: Bool
    public var importedCount: Int
    public var skippedNames: [String]

    public init(
        id: String,
        receivedAt: String,
        fileSHA256: String,
        fileName: String,
        siteID: String,
        crs: String,
        createdAt: String,
        imported: Bool = false,
        importedCount: Int = 0,
        skippedNames: [String] = []
    ) {
        self.id = id
        self.receivedAt = receivedAt
        self.fileSHA256 = fileSHA256
        self.fileName = fileName
        self.siteID = siteID
        self.crs = crs
        self.createdAt = createdAt
        self.imported = imported
        self.importedCount = importedCount
        self.skippedNames = skippedNames
    }

    public var receivedDate: Date? { CommonObservation.isoFormatter.date(from: receivedAt) }
}

public enum SnapshotReceiveOutcome: Equatable, Sendable {
    /// 新しく残した。
    case stored(ReceivedSnapshot)
    /// 同じファイルをすでに受け取っている。記録は増やさない。
    case duplicate(ReceivedSnapshot)
    case rejected(SnapshotReject)
}

public struct SnapshotImportResult: Equatable, Sendable {
    public var added: [CoordinateBookEntry]
    public var skippedNames: [String]
    public var missingCoordinates: [String]
    public init(added: [CoordinateBookEntry] = [], skippedNames: [String] = [], missingCoordinates: [String] = []) {
        self.added = added
        self.skippedNames = skippedNames
        self.missingCoordinates = missingCoordinates
    }
}

/// 受け取ったファイルの置き場。`snapshots/index.json` と、受け取った時刻ごとの本体。
public struct SnapshotArchive: Sendable {
    public var directory: URL
    public init(directory: URL) { self.directory = directory }

    public static func folder(in siteDirectory: URL) -> URL {
        siteDirectory.appendingPathComponent("snapshots", isDirectory: true)
    }

    public var indexURL: URL { directory.appendingPathComponent("index.json") }
    public var contextURL: URL { directory.appendingPathComponent("receiver-context.json") }

    public func loadIndex() -> [ReceivedSnapshot] {
        guard let data = try? Data(contentsOf: indexURL),
              let rows = try? SurveySnapshotCodec.decoder.decode([ReceivedSnapshot].self, from: data) else { return [] }
        return rows.sorted { $0.receivedAt > $1.receivedAt }
    }

    public func loadContext() -> SnapshotExpectation {
        guard let data = try? Data(contentsOf: contextURL),
              let ctx = try? JSONDecoder().decode(StoredContext.self, from: data) else { return SnapshotExpectation() }
        return SnapshotExpectation(siteID: ctx.siteID, crs: ctx.crs)
    }

    public func saveContext(_ expectation: SnapshotExpectation) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ctx = StoredContext(siteID: expectation.siteID, crs: expectation.crs)
        try JSONEncoder().encode(ctx).write(to: contextURL, options: .atomic)
    }

    public func snapshot(for record: ReceivedSnapshot) -> SurveySnapshot? {
        let url = directory.appendingPathComponent(record.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return SurveySnapshotCodec.open(data).snapshot
    }

    public func data(for record: ReceivedSnapshot) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(record.fileName))
    }

    /// 確かめてから残す。合わないものは残さない。同じファイルは二重にしない。
    @discardableResult
    public func receive(_ data: Data, expecting: SnapshotExpectation, at: Date) throws -> SnapshotReceiveOutcome {
        switch SurveySnapshotCodec.open(data, expecting: expecting) {
        case .rejected(let reject):
            return .rejected(reject)
        case .accepted(let snap):
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let digest = SurveySnapshotCodec.fileSHA256(data)
            var index = loadIndex()
            if let existing = index.first(where: { $0.fileSHA256 == digest }) {
                return .duplicate(existing)
            }
            let receivedAt = CommonObservation.isoFormatter.string(from: at)
            let stamp = receivedAt.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
            let fileName = "received-\(stamp)-\(digest.prefix(8)).\(SurveySnapshotFormat.fileExtension)"
            try data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
            let record = ReceivedSnapshot(
                id: digest,
                receivedAt: receivedAt,
                fileSHA256: digest,
                fileName: fileName,
                siteID: snap.siteID,
                crs: snap.crs,
                createdAt: snap.createdAt
            )
            index.insert(record, at: 0)
            try SurveySnapshotCodec.encoder.encode(index).write(to: indexURL, options: .atomic)
            if expecting.siteID == nil || expecting.crs == nil {
                try saveContext(SnapshotExpectation(siteID: snap.siteID, crs: snap.crs))
            }
            return .stored(record)
        }
    }

    public func markImported(_ id: String, added: Int, skipped: [String]) throws {
        var index = loadIndex()
        guard let i = index.firstIndex(where: { $0.id == id }) else { return }
        index[i].imported = true
        index[i].importedCount = added
        index[i].skippedNames = skipped
        try SurveySnapshotCodec.encoder.encode(index).write(to: indexURL, options: .atomic)
    }

    private struct StoredContext: Codable {
        var siteID: String?
        var crs: String?
    }
}

/// 計画点を座標簿の行にする。同じ名前で同じ座標の点は飛ばす。座標の計算は既存の `SitePlane.inverse` だけを使う。
public enum SnapshotBookImport {
    public static func candidates(from snap: SurveySnapshot, existing: [CoordinateBookEntry], recordedAt: Date) -> SnapshotImportResult {
        var kept = existing
        var added: [CoordinateBookEntry] = []
        var skipped: [String] = []
        var missing: [String] = []
        let world = snap.siteCrs.flatMap { try? SiteCrs($0) }
        for point in snap.plan {
            guard let northing = point.northing, let easting = point.easting,
                  let geo = inverse(northing: northing, easting: easting, crs: snap.crs, world: world) else {
                missing.append(point.name)
                continue
            }
            let entry = CoordinateBookEntry(
                name: point.name,
                latitudeDegrees: geo.latitude,
                longitudeDegrees: geo.longitude,
                ellipsoidalHeightMeters: nil,
                horizontalAccuracyMeters: 0,
                verticalAccuracyMeters: nil,
                satelliteCount: nil,
                fixDurationSeconds: 0,
                recordedAt: recordedAt,
                kind: point.kind ?? "計画点",
                source: "snapshot"
            )
            if CoordinateBookIdentity.containsIdentical(entry, in: kept) {
                skipped.append(point.name)
                continue
            }
            kept.append(entry)
            added.append(entry)
        }
        return SnapshotImportResult(added: added, skippedNames: skipped, missingCoordinates: missing)
    }

    public static func candidates(from snap: SurveySnapshot, existingNames: Set<String>, recordedAt: Date) -> SnapshotImportResult {
        _ = existingNames
        return candidates(from: snap, existing: [], recordedAt: recordedAt)
    }

    /// 世界の座標系の現場は、ファイルの中の設定だけで計算する（この端末が開いている別の現場の設定は使わない）。
    private static func inverse(northing: Double, easting: Double, crs: String, world: SiteCrs?) -> (latitude: Double, longitude: Double)? {
        if WorldSiteCRS.isWorld(crs) {
            return world?.inverse(north: northing, east: easting, height: world?.definition.refH ?? 0).map { ($0.latitude, $0.longitude) }
        }
        return SitePlane.inverse(northing: northing, easting: easting, crs: crs)
    }

    /// 座標簿へ入れる。同じ記録は上書きしない。同じ名前で座標が違えば別の行として足す。
    @discardableResult
    public static func importPlan(from snap: SurveySnapshot, projectDirectory: URL, existingNames: Set<String>, recordedAt: Date) throws -> SnapshotImportResult {
        _ = existingNames
        let existing = CoordinateBookStore.entries(projectDirectory: projectDirectory)
        let result = candidates(from: snap, existing: existing, recordedAt: recordedAt)
        if !result.added.isEmpty {
            try CoordinateBookStore.upsert(result.added, projectDirectory: projectDirectory)
        }
        return result
    }
}

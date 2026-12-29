import Foundation

/// 線・囲み・点の記号を端末内に置く。後からサーバー同期に載せられるよう、画面とは分ける。
public final class TowerSketchStore: @unchecked Sendable {
    public let bucket: TowerSketchBucket
    public let root: URL

    public init(bucket: TowerSketchBucket, root: URL? = nil) {
        self.bucket = bucket
        if let root {
            self.root = root
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.root = base.appendingPathComponent("artsx-tower-sketches", isDirectory: true)
        }
    }

    public func load(siteID: String) -> TowerSketchArchive {
        let url = fileURL(siteID: siteID)
        guard let data = try? Data(contentsOf: url) else { return TowerSketchArchive() }
        return (try? TowerSketchArchive.decode(data)) ?? TowerSketchArchive()
    }

    public func save(_ archive: TowerSketchArchive, siteID: String) {
        let url = fileURL(siteID: siteID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? archive.encode() else { return }
        try? data.write(to: url, options: .atomic)
    }

    public func clear(siteID: String) {
        try? FileManager.default.removeItem(at: fileURL(siteID: siteID))
    }

    private func fileURL(siteID: String) -> URL {
        let safe = siteID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let name = safe.isEmpty ? "local" : safe
        return root
            .appendingPathComponent(bucket.rawValue, isDirectory: true)
            .appendingPathComponent("\(name).json")
    }
}

/// 1現場分の控え。線ごとに UUID・更新時刻・削除の印を持つ。
public struct TowerSketchArchive: Equatable, Sendable {
    public var lines: [TowerSketchLine]
    public var areas: [TowerSketchArea]
    public var symbols: [TowerPointSymbol]

    public init(lines: [TowerSketchLine] = [], areas: [TowerSketchArea] = [], symbols: [TowerPointSymbol] = []) {
        self.lines = lines
        self.areas = areas
        self.symbols = symbols
    }

    public var visibleLines: [TowerSketchLine] { lines.filter { !$0.deleted } }
    public var visibleAreas: [TowerSketchArea] { areas.filter { !$0.deleted } }

    public func storedSymbol(for pointID: String) -> TowerPointSymbol? {
        let key = pointID
        return symbols.last { $0.pointID == key && !$0.deleted }
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(DTO(self))
    }

    public static func decode(_ data: Data) throws -> TowerSketchArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DTO.self, from: data).archive
    }

    private struct DTO: Codable {
        var lines: [LineDTO]
        var areas: [AreaDTO]
        var symbols: [SymbolDTO]

        init(_ archive: TowerSketchArchive) {
            lines = archive.lines.map(LineDTO.init)
            areas = archive.areas.map(AreaDTO.init)
            symbols = archive.symbols.map(SymbolDTO.init)
        }

        var archive: TowerSketchArchive {
            TowerSketchArchive(
                lines: lines.map(\.line),
                areas: areas.map(\.area),
                symbols: symbols.map(\.symbol)
            )
        }
    }

    private struct LineDTO: Codable {
        var id: UUID
        var point_ids: [String]
        var color_code: String
        var line_style_code: String
        var updated_at: Date
        var deleted: Bool

        init(_ line: TowerSketchLine) {
            id = line.id
            point_ids = line.pointIDs
            color_code = line.colorCode
            line_style_code = line.lineStyleCode
            updated_at = line.updatedAt
            deleted = line.deleted
        }

        var line: TowerSketchLine {
            TowerSketchLine(id: id, pointIDs: point_ids, colorCode: color_code, lineStyleCode: line_style_code, updatedAt: updated_at, deleted: deleted)
        }
    }

    private struct AreaDTO: Codable {
        var id: UUID
        var point_ids: [String]
        var color_code: String
        var line_style_code: String
        var updated_at: Date
        var deleted: Bool

        init(_ area: TowerSketchArea) {
            id = area.id
            point_ids = area.pointIDs
            color_code = area.colorCode
            line_style_code = area.lineStyleCode
            updated_at = area.updatedAt
            deleted = area.deleted
        }

        var area: TowerSketchArea {
            TowerSketchArea(id: id, pointIDs: point_ids, colorCode: color_code, lineStyleCode: line_style_code, updatedAt: updated_at, deleted: deleted)
        }
    }

    private struct SymbolDTO: Codable {
        var point_id: String
        var symbol_code: String
        var updated_at: Date
        var deleted: Bool

        init(_ symbol: TowerPointSymbol) {
            point_id = symbol.pointID
            symbol_code = symbol.symbolCode
            updated_at = symbol.updatedAt
            deleted = symbol.deleted
        }

        var symbol: TowerPointSymbol {
            TowerPointSymbol(pointID: point_id, symbolCode: symbol_code, updatedAt: updated_at, deleted: deleted)
        }
    }
}

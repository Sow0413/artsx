import Foundation

/// 図をサーバーと同期する。圏外の編集はためて、つながったら送る。
@MainActor
public final class DrawingSyncStore {
    public let commander: Commander
    public var onChange: (() -> Void)?
    public private(set) var version = 0
    public private(set) var pending = false
    public private(set) var message: String?
    public private(set) var lastDXFURL: URL?
    public var pointIDForSketch: (String) -> String = { $0 }

    private var queued: [String: Any]?
    private let file: URL?

    public init(commander: Commander, file: URL? = nil) {
        self.commander = commander
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            queued = obj
            pending = true
            version = AdvanceJSON.int(obj["base_version"]) ?? 0
        }
    }

    public static func queueFile(siteID: String, bucket: String) -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safe = siteID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let folder = root.appendingPathComponent("artsx-drawing-queue", isDirectory: true)
            .appendingPathComponent(bucket, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(safe.isEmpty ? "local" : safe).json")
    }

    public func pull(into book: TowerSketchBook) async {
        do {
            let snap = try await commander.fetchDrawings()
            version = snap.version
            book.applyServer(snap, pointIDForSketch: pointIDForSketch)
            message = nil
        } catch GatewayError.notFound {
            // 図の口が無い現場。手元の図のまま。
        } catch {
            message = advanceMessage(error)
        }
        changed()
    }

    public func push(archive: TowerSketchArchive) async {
        let payload = Self.payload(archive: archive, baseVersion: version, pointIDForSketch: pointIDForSketch)
        queued = payload
        pending = true
        saveQueue()
        await flush()
    }

    public func flush() async {
        guard var payload = queued else { pending = false; return }
        payload["base_version"] = version
        do {
            let shapes = payload["shapes"] as? [[String: Any]] ?? []
            let symbols = payload["symbols"] as? [[String: Any]] ?? []
            let idem = payload["idem_key"] as? String ?? UUID().uuidString.lowercased()
            let snap = try await commander.putDrawings(idem: idem, baseVersion: version, shapes: shapes, symbols: symbols)
            version = snap.version
            queued = nil
            pending = false
            saveQueue()
            message = nil
        } catch let error as GatewayError where error.isRetryable {
            message = "図は圏外のため貯めました。つながったら送ります"
        } catch GatewayError.conflict(let why) where why == "version_mismatch" {
            if let snap = try? await commander.fetchDrawings() { version = snap.version }
            message = "図の版が違います。取り直してから送ります"
        } catch {
            message = advanceMessage(error)
        }
        changed()
    }

    public func exportDXF(siteLabel: String) async -> URL? {
        do {
            let data = try await commander.exportDrawingsDXF()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("artsx-dxf", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let safe = siteLabel.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            let url = folder.appendingPathComponent("\(safe.isEmpty ? "site" : safe)_drawings.dxf")
            try data.write(to: url, options: .atomic)
            lastDXFURL = url
            message = nil
            changed()
            return url
        } catch {
            message = advanceMessage(error)
            changed()
            return nil
        }
    }

    static func payload(archive: TowerSketchArchive, baseVersion: Int, pointIDForSketch: (String) -> String) -> [String: Any] {
        var shapes: [[String: Any]] = []
        for line in archive.lines {
            if line.deleted {
                shapes.append(["shape_id": line.id.uuidString.lowercased(), "deleted": true])
            } else {
                shapes.append([
                    "shape_id": line.id.uuidString.lowercased(),
                    "kind": "line",
                    "point_ids": line.pointIDs.map(pointIDForSketch),
                    "color_code": line.colorCode,
                    "line_style_code": line.lineStyleCode,
                ])
            }
        }
        for area in archive.areas {
            if area.deleted {
                shapes.append(["shape_id": area.id.uuidString.lowercased(), "deleted": true])
            } else {
                shapes.append([
                    "shape_id": area.id.uuidString.lowercased(),
                    "kind": "polygon",
                    "point_ids": area.pointIDs.map(pointIDForSketch),
                    "color_code": area.colorCode,
                    "line_style_code": area.lineStyleCode,
                ])
            }
        }
        let symbols: [[String: Any]] = archive.symbols.map { symbol in
            [
                "point_id": pointIDForSketch(symbol.pointID),
                "symbol_code": symbol.deleted ? NSNull() : symbol.symbolCode,
            ]
        }
        return [
            "idem_key": "draw-\(UUID().uuidString.lowercased())",
            "base_version": baseVersion,
            "shapes": shapes,
            "symbols": symbols,
        ]
    }

    private func saveQueue() {
        guard let file else { return }
        if let queued, let data = try? JSONSerialization.data(withJSONObject: queued) {
            try? data.write(to: file, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func changed() { onChange?() }
}

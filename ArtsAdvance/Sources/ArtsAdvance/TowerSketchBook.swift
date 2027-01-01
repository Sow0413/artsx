import Foundation

/// 司令塔の作図。線を引く、面積、記号。子機の画面では使わない。
@MainActor
public final class TowerSketchBook {
    public enum Tool: String, Equatable, Sendable {
        case none
        case line
        case area
        case symbol
    }

    public var onChange: (() -> Void)?
    public var onPersist: (() -> Void)?
    private var applyingServer = false
    public let store: TowerSketchStore
    public private(set) var siteID: String = ""
    public private(set) var archive = TowerSketchArchive()
    public private(set) var tool: Tool = .none
    public private(set) var draftPointIDs: [String] = []
    public var draftColorCode: String = TowerSketchCodes.defaultColor
    public var draftLineStyleCode: String = TowerSketchCodes.defaultLineStyle
    public private(set) var selectedLineID: UUID?
    public private(set) var selectedAreaID: UUID?
    public private(set) var symbolPointID: String?

    public init(store: TowerSketchStore) {
        self.store = store
    }

    public var isDrawing: Bool { tool == .line || tool == .area }

    public func load(siteID: String) {
        self.siteID = siteID
        archive = store.load(siteID: siteID)
        cancel()
        selectedLineID = nil
        selectedAreaID = nil
        symbolPointID = nil
        changed()
    }

    public func startLine() {
        tool = .line
        draftPointIDs = []
        selectedLineID = nil
        selectedAreaID = nil
        changed()
    }

    public func startArea() {
        tool = .area
        draftPointIDs = []
        selectedLineID = nil
        selectedAreaID = nil
        changed()
    }

    public func startSymbol(pointID: String?) {
        tool = .symbol
        draftPointIDs = []
        symbolPointID = pointID.map(PointName.key)
        changed()
    }

    /// 作図中に点を足す。同じ点の連続は足さない。座標の無い点も ID だけ残す。
    @discardableResult
    public func addPoint(_ rawID: String) -> Bool {
        guard isDrawing else { return false }
        let key = PointName.key(rawID)
        guard !key.isEmpty else { return false }
        if draftPointIDs.last == key { return false }
        draftPointIDs.append(key)
        changed()
        return true
    }

    public func undo() {
        guard isDrawing, !draftPointIDs.isEmpty else { return }
        draftPointIDs.removeLast()
        changed()
    }

    public func cancel() {
        tool = .none
        draftPointIDs = []
        changed()
    }

    public func setDraftColor(_ code: String, now: Date) {
        draftColorCode = code
        if let id = selectedLineID { updateLine(id, color: code, style: nil, now: now) }
        if let id = selectedAreaID { updateArea(id, color: code, style: nil, now: now) }
        changed()
    }

    public func setDraftLineStyle(_ code: String, now: Date) {
        draftLineStyleCode = code
        if let id = selectedLineID { updateLine(id, color: nil, style: code, now: now) }
        if let id = selectedAreaID { updateArea(id, color: nil, style: code, now: now) }
        changed()
    }

    @discardableResult
    public func complete(now: Date) -> Bool {
        switch tool {
        case .line:
            guard draftPointIDs.count >= 2 else { return false }
            let line = TowerSketchLine(
                pointIDs: draftPointIDs,
                colorCode: draftColorCode,
                lineStyleCode: draftLineStyleCode,
                updatedAt: now
            )
            archive.lines.append(line)
            persist()
            draftPointIDs = []
            tool = .none
            selectedLineID = line.id
            changed()
            return true
        case .area:
            guard draftPointIDs.count >= 3 else { return false }
            let area = TowerSketchArea(
                pointIDs: draftPointIDs,
                colorCode: draftColorCode,
                lineStyleCode: draftLineStyleCode,
                updatedAt: now
            )
            archive.areas.append(area)
            persist()
            draftPointIDs = []
            tool = .none
            selectedAreaID = area.id
            changed()
            return true
        default:
            return false
        }
    }

    public func selectLine(_ id: UUID?) {
        selectedLineID = id
        selectedAreaID = nil
        if let id, let line = archive.lines.first(where: { $0.id == id && !$0.deleted }) {
            draftColorCode = line.colorCode
            draftLineStyleCode = line.lineStyleCode
        }
        changed()
    }

    public func selectArea(_ id: UUID?) {
        selectedAreaID = id
        selectedLineID = nil
        if let id, let area = archive.areas.first(where: { $0.id == id && !$0.deleted }) {
            draftColorCode = area.colorCode
            draftLineStyleCode = area.lineStyleCode
        }
        changed()
    }

    public func deleteSelected(now: Date) {
        if let id = selectedLineID, let i = archive.lines.firstIndex(where: { $0.id == id }) {
            archive.lines[i].deleted = true
            archive.lines[i].updatedAt = now
            selectedLineID = nil
            persist()
        }
        if let id = selectedAreaID, let i = archive.areas.firstIndex(where: { $0.id == id }) {
            archive.areas[i].deleted = true
            archive.areas[i].updatedAt = now
            selectedAreaID = nil
            persist()
        }
        changed()
    }

    public func setSymbol(pointID: String, code: String, now: Date) {
        let key = PointName.key(pointID)
        archive.symbols.removeAll { $0.pointID == key }
        archive.symbols.append(TowerPointSymbol(pointID: key, symbolCode: code, updatedAt: now, deleted: false))
        persist()
        changed()
    }

    /// 標準に戻す。保存してあるコードは削除の印を付けて残す。
    public func resetSymbol(pointID: String, now: Date) {
        let key = PointName.key(pointID)
        if let i = archive.symbols.lastIndex(where: { $0.pointID == key }) {
            archive.symbols[i].deleted = true
            archive.symbols[i].updatedAt = now
        } else {
            archive.symbols.append(TowerPointSymbol(pointID: key, symbolCode: "", updatedAt: now, deleted: true))
        }
        persist()
        changed()
    }

    /// 画面用。削除済みと、標準扱いにする知らないコードは nil。保存値そのものは消さない。
    public func displaySymbol(for pointID: String) -> String? {
        guard let stored = archive.storedSymbol(for: PointName.key(pointID)) else { return nil }
        return TowerSketchCodes.displaySymbol(stored.symbolCode)
    }

    public func storedSymbolCode(for pointID: String) -> String? {
        archive.storedSymbol(for: PointName.key(pointID))?.symbolCode
    }

    /// サーバーの図で手元を置き換える。欠けた欄の図形は飛ばす。
    public func applyServer(_ snap: DrawingSnapshot, pointIDForSketch: (String) -> String) {
        let now = Date()
        var lines: [TowerSketchLine] = []
        var areas: [TowerSketchArea] = []
        for shape in snap.shapes {
            let deleted = shape["deleted"] as? Bool ?? false
            if deleted { continue }
            let ids = (shape["point_ids"] as? [String] ?? []).map { PointName.key($0) }.filter { !$0.isEmpty }
            let color = (shape["color_code"] as? String) ?? TowerSketchCodes.defaultColor
            let style = (shape["line_style_code"] as? String) ?? TowerSketchCodes.defaultLineStyle
            let sid = (shape["shape_id"] as? String) ?? UUID().uuidString
            let id = Self.uuid(from: sid)
            switch shape["kind"] as? String {
            case "polygon":
                guard ids.count >= 3 else { continue }
                areas.append(TowerSketchArea(id: id, pointIDs: ids, colorCode: color, lineStyleCode: style, updatedAt: now))
            case "line", nil:
                guard ids.count >= 2 else { continue }
                lines.append(TowerSketchLine(id: id, pointIDs: ids, colorCode: color, lineStyleCode: style, updatedAt: now))
            default:
                continue
            }
        }
        var symbols: [TowerPointSymbol] = []
        for (pid, code) in snap.symbols {
            symbols.append(TowerPointSymbol(pointID: PointName.key(pid), symbolCode: code, updatedAt: now, deleted: false))
        }
        archive = TowerSketchArchive(lines: lines, areas: areas, symbols: symbols)
        applyingServer = true
        persist()
        applyingServer = false
        changed()
        _ = pointIDForSketch
    }

    static func uuid(from raw: String) -> UUID {
        if let id = UUID(uuidString: raw) { return id }
        var bytes = [UInt8](repeating: 0, count: 16)
        for (i, b) in raw.utf8.enumerated() { bytes[i % 16] ^= b }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    public func chooseSymbolPoint(_ pointID: String?) {
        symbolPointID = pointID.map(PointName.key)
        if tool != .symbol { tool = .symbol }
        changed()
    }

    private func updateLine(_ id: UUID, color: String?, style: String?, now: Date) {
        guard let i = archive.lines.firstIndex(where: { $0.id == id && !$0.deleted }) else { return }
        if let color { archive.lines[i].colorCode = color }
        if let style { archive.lines[i].lineStyleCode = style }
        archive.lines[i].updatedAt = now
        persist()
    }

    private func updateArea(_ id: UUID, color: String?, style: String?, now: Date) {
        guard let i = archive.areas.firstIndex(where: { $0.id == id && !$0.deleted }) else { return }
        if let color { archive.areas[i].colorCode = color }
        if let style { archive.areas[i].lineStyleCode = style }
        archive.areas[i].updatedAt = now
        persist()
    }

    private func persist() {
        guard !siteID.isEmpty else { return }
        store.save(archive, siteID: siteID)
        if !applyingServer { onPersist?() }
    }

    private func changed() { onChange?() }
}

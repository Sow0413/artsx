import Foundation

/// `/v1/me` の capabilities。欄が無ければ古いサーバーで、新しい口は使わない。
public struct AdvanceCapabilities: Equatable, Sendable {
    public var present: Bool
    public var advanceSync: Int
    public var bookRead: Bool
    public var pendingObservations: Bool
    public var conflicts: Bool
    public var newpoint: Bool
    public var drawings: Bool
    public var drawingsExport: [String]
    public var symbols: [String]
    public var colors: [String]
    public var lineStyles: [String]

    public static let none = AdvanceCapabilities(
        present: false, advanceSync: 0, bookRead: false, pendingObservations: false,
        conflicts: false, newpoint: false, drawings: false, drawingsExport: [],
        symbols: [], colors: [], lineStyles: [])

    public init(present: Bool, advanceSync: Int, bookRead: Bool, pendingObservations: Bool,
                conflicts: Bool, newpoint: Bool, drawings: Bool, drawingsExport: [String],
                symbols: [String], colors: [String], lineStyles: [String]) {
        self.present = present
        self.advanceSync = advanceSync
        self.bookRead = bookRead
        self.pendingObservations = pendingObservations
        self.conflicts = conflicts
        self.newpoint = newpoint
        self.drawings = drawings
        self.drawingsExport = drawingsExport
        self.symbols = symbols
        self.colors = colors
        self.lineStyles = lineStyles
    }

    public var canExportDXF: Bool { drawingsExport.contains("dxf") }

    /// `capabilities` が辞書でなければ古いサーバー。欠けた真偽は false。
    public static func parse(_ raw: Any?) -> AdvanceCapabilities {
        guard let j = raw as? [String: Any] else { return .none }
        func flag(_ key: String) -> Bool {
            if let b = j[key] as? Bool { return b }
            if let n = j[key] as? NSNumber { return n.boolValue }
            return false
        }
        func list(_ key: String) -> [String] { j[key] as? [String] ?? [] }
        return AdvanceCapabilities(
            present: true,
            advanceSync: (j["advance_sync"] as? NSNumber)?.intValue ?? 0,
            bookRead: flag("book_read"),
            pendingObservations: flag("pending_observations"),
            conflicts: flag("conflicts"),
            newpoint: flag("newpoint"),
            drawings: flag("drawings"),
            drawingsExport: list("drawings_export"),
            symbols: list("symbols"),
            colors: list("colors"),
            lineStyles: list("line_styles")
        )
    }

    public static func parseMe(_ me: [String: Any]) -> AdvanceCapabilities {
        parse(me["capabilities"])
    }
}

enum AdvanceJSON {
    static func text(_ raw: Any?) -> String? {
        guard let s = raw as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func pointID(_ j: [String: Any]) -> String? {
        text(j["point_id"]) ?? text(j["pid"]) ?? text(j["point_uuid"]) ?? text(j["uuid"])
    }

    static func number(_ j: [String: Any], _ keys: String...) -> Double? {
        for k in keys {
            if let n = (j[k] as? NSNumber)?.doubleValue { return n }
        }
        return nil
    }

    static func int(_ raw: Any?) -> Int? {
        (raw as? NSNumber)?.intValue
    }

    static func pathEncode(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? raw
    }
}

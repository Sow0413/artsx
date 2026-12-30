import Foundation

public enum MarkShape: Equatable, Sendable {
    case control
    case observed
}

public struct SameNameOffset: Equatable, Sendable {
    public var deltaNorthMeters: Double
    public var deltaEastMeters: Double
    public var deltaHeightMeters: Double?
    public var line: String
}

/// 座標簿の点を地図の印にする。距離では落とさない。
public enum SurveyMarkLayer {
    /// 基準点は三角、観測点は別の丸。
    public static func markShape(_ point: ControlPoint) -> MarkShape {
        point.id.hasPrefix("book-") ? .observed : .control
    }

    /// 同名のときは基準点。観測点は、その印を人が選んだときだけ。
    public static func defaultTarget(
        catalog: [ControlPoint],
        book: [ControlPoint],
        name: String,
        explicitBookID: String?
    ) -> ControlPoint? {
        if let explicitBookID, let chosen = book.first(where: { $0.id == explicitBookID && $0.name == name }) {
            return chosen
        }
        return catalog.first { $0.name == name } ?? book.first { $0.name == name }
    }

    /// 較差の相手は反対の種類。候補が複数なら、選んだ点に一番近いもの。
    public static func offsetPartner(of selected: ControlPoint, among marks: [ControlPoint]) -> ControlPoint? {
        let wanted: MarkShape = markShape(selected) == .observed ? .control : .observed
        let candidates = marks.filter {
            $0.name == selected.name && $0.id != selected.id && markShape($0) == wanted
        }
        return candidates.min { lhs, rhs in
            separation(selected, lhs) < separation(selected, rhs)
        }
    }

    private static func separation(_ left: ControlPoint, _ right: ControlPoint) -> Double {
        let north = left.latitudeDegrees - right.latitudeDegrees
        let east = left.longitudeDegrees - right.longitudeDegrees
        return north * north + east * east
    }

    /// 同名の較差。平面は現場の系。観測から基準を引く。
    public static func sameNameOffset(control: ControlPoint, observed: ControlPoint, zone: Int) -> SameNameOffset? {
        guard control.name == observed.name, !control.name.isEmpty else { return nil }
        guard let controlPlane = PlaneRectangular.forward(
            latitudeDegrees: control.latitudeDegrees,
            longitudeDegrees: control.longitudeDegrees,
            zone: zone
        ), let observedPlane = PlaneRectangular.forward(
            latitudeDegrees: observed.latitudeDegrees,
            longitudeDegrees: observed.longitudeDegrees,
            zone: zone
        ) else { return nil }
        let deltaNorth = observedPlane.northingMeters - controlPlane.northingMeters
        let deltaEast = observedPlane.eastingMeters - controlPlane.eastingMeters
        let deltaHeight: Double?
        var heightNote: String?
        if let controlHeight = control.heightMeters, let observedHeight = observed.heightMeters,
           controlHeight.isFinite, observedHeight.isFinite,
           control.heightKind == observed.heightKind, control.heightKind != .unspecified {
            deltaHeight = observedHeight - controlHeight
        } else if control.heightMeters != nil || observed.heightMeters != nil || control.ellipsoidalHeightMeters != nil || observed.ellipsoidalHeightMeters != nil {
            deltaHeight = nil
            heightNote = "ΔHは高さの種類が違うので出していません"
        } else {
            deltaHeight = nil
        }
        var line = String(format: "ΔN %+.3f　ΔE %+.3f", deltaNorth, deltaEast)
        if let deltaHeight {
            line += String(format: "　ΔH %+.3f", deltaHeight)
        } else if let heightNote {
            line += "　" + heightNote
        }
        return SameNameOffset(
            deltaNorthMeters: deltaNorth,
            deltaEastMeters: deltaEast,
            deltaHeightMeters: deltaHeight,
            line: line
        )
    }

    public static func marks(from entries: [CoordinateBookEntry]) -> [ControlPoint] {
        entries.map { entry in
            let label = CoordinateBookIdentity.displayLabel(entry, among: entries)
            return ControlPoint(
                id: "book-\(CoordinateBookIdentity.resolvedRecordID(entry))",
                name: entry.name,
                kind: entry.kind ?? "測点",
                latitudeDegrees: entry.latitudeDegrees,
                longitudeDegrees: entry.longitudeDegrees,
                heightMeters: entry.orthometricHeightMeters,
                ellipsoidalHeightMeters: entry.ellipsoidalHeightMeters,
                heightKind: entry.orthometricHeightMeters != nil
                    ? .orthometric
                    : (entry.ellipsoidalHeightMeters == nil ? .unspecified : .ellipsoidal),
                sourceNote: CoordinateBookIdentity.visibleSource(entry.source),
                displayName: label == entry.name ? nil : label
            )
        }
    }

    public static func recordID(fromMarkID id: String) -> String? {
        guard id.hasPrefix("book-") else { return nil }
        let recordID = String(id.dropFirst(5))
        return recordID.isEmpty ? nil : recordID
    }

    /// 同じ現場の台帳に、同じ名前と位置の基準点が既にあれば、地図では台帳の印だけ残す。
    public static func siteMarks(catalog: [ControlPoint], book: [ControlPoint]) -> [ControlPoint] {
        let unique = catalog.filter { point in
            !book.contains { mark in
                mark.name == point.name
                    && abs(mark.latitudeDegrees - point.latitudeDegrees) < 1e-7
                    && abs(mark.longitudeDegrees - point.longitudeDegrees) < 1e-7
            }
        }
        return forMap(catalog: unique, book: book)
    }

    /// 基準点と観測点は、出どころと名前の id で両方残す。
    public static func forMap(catalog: [ControlPoint], book: [ControlPoint]) -> [ControlPoint] {
        var byID: [String: ControlPoint] = [:]
        for (index, point) in catalog.enumerated() {
            byID[mapKey(point, fallback: "catalog-\(index)")] = point
        }
        for (index, point) in book.enumerated() {
            byID[mapKey(point, fallback: "book-\(index)-\(point.name)")] = point
        }
        return byID.values.sorted { lhs, rhs in
            if lhs.name == rhs.name { return lhs.id < rhs.id }
            return lhs.name < rhs.name
        }
    }

    private static func mapKey(_ point: ControlPoint, fallback: String) -> String {
        point.id.isEmpty ? fallback : point.id
    }

    /// 現場があるときは距離で落とさない。現場が無いときだけ、現在地から 50km 以内。
    public static func catalog(
        _ points: [ControlPoint],
        siteSelected: Bool,
        userLatitude: Double?,
        userLongitude: Double?
    ) -> [ControlPoint] {
        if siteSelected { return points }
        return ControlPointCatalog.visible(
            points,
            userLatitude: userLatitude,
            userLongitude: userLongitude,
            bounds: nil
        )
    }
}

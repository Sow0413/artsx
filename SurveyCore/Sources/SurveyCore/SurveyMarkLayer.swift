import Foundation

/// 座標簿の点を地図の印にする。距離では落とさない。
public enum SurveyMarkLayer {
    public static func marks(from entries: [CoordinateBookEntry]) -> [ControlPoint] {
        entries.map { entry in
            ControlPoint(
                id: "book-\(entry.name)",
                name: entry.name,
                kind: entry.kind ?? "測点",
                latitudeDegrees: entry.latitudeDegrees,
                longitudeDegrees: entry.longitudeDegrees,
                heightMeters: nil,
                ellipsoidalHeightMeters: entry.ellipsoidalHeightMeters,
                heightKind: entry.ellipsoidalHeightMeters == nil ? .unspecified : .ellipsoidal,
                sourceNote: entry.source ?? ""
            )
        }
    }

    /// 画面付近の基準点カタログに、この現場の台帳を足す。同じ名前は台帳を出す。
    public static func forMap(catalog: [ControlPoint], book: [ControlPoint]) -> [ControlPoint] {
        var byName: [String: ControlPoint] = [:]
        for point in catalog {
            byName[point.name] = point
        }
        for point in book where !point.name.isEmpty {
            byName[point.name] = point
        }
        return byName.values.sorted { lhs, rhs in
            if lhs.name == rhs.name { return lhs.id < rhs.id }
            return lhs.name < rhs.name
        }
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

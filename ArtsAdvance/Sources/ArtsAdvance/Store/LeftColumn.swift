import Foundation
import SurveyCore

// 左（sidebar）：現場の頭・子機の列。どちらもボードから作るだけ（通信しない）。

/// 現場の頭。
public struct SiteHeaderModel: Equatable, Sendable {
    public var siteNo: String?
    public var siteName: String?
    public var crs: String?
    /// 画面の見出し。名前があれば名前、無ければ番号。
    public var titleText: String {
        if let siteName, !siteName.isEmpty { return siteName }
        return siteNo.map { "現場 \($0)" } ?? "現場なし"
    }
    /// 例「全体 30 点のうち 4 点済み」。計画点が読めていれば点の列（PointProgress）の数、無ければボードの数。
    public var summaryText: String
    public var grayCount: Int
    /// 例「灰色 2 台」。0 台なら nil。
    public var grayText: String? { grayCount == 0 ? nil : "灰色 \(grayCount) 台" }
    /// ボードが取れていない時の知らせ（例「ボードが取れません（12秒）: 通信できません」）。
    public var connectionText: String?

    public static func make(board: BoardState?, progress: PointProgress?, boardError: String?, lastOK: Date?, now: Date) -> SiteHeaderModel {
        let summary = progress?.summaryText ?? board?.summaryText ?? "全体 0 点のうち 0 点済み"
        var conn: String?
        if let boardError {
            if let lastOK { conn = "ボードが取れません（\(Int(now.timeIntervalSince(lastOK)))秒）: \(boardError)" }
            else { conn = "ボードが取れません: \(boardError)" }
        }
        return SiteHeaderModel(siteNo: board?.siteNo, siteName: board?.siteName, crs: board?.crs, summaryText: summary, grayCount: board?.grayCount ?? 0, connectionText: conn)
    }
}

/// 子機の列の1行。
public struct RoverRowModel: Equatable, Sendable, Identifiable {
    public var roverNo: String
    public var deviceID: String?
    public var tone: BoardTone
    /// 解の文字（灰色の時も解は出す。色だけ灰色）。
    public var solutionText: String
    public var correctionText: String
    public var progressText: String
    /// 灰色の時だけ。例「42秒 受信なし」・まだ一度も来ていなければ「まだ受信なし」。
    public var silentText: String?
    public var batteryText: String?
    public var isSelected: Bool
    public var id: String { roverNo }

    public static func rows(_ b: BoardState, selected: String? = nil) -> [RoverRowModel] {
        b.rovers.map { t in
            let silent: String? = t.isGray ? (t.lastReceivedAt == nil ? "まだ受信なし" : "\(Int(t.silentSeconds))秒 受信なし") : nil
            return RoverRowModel(roverNo: t.roverNo, deviceID: t.deviceID, tone: t.tone, solutionText: t.solution.label,
                                 correctionText: t.correctionLabel, progressText: t.progressLabel, silentText: silent,
                                 batteryText: t.battery.map { "電池 \($0)%" }, isSelected: t.roverNo == selected)
        }
    }
}

/// 中（content）：地図・図面に置く印。
public struct RoverMark: Equatable, Sendable, Identifiable {
    public var roverNo: String
    public var latitude: Double
    public var longitude: Double
    /// 現場の平面。系が決まらないときは nil（地図に置かない）。
    public var northing: Double?
    public var easting: Double?
    public var heading: Double?
    public var tone: BoardTone
    public var colorIndex: Int
    public var solutionText: String
    public var accuracyText: String
    public var correctionText: String
    public var mapCaption: String
    public var staleText: String?
    public var healthText: String?
    public var silentSeconds: Double
    public var isGray: Bool
    public var correctionApplied: Bool
    public var correctionOffsetText: String?
    public var id: String { roverNo }
}

/// 計画点の印。済み●／残り◇（色だけに頼らず形でも分ける）。
public struct PlanMark: Equatable, Sendable, Identifiable {
    public enum Shape: String, Sendable { case doneDot = "●", remainingDiamond = "◇" }
    public var name: String
    public var northing: Double?
    public var easting: Double?
    public var shape: Shape
    /// 割り振られた R番号（無ければ nil＝色なし）。
    public var roverNo: String?
    public var colorIndex: Int?
    public var id: String { PointName.key(name) }
}

public enum MapMarks {
    /// R番号ごとの色の番号（R01→0 … R10→9）。読めない R番号は 10。
    public static func colorIndex(_ roverNo: String) -> Int {
        let k = PointName.key(roverNo)
        guard k.hasPrefix("R"), let n = Int(k.dropFirst()), (1...10).contains(n) else { return 10 }
        return n - 1
    }
    /// 位置の無い子機は印を出さない（灰色でも位置があれば最後の位置に灰色で出す）。
    /// 平面は `SitePlane`（`PlaneRectangular.forward`）。系が決まらないときは平面を持たない。
    public static func rovers(
        _ b: BoardState?,
        now: Date = Date(),
        correction: ControlCorrection? = nil,
        applyCorrection: Bool = false
    ) -> [RoverMark] {
        (b?.rovers ?? []).compactMap { t in
            guard let display = RoverDisplayBuilder.make(
                tile: t, crs: b?.crs, correction: correction, applyCorrection: applyCorrection, now: now
            ) else { return nil }
            return RoverMark(
                roverNo: t.roverNo,
                latitude: display.rawLatitude, longitude: display.rawLongitude,
                northing: display.displayNorthing, easting: display.displayEasting,
                heading: t.heading, tone: t.tone, colorIndex: colorIndex(t.roverNo),
                solutionText: display.solutionText, accuracyText: display.accuracyText,
                correctionText: display.correctionText, mapCaption: display.mapCaption,
                staleText: display.staleText, healthText: display.healthText,
                silentSeconds: display.silentSeconds, isGray: display.isGray,
                correctionApplied: display.correctionApplied,
                correctionOffsetText: display.correctionOffsetText
            )
        }
    }

    public static func controls(_ points: [ControlPoint], crs: String?) -> [ControlMark] {
        points.map { p in
            let plane = SitePlane.project(latitude: p.latitudeDegrees, longitude: p.longitudeDegrees, crs: crs)
            return ControlMark(
                id: p.id, name: p.name, kind: p.kind,
                latitude: p.latitudeDegrees, longitude: p.longitudeDegrees,
                northing: plane?.northing, easting: plane?.easting
            )
        }
    }
    public static func plan(_ p: PointProgress?, assignment: [String: String], observations: [ObservedMark] = []) -> [PlanMark] {
        let fixes = TowerSketchGeometry.fixes(plan: p?.rows.map(\.point) ?? [], observations: observations)
        return (p?.rows ?? []).map { r in
            let rv = assignment[r.id]
            let fix = fixes[r.id]
            return PlanMark(name: r.point.name, northing: fix?.northing ?? r.point.northing, easting: fix?.easting ?? r.point.easting,
                            shape: r.isDone ? .doneDot : .remainingDiamond, roverNo: rv, colorIndex: rv.map(colorIndex))
        }
    }
}

import Foundation
import SurveyCore

/// 子機のリアルタイム位置の見せ方。生の緯度経度は変えず、補正は別に持つ。
public struct RoverDisplay: Equatable, Sendable {
    public var roverNo: String
    /// ボードが送った緯度経度（補正前）。
    public var rawLatitude: Double
    public var rawLongitude: Double
    /// 生の位置を現場の平面に直した値。系が決まらないときは nil。
    public var rawNorthing: Double?
    public var rawEasting: Double?
    /// 地図に置く平面。補正を掛けないときは raw と同じ。
    public var displayNorthing: Double?
    public var displayEasting: Double?
    public var displayLatitude: Double
    public var displayLongitude: Double
    public var heading: Double?
    public var tone: BoardTone
    public var solutionText: String
    /// 例「1cm」「約18cm」。精度が無ければ「—」。
    public var accuracyText: String
    public var correctionText: String
    public var silentSeconds: Double
    public var isGray: Bool
    public var health: RoverHealth
    /// 灰色・FIX 喪失・通信断のとき「古い位置」。新しい FIX と同じ見た目にしない。
    public var staleText: String?
    public var healthText: String?
    /// 基準点補正のずれ。例「補正 東 +0.05 m 北 −0.02 m」。補正が無ければ nil。
    public var correctionOffsetText: String?
    /// 表示位置に補正を掛けているか。既定は掛けない。
    public var correctionApplied: Bool
    /// 地図の印に添える一行。例「FIX 1cm」「古い位置 · FLOAT 約18cm」。
    public var mapCaption: String
}

public enum RoverDisplayBuilder {
    /// ボードの札から表示用の位置を作る。位置が無ければ nil。
    public static func make(
        tile: RoverTile,
        crs: String?,
        correction: ControlCorrection?,
        applyCorrection: Bool,
        now: Date,
        policy: CorrectionPolicy = .provisional
    ) -> RoverDisplay? {
        guard let lat = tile.latitude, let lon = tile.longitude else { return nil }
        let rawPlane = SitePlane.project(latitude: lat, longitude: lon, crs: crs)
        let position = geodetic(from: tile, latitude: lat, longitude: lon, now: now)
        let offsetText = correction.map { offsetLabel($0) }
        var displayLat = lat
        var displayLon = lon
        var applied = false
        if applyCorrection, let correction, let shifted = correction.workingPosition(from: position, now: now, policy: policy) {
            displayLat = shifted.latitudeDegrees
            displayLon = shifted.longitudeDegrees
            applied = true
        }
        let displayPlane = SitePlane.project(latitude: displayLat, longitude: displayLon, crs: crs)
        let accuracy = accuracyText(tile)
        let stale = staleText(tile)
        let health = healthText(tile)
        var caption = "\(tile.solution.label) \(accuracy)"
        if let stale { caption = "\(stale) · \(caption)" }
        return RoverDisplay(
            roverNo: tile.roverNo,
            rawLatitude: lat, rawLongitude: lon,
            rawNorthing: rawPlane?.northing, rawEasting: rawPlane?.easting,
            displayNorthing: displayPlane?.northing, displayEasting: displayPlane?.easting,
            displayLatitude: displayLat, displayLongitude: displayLon,
            heading: tile.heading, tone: tile.tone, solutionText: tile.solution.label,
            accuracyText: accuracy, correctionText: tile.correctionLabel,
            silentSeconds: tile.silentSeconds, isGray: tile.isGray, health: tile.health,
            staleText: stale, healthText: health,
            correctionOffsetText: offsetText, correctionApplied: applied,
            mapCaption: caption
        )
    }

    /// 本体の `AccuracyFormat` に合わせる。FIX 以外は「約」を付ける。
    public static func accuracyText(_ tile: RoverTile) -> String {
        guard let meters = tile.horizontalAccuracyMeters, meters.isFinite, meters >= 0 else { return "—" }
        return AccuracyFormat.label(meters: meters, approximate: tile.solution != .fix)
    }

    public static func staleText(_ tile: RoverTile) -> String? {
        if tile.health == .commLost { return "古い位置" }
        if tile.health == .fixLost { return "古い位置" }
        if tile.isGray { return "古い位置" }
        return nil
    }

    public static func healthText(_ tile: RoverTile) -> String? {
        switch tile.health {
        case .ok: return tile.isGray ? "灰色" : nil
        case .fixLost: return "FIX 喪失"
        case .commLost: return "通信断"
        }
    }

    public static func offsetLabel(_ correction: ControlCorrection) -> String {
        "補正 東 \(signedMeters(correction.eastMeters)) 北 \(signedMeters(correction.northMeters))"
    }

    /// 司令塔の札から、補正の判定に使う位置を組み立てる。器械の種類は解から置く。
    public static func geodetic(from tile: RoverTile, latitude: Double, longitude: Double, now: Date) -> GeodeticPosition {
        let quality: FixQuality
        let receiver: ReceiverKind
        let stage: PositionStage
        switch tile.solution {
        case .fix:
            quality = .rtkFix; receiver = .rtk; stage = .rtk
        case .float:
            quality = .float; receiver = .rtk; stage = .rtk
        case .standalone:
            quality = .standalone; receiver = .iphoneGPS; stage = .iphone
        case .other:
            quality = .none; receiver = .rtk; stage = .rtk
        }
        return GeodeticPosition(
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            ellipsoidalHeightMeters: nil,
            horizontalAccuracyMeters: tile.horizontalAccuracyMeters ?? -1,
            verticalAccuracyMeters: nil,
            timestamp: now,
            stage: stage,
            fixQuality: quality,
            receiver: receiver,
            correctionAgeSeconds: tile.correctionAgeSeconds,
            correctionSource: tile.correctionSource,
            headingDegrees: tile.heading
        )
    }

    static func signedMeters(_ value: Double) -> String {
        let body = String(format: "%.3f m", abs(value))
        if value > 0 { return "+\(body)" }
        if value < 0 { return "−\(body)" }
        return body
    }
}

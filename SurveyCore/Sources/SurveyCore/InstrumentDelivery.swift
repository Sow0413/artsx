import Foundation

/// 座標簿・測設・書き出しへ、いまの器械設定を一度だけ掛ける。
/// 順番は、平面のローカライズ、アンテナ高、KBM。保存済みの座標簿には掛け直さない。
public struct SiteDeliverySetup: Equatable, Sendable {
    /// ポール高または下レーザー。0 と未設定は引かない。
    public var antennaHeightMeters: Double?
    /// 採用済みの KBM。N = h − H。未採用は nil。
    public var kbmN: Double?
    public var localization: Similarity2D?
    public var zone: Int

    public init(
        antennaHeightMeters: Double? = nil,
        kbmN: Double? = nil,
        localization: Similarity2D? = nil,
        zone: Int = 6
    ) {
        self.antennaHeightMeters = antennaHeightMeters
        self.kbmN = kbmN
        self.localization = localization
        self.zone = zone
    }

    public var antennaDropMeters: Double? {
        guard let antennaHeightMeters, antennaHeightMeters.isFinite, antennaHeightMeters > 0 else { return nil }
        return antennaHeightMeters
    }

    public var acceptedKBM: Double? {
        guard let kbmN, kbmN.isFinite else { return nil }
        return kbmN
    }

    public var isInactive: Bool {
        antennaDropMeters == nil && acceptedKBM == nil && localization == nil
    }

    /// 器械設定から作る。KBM は2回の差が 2cm 以内のときだけ、その平均を使う。
    public static func make(
        instrument: SiteInstrument,
        localization: Similarity2D?,
        zone: Int
    ) -> SiteDeliverySetup {
        let kbm: Double?
        if KBMCorrection.accepted(
            first: instrument.kbmFirstN,
            firstAt: instrument.kbmFirstAt,
            second: instrument.kbmSecondN,
            secondAt: instrument.kbmSecondAt
        ), let first = instrument.kbmFirstN, let second = instrument.kbmSecondN {
            kbm = (first + second) / 2
        } else {
            kbm = nil
        }
        return SiteDeliverySetup(
            antennaHeightMeters: instrument.antennaToGroundMeters,
            kbmN: kbm,
            localization: localization,
            zone: zone
        )
    }
}

public struct DeliveredCoordinate: Equatable, Sendable {
    public var latitudeDegrees: Double
    public var longitudeDegrees: Double
    /// アンテナ高を引いた楕円体高。KBM では書き換えない。
    public var ellipsoidalHeightMeters: Double?
    /// KBM を掛けた標高。KBM が無いときは nil。
    public var orthometricHeightMeters: Double?

    public init(
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        ellipsoidalHeightMeters: Double?,
        orthometricHeightMeters: Double?
    ) {
        self.latitudeDegrees = latitudeDegrees
        self.longitudeDegrees = longitudeDegrees
        self.ellipsoidalHeightMeters = ellipsoidalHeightMeters
        self.orthometricHeightMeters = orthometricHeightMeters
    }
}

public enum InstrumentDelivery {
    /// レーザー操作ボタンは、Android 1.1.9 と同じく画面に出さない。
    public static let showsLaserControlButtons = false

    public static func apply(
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        ellipsoidalHeightMeters: Double?,
        recordedGroundHeightMeters: Double? = nil,
        statureGroundHeightMeters: Double? = nil,
        setup: SiteDeliverySetup?
    ) -> DeliveredCoordinate {
        var latitude = latitudeDegrees
        var longitude = longitudeDegrees
        if let setup, let transform = setup.localization,
           let plane = PlaneRectangular.forward(
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            zone: setup.zone
           ) {
            let moved = transform.apply(PlanarPoint(x: plane.eastingMeters, y: plane.northingMeters))
            if let geo = PlaneRectangular.inverse(
                northingMeters: moved.y,
                eastingMeters: moved.x,
                zone: setup.zone
            ) {
                latitude = geo.latitudeDegrees
                longitude = geo.longitudeDegrees
            }
        }

        let height = groundHeight(
            ellipsoidalHeightMeters: ellipsoidalHeightMeters,
            recordedGroundHeightMeters: recordedGroundHeightMeters,
            statureGroundHeightMeters: statureGroundHeightMeters,
            setup: setup
        )
        let orthometric: Double?
        if let height, let n = setup?.acceptedKBM {
            orthometric = height - n
        } else {
            orthometric = nil
        }
        return DeliveredCoordinate(
            latitudeDegrees: latitude,
            longitudeDegrees: longitude,
            ellipsoidalHeightMeters: height,
            orthometricHeightMeters: orthometric
        )
    }

    public static func apply(_ position: GeodeticPosition, setup: SiteDeliverySetup?) -> GeodeticPosition {
        let delivered = apply(
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            ellipsoidalHeightMeters: position.ellipsoidalHeightMeters,
            setup: setup
        )
        var copy = position
        copy.latitudeDegrees = delivered.latitudeDegrees
        copy.longitudeDegrees = delivered.longitudeDegrees
        copy.ellipsoidalHeightMeters = delivered.ellipsoidalHeightMeters
        return copy
    }

    /// 記録時の地上高があればそれを使う。無ければ、いまのアンテナ高を一度だけ引く。
    /// 身長補正の地盤高がある点は、アンテナ高を重ねない。
    static func groundHeight(
        ellipsoidalHeightMeters: Double?,
        recordedGroundHeightMeters: Double?,
        statureGroundHeightMeters: Double?,
        setup: SiteDeliverySetup?
    ) -> Double? {
        if let statureGroundHeightMeters, statureGroundHeightMeters.isFinite {
            return statureGroundHeightMeters
        }
        if let recordedGroundHeightMeters, recordedGroundHeightMeters.isFinite {
            return recordedGroundHeightMeters
        }
        guard let raw = ellipsoidalHeightMeters, raw.isFinite else { return ellipsoidalHeightMeters }
        guard let drop = setup?.antennaDropMeters else { return raw }
        return raw - drop
    }
}

/// 現場に残すローカライズ。平面直角の東・北。
public struct SiteLocalizationRecord: Codable, Equatable, Sendable {
    public var zone: Int
    public var transform: Similarity2D

    public init(zone: Int, transform: Similarity2D) {
        self.zone = zone
        self.transform = transform
    }
}

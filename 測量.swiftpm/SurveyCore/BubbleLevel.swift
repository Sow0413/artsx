import Foundation

/// 測位と記録の画面の丸い気泡。受信機の pitch / roll だけで動かす。
public enum BubbleLevel {
    /// 真ん中とみなす傾き。1.45 m で約 2.5 cm。
    public static let centeredLimitDegrees = 1.0
    public static let referencePoleMeters = 1.45
    /// 気泡は受信機だけ。携帯のセンサーは使わない。
    public static let usesPhoneSensor = false

    public static func tiltDegrees(pitchDegrees: Double?, rollDegrees: Double?) -> Double? {
        guard let pitchDegrees, let rollDegrees, pitchDegrees.isFinite, rollDegrees.isFinite else { return nil }
        return TiltMath.fromPitchRoll(pitchDegrees: pitchDegrees, rollDegrees: rollDegrees)
    }

    public static func isCentered(pitchDegrees: Double?, rollDegrees: Double?) -> Bool {
        guard let tilt = tiltDegrees(pitchDegrees: pitchDegrees, rollDegrees: rollDegrees) else { return false }
        return tilt <= centeredLimitDegrees
    }

    /// 傾きでアンテナが横へずれる量。センチ。
    public static func offsetCentimeters(tiltDegrees: Double, poleMeters: Double = referencePoleMeters) -> Double {
        poleMeters * tan(tiltDegrees * .pi / 180) * 100
    }

    public struct Sample: Equatable, Sendable {
        public var at: TimeInterval
        public var degrees: Double
        public init(at: TimeInterval, degrees: Double) {
            self.at = at
            self.degrees = degrees
        }
    }

    /// 測った区間の平均と最大。受信機の値が無ければ nil。
    public static func stats(_ samples: [Sample], from start: TimeInterval? = nil) -> (mean: Double, maximum: Double)? {
        let kept = samples.filter { sample in
            sample.degrees.isFinite && (start == nil || sample.at >= start!)
        }
        guard !kept.isEmpty else { return nil }
        let values = kept.map(\.degrees)
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean, values.max() ?? mean)
    }
}

/// 受信機が自分で傾きを直すときは、アプリで重ねない。
public enum TiltCompensation {
    public static func appAppliesCorrection(receiverCompensates: Bool) -> Bool {
        _ = receiverCompensates
        return false
    }

    /// 記録する座標は、傾きでは動かさない。
    public static func correctedHeight(ellipsoidal: Double, tiltDegrees: Double?, receiverCompensates: Bool) -> Double {
        _ = tiltDegrees
        _ = receiverCompensates
        return ellipsoidal
    }
}

/// ポール高とアンテナ高が、測る前に入っているか。
public enum AntennaHeightGuide {
    public static let viDocProvisionalMeters = 0.150
    public static let provisionalLabel = "確認中"

    public enum State: Equatable, Sendable {
        case unset
        case provisional(meters: Double)
        case set(meters: Double)
    }

    /// 機種表のアンテナ高。viDoc は基準が未確認なので入れない。
    public static func catalogMeters(modelID: String) -> Double? {
        _ = modelID
        return nil
    }

    public static func state(
        modelID: String,
        poleMeters: Double?,
        heightConfirmed: Bool,
        catalogMeters: Double? = nil
    ) -> State {
        if modelID == "vidoc", !heightConfirmed {
            return .provisional(meters: viDocProvisionalMeters)
        }
        if let catalogMeters, catalogMeters.isFinite, catalogMeters > 0, !heightConfirmed {
            return .set(meters: catalogMeters)
        }
        guard heightConfirmed, let poleMeters, poleMeters.isFinite, poleMeters > 0 else {
            return .unset
        }
        return .set(meters: poleMeters)
    }

    public static func needsAttention(_ state: State) -> Bool {
        switch state {
        case .set: return false
        case .unset, .provisional: return true
        }
    }
}

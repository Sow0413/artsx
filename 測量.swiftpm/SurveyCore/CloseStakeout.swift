import Foundation

/// 1 m 以内の測設。体の向きを前にする。水平距離の計算は既存の案内のまま。
public enum CloseStakeout {
    public static let enterMeters = 1.0
    public static let exitMeters = 1.5
    /// 円の半径。近い順に描くと、今のずれが収まる輪だけが画面に乗る。
    public static let ringsMeters: [Double] = [0.02, 0.10, 0.50, 1.0]

    /// 1.0 m 未満で入り、1.5 m を超えるまで出ない。
    public static func engage(_ engaged: Bool, distanceMeters: Double) -> Bool {
        guard distanceMeters.isFinite, distanceMeters >= 0 else { return false }
        if engaged { return distanceMeters <= exitMeters }
        return distanceMeters < enterMeters
    }

    /// 動いていれば進行方向。止まっていれば端末の方位。両方無ければ nil（北を前にする）。
    public static func facing(courseDegrees: Double?, headingDegrees: Double?) -> Double? {
        ThreatBearing.facing(courseDegrees: courseDegrees, headingDegrees: headingDegrees)?.degrees
    }

    /// ずれが収まる一番小さい輪。1 m を超える輪は使わない。
    public static func dialMeters(offsetMeters: Double) -> Double {
        let need = max(offsetMeters, 0.02) * 1.25
        if need <= 0.10 { return 0.10 }
        if need <= 0.50 { return 0.50 }
        return 1
    }

    public static func ringLabel(_ meters: Double) -> String {
        if meters >= 1 { return "1m" }
        return "\(Int((meters * 100).rounded()))cm"
    }

    public struct Readout: Equatable, Sendable {
        /// 画面の上。北基準のときは 0。
        public var facingDegrees: Double
        public var northUp: Bool
        public var forwardCentimeters: Int
        public var rightCentimeters: Int
        public var forwardText: String
        public var rightText: String
        public var deltaXText: String
        public var deltaYText: String
        public var deltaZText: String
        public var deltaXCentimeters: Int
        public var deltaYCentimeters: Int

        public init(
            facingDegrees: Double,
            northUp: Bool,
            forwardCentimeters: Int,
            rightCentimeters: Int,
            forwardText: String,
            rightText: String,
            deltaXText: String,
            deltaYText: String,
            deltaZText: String,
            deltaXCentimeters: Int,
            deltaYCentimeters: Int
        ) {
            self.facingDegrees = facingDegrees
            self.northUp = northUp
            self.forwardCentimeters = forwardCentimeters
            self.rightCentimeters = rightCentimeters
            self.forwardText = forwardText
            self.rightText = rightText
            self.deltaXText = deltaXText
            self.deltaYText = deltaYText
            self.deltaZText = deltaZText
            self.deltaXCentimeters = deltaXCentimeters
            self.deltaYCentimeters = deltaYCentimeters
        }

        /// この画面の文言。北基準の札だけが方角の語を持つ。
        public var bodyLines: [String] {
            [forwardText, rightText, deltaXText, deltaYText, deltaZText]
        }
    }

    /// 北・東の差は、既に出ている案内の値をセンチにするだけ。
    public static func readout(
        northMeters: Double,
        eastMeters: Double,
        heightMeters: Double?,
        azimuthDegrees: Double,
        distanceMeters: Double,
        courseDegrees: Double?,
        headingDegrees: Double?
    ) -> Readout? {
        guard northMeters.isFinite, eastMeters.isFinite, azimuthDegrees.isFinite, distanceMeters.isFinite else { return nil }
        let known = facing(courseDegrees: courseDegrees, headingDegrees: headingDegrees)
        let used = known ?? 0
        let body = bodyMeters(northMeters: northMeters, eastMeters: eastMeters, facingDegrees: used)
        let forward = signedCentimeters(body.forward)
        let right = signedCentimeters(body.right)
        let deltaX = signedCentimeters(northMeters)
        let deltaY = signedCentimeters(eastMeters)
        return Readout(
            facingDegrees: used,
            northUp: known == nil,
            forwardCentimeters: forward,
            rightCentimeters: right,
            forwardText: bodyLine(forward, positive: "前", negative: "後ろ"),
            rightText: bodyLine(right, positive: "右", negative: "左"),
            deltaXText: deltaLine("ΔX", deltaX),
            deltaYText: deltaLine("ΔY", deltaY),
            deltaZText: heightLine(heightMeters),
            deltaXCentimeters: deltaX,
            deltaYCentimeters: deltaY
        )
    }

    /// 北・東の差を、今向いている方向の前後左右にする。センチへの丸めは ΔX ΔY と同じ。
    private static func bodyMeters(northMeters: Double, eastMeters: Double, facingDegrees: Double) -> (forward: Double, right: Double) {
        let radians = facingDegrees * .pi / 180
        let north = cos(radians)
        let east = sin(radians)
        return (
            forward: northMeters * north + eastMeters * east,
            right: eastMeters * north - northMeters * east
        )
    }

    private static func bodyLine(_ centimeters: Int, positive: String, negative: String) -> String {
        if centimeters > 0 { return "\(positive)へ \(centimeters) cm" }
        if centimeters < 0 { return "\(negative)へ \(-centimeters) cm" }
        return "\(positive)へ 0 cm"
    }

    private static func deltaLine(_ symbol: String, _ centimeters: Int) -> String {
        if centimeters < 0 { return "\(symbol) −\(-centimeters) cm" }
        return "\(symbol) \(centimeters) cm"
    }

    /// 差は設計から今を引く。案内の高さは今から設計を引いた値なので、符号を返す。
    private static func heightLine(_ meters: Double?) -> String {
        guard let meters, meters.isFinite else { return "ΔZ 高さは未確認" }
        let centimeters = -signedCentimeters(meters)
        if centimeters == 0 { return "ΔZ ±0 cm" }
        if centimeters > 0 { return "ΔZ ＋\(centimeters) cm" }
        return "ΔZ −\(-centimeters) cm"
    }

    private static func signedCentimeters(_ meters: Double) -> Int {
        let centimeters = Int((abs(meters) * 100).rounded())
        return meters >= 0 ? centimeters : -centimeters
    }
}

import Foundation

/// 記録した点の高さを、地面（測った印）の高さにする。受信機が出すのはアンテナの高さなので、そのままでは地面ではない。
/// 順番: ①機器の設定（ポール高 または 下レーザー）で地面に下ろした値 ②身長から見積もった値 ③どちらも無ければアンテナの高さ（そう書く）。
public enum GroundHeight {
    public struct Result: Equatable, Sendable {
        /// 書き出す楕円体高。reference がアンテナの時はアンテナの高さ。
        public var ellipsoidalMeters: Double?
        /// アンテナから地面まで（下ろした量）。下ろしていなければ nil。
        public var antennaToGroundMeters: Double?
        /// 高さの基準。受け手（艦）はこれで地面かアンテナかを見分ける。
        public var reference: String
    }

    public static let antennaReference = "アンテナ（地面に下ろしていない）"

    public static func resolve(antenna: Double?, instrumentGround: Double?, instrumentMethod: String?, statureGround: Double?) -> Result {
        if let ground = instrumentGround, ground.isFinite {
            let method = (instrumentMethod?.isEmpty == false) ? instrumentMethod! : "ポール高"
            return Result(ellipsoidalMeters: ground, antennaToGroundMeters: antenna.map { $0 - ground }, reference: "地面（\(method)）")
        }
        if let ground = statureGround, ground.isFinite {
            return Result(ellipsoidalMeters: ground, antennaToGroundMeters: antenna.map { $0 - ground }, reference: "地面（身長から推定）")
        }
        return Result(ellipsoidalMeters: antenna, antennaToGroundMeters: nil, reference: antennaReference)
    }
}

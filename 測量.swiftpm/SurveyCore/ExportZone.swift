import Foundation

/// 書き出しの系を人に選ばせず決める。
/// 1. 現場パック・図面・座標簿で決まった系（信頼できる系）
/// 2. 無ければ、書き出す点の緯度経度（世界測地系）の重心に一番近い系
/// 3. どちらも無い時だけ、今の設定の系
/// 設定の系と違う系で書く時は、そのことを言葉で返す（黙って直さない）。
public enum ExportZone {
    public struct Decision: Equatable, Sendable {
        public var zone: Int
        public var note: String?
    }

    public static func decide(trusted: Int?, latitudes: [Double], longitudes: [Double], current: Int) -> Decision {
        let fromPoints = PlaneZoneCatalog.centroidZone(latitudes: latitudes, longitudes: longitudes)
        if let trusted, (1...19).contains(trusted) {
            var notes: [String] = []
            if trusted != current {
                notes.append("設定は\(label(current))でしたが、現場の系（\(label(trusted))）で書きました。")
            }
            if let fromPoints, fromPoints != trusted {
                notes.append("点の位置からは\(label(fromPoints))に見えます。県境の近くなら確かめてください。")
            }
            return Decision(zone: trusted, note: notes.isEmpty ? nil : notes.joined())
        }
        if let fromPoints {
            let note = fromPoints == current ? nil : "設定は\(label(current))でしたが、点の位置から\(label(fromPoints))で書きました。"
            return Decision(zone: fromPoints, note: note)
        }
        return Decision(zone: current, note: nil)
    }

    public static func decide(trusted: Int?, entries: [CoordinateBookEntry], current: Int) -> Decision {
        decide(trusted: trusted, latitudes: entries.map(\.latitudeDegrees), longitudes: entries.map(\.longitudeDegrees), current: current)
    }

    static func label(_ zone: Int) -> String {
        let roman = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV", "XVI", "XVII", "XVIII", "XIX"]
        return (1...19).contains(zone) ? "第\(roman[zone])系" : "第\(zone)系"
    }
}

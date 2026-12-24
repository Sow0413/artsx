import Foundation

/// 系が分かれる4都道県で、区域を選ぶと系が決まる表の1行。
/// 出典は平成14年国土交通省告示第9号（最終改正 平成22年国土交通省告示第289号）。
public struct PlaneZoneArea: Equatable, Sendable, Identifiable {
    public var prefecture: String
    /// 告示の言葉。画面にそのまま出す。
    public var label: String
    public var zone: Int
    /// 告示に名前が出る市・町。区域の言葉だけのときは空。
    public var municipalities: [String]

    public var id: String { "\(prefecture)/\(label)" }

    public init(prefecture: String, label: String, zone: Int, municipalities: [String] = []) {
        self.prefecture = prefecture
        self.label = label
        self.zone = zone
        self.municipalities = municipalities
    }
}

/// 経緯度から当てた系の候補。zones が一つなら決まり、二つなら人が選ぶ。
public struct PlaneZoneCandidates: Equatable, Sendable {
    public var prefecture: String
    public var zones: [Int]
    public var areas: [PlaneZoneArea]
    public var note: String

    public var zone: Int? { zones.count == 1 ? zones[0] : nil }
}

/// 北海道・東京都・鹿児島県・沖縄県の適用区域。
/// 告示に無い市町村名は足さない。東京都・鹿児島県・沖縄県は経緯度で区切る。
public enum PlaneZoneAreas {
    public static let sourceURL = "https://www.gsi.go.jp/LAW/heimencho.html"
    public static let sourceTitle = "平成14年国土交通省告示第9号（最終改正 平成22年国土交通省告示第289号）"
    public static let retrievedOn = "2026-12-16"

    private static let hokkaido = "北海道"
    private static let tokyo = "東京都"
    private static let kagoshima = "鹿児島県"
    private static let okinawa = "沖縄県"

    public static let areas: [PlaneZoneArea] = [
        PlaneZoneArea(prefecture: hokkaido, label: "小樽市", zone: 11, municipalities: ["小樽市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "函館市", zone: 11, municipalities: ["函館市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "伊達市", zone: 11, municipalities: ["伊達市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "北斗市", zone: 11, municipalities: ["北斗市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道後志総合振興局の所管区域", zone: 11),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道胆振総合振興局の所管区域のうち豊浦町、壮瞥町及び洞爺湖町", zone: 11, municipalities: ["豊浦町", "壮瞥町", "洞爺湖町"]),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道渡島総合振興局の所管区域", zone: 11),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道檜山振興局の所管区域", zone: 11),
        PlaneZoneArea(prefecture: hokkaido, label: "北見市", zone: 13, municipalities: ["北見市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "帯広市", zone: 13, municipalities: ["帯広市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "釧路市", zone: 13, municipalities: ["釧路市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "網走市", zone: 13, municipalities: ["網走市"]),
        PlaneZoneArea(prefecture: hokkaido, label: "根室市", zone: 13, municipalities: ["根室市"]),
        PlaneZoneArea(
            prefecture: hokkaido,
            label: "北海道オホーツク総合振興局の所管区域のうち美幌町、津別町、斜里町、清里町、小清水町、訓子府町、置戸町、佐呂間町及び大空町",
            zone: 13,
            municipalities: ["美幌町", "津別町", "斜里町", "清里町", "小清水町", "訓子府町", "置戸町", "佐呂間町", "大空町"]
        ),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道十勝総合振興局の所管区域", zone: 13),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道釧路総合振興局の所管区域", zone: 13),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道根室振興局の所管区域", zone: 13),
        PlaneZoneArea(prefecture: hokkaido, label: "北海道（XI系及びXIII系に規定する区域を除く。）", zone: 12),
        PlaneZoneArea(prefecture: tokyo, label: "東京都のうち北緯28度から南であり、かつ東経140度30分から東であり東経143度から西である区域", zone: 14),
        PlaneZoneArea(prefecture: tokyo, label: "東京都のうち北緯28度から南であり、かつ東経140度30分から西である区域", zone: 18),
        PlaneZoneArea(prefecture: tokyo, label: "東京都のうち北緯28度から南であり、かつ東経143度から東である区域", zone: 19),
        PlaneZoneArea(prefecture: tokyo, label: "東京都（XIV系、XVIII系及びXIX系に規定する区域を除く。）", zone: 9),
        PlaneZoneArea(
            prefecture: kagoshima,
            label: "鹿児島県のうち北方北緯32度南方北緯27度西方東経128度18分東方東経130度を境界線とする区域内（奄美群島は東経130度13分までを含む。）にあるすべての島、小島、環礁及び岩礁",
            zone: 1
        ),
        PlaneZoneArea(prefecture: kagoshima, label: "鹿児島県（I系に規定する区域を除く。）", zone: 2),
        PlaneZoneArea(prefecture: okinawa, label: "沖縄県のうち東経126度から東であり、かつ東経130度から西である区域", zone: 15),
        PlaneZoneArea(prefecture: okinawa, label: "沖縄県のうち東経126度から西である区域", zone: 16),
        PlaneZoneArea(prefecture: okinawa, label: "沖縄県のうち東経130度から東である区域", zone: 17),
    ]

    /// 経緯度から系。一つに決まらないとき、北海道、都道府県が分からないときは nil。
    public static func zoneFor(latitude: Double, longitude: Double, prefecture: String, inAmamiIslands: Bool? = nil) -> Int? {
        candidatesFor(latitude: latitude, longitude: longitude, prefecture: prefecture, inAmamiIslands: inAmamiIslands)?.zone
    }

    public static func candidatesFor(
        latitude: Double,
        longitude: Double,
        prefecture: String,
        inAmamiIslands: Bool? = nil
    ) -> PlaneZoneCandidates? {
        guard let record = PlaneZoneCatalog.named(prefecture) else { return nil }
        guard latitude.isFinite, longitude.isFinite else { return nil }
        guard latitude >= -90, latitude <= 90, longitude >= -180, longitude <= 180 else { return nil }
        if record.decidesZone {
            let zone = record.zones[0]
            return PlaneZoneCandidates(
                prefecture: record.name,
                zones: [zone],
                areas: [],
                note: "\(record.name)は\(PlaneZoneLabel.button(zone))です。"
            )
        }
        let zones: [Int]
        var amami = false
        switch record.name {
        case tokyo:
            zones = PlaneZoneNoticeLines.tokyo(latitude: latitude, longitude: longitude)
        case okinawa:
            zones = PlaneZoneNoticeLines.okinawa(longitude: longitude)
        case kagoshima:
            let found = PlaneZoneNoticeLines.kagoshima(latitude: latitude, longitude: longitude, inAmamiIslands: inAmamiIslands)
            zones = found.zones
            amami = found.amami
        default:
            return nil
        }
        let sorted = Array(Set(zones)).sorted()
        let picked = sorted.compactMap { zone in areas.first { $0.prefecture == record.name && $0.zone == zone } }
        let note: String
        if sorted.count == 1, let first = picked.first {
            note = "現在地の経緯度は「\(first.label)」に当たります（\(PlaneZoneLabel.button(sorted[0]))）。"
        } else if amami {
            note = "現在地は東経130度から東経130度13分までです。奄美群島なら第I系、それ以外は第II系です（告示の但し書き）。区域を選んでください。"
        } else {
            note = "現在地の経緯度は区域の境目ちょうどです。\(sorted.map { PlaneZoneLabel.button($0) }.joined(separator: "か"))を選んでください。"
        }
        return PlaneZoneCandidates(prefecture: record.name, zones: sorted, areas: picked, note: note)
    }

    public static func areas(prefecture: String) -> [PlaneZoneArea] {
        guard let name = PlaneZoneCatalog.named(prefecture)?.name else { return [] }
        return areas.filter { $0.prefecture == name }
    }

    public static func zoneForArea(prefecture: String, area: String) -> Int? {
        guard let name = PlaneZoneCatalog.named(prefecture)?.name else { return nil }
        let trimmed = area.trimmingCharacters(in: .whitespacesAndNewlines)
        return areas.first { $0.prefecture == name && ($0.id == trimmed || $0.label == trimmed) }?.zone
    }

    /// 告示に名前が出る市町村だけ答える。系が一つの府県はカタログの系。
    public static func zoneForMunicipality(prefecture: String, municipality: String) -> Int? {
        guard let record = PlaneZoneCatalog.named(prefecture) else { return nil }
        if record.decidesZone { return record.zones[0] }
        let trimmed = municipality.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return areas.first { $0.prefecture == record.name && $0.municipalities.contains(trimmed) }?.zone
    }
}

/// 告示第9号の適用区域のうち、経緯度で区切る所の線。
public enum PlaneZoneNoticeLines {
    static func dm(_ degrees: Int, _ minutes: Int) -> Double { Double(degrees) + Double(minutes) / 60 }

    public static let tokyoSouthOf = dm(28, 0)
    public static let tokyoWest = dm(140, 30)
    public static let tokyoEast = dm(143, 0)
    public static let okinawaWest = dm(126, 0)
    public static let okinawaEast = dm(130, 0)
    public static let kagoshimaNorth = dm(32, 0)
    public static let kagoshimaSouth = dm(27, 0)
    public static let kagoshimaWest = dm(128, 18)
    public static let kagoshimaEast = dm(130, 0)
    public static let kagoshimaAmamiEast = dm(130, 13)

    public static func tokyo(latitude: Double, longitude: Double) -> [Int] {
        if latitude > tokyoSouthOf { return [9] }
        var zones: [Int] = []
        if longitude <= tokyoWest { zones.append(18) }
        if longitude >= tokyoWest && longitude <= tokyoEast { zones.append(14) }
        if longitude >= tokyoEast { zones.append(19) }
        return zones
    }

    public static func okinawa(longitude: Double) -> [Int] {
        var zones: [Int] = []
        if longitude <= okinawaWest { zones.append(16) }
        if longitude >= okinawaWest && longitude <= okinawaEast { zones.append(15) }
        if longitude >= okinawaEast { zones.append(17) }
        return zones
    }

    public static func kagoshima(latitude: Double, longitude: Double, inAmamiIslands: Bool?) -> (zones: [Int], amami: Bool) {
        let east = inAmamiIslands == true ? kagoshimaAmamiEast : kagoshimaEast
        let insideLat = latitude > kagoshimaSouth && latitude < kagoshimaNorth
        let onLat = latitude == kagoshimaSouth || latitude == kagoshimaNorth
        let withinLat = insideLat || onLat
        if inAmamiIslands == nil && withinLat && longitude > kagoshimaEast && longitude <= kagoshimaAmamiEast {
            return ([1, 2], true)
        }
        let insideLon = longitude > kagoshimaWest && longitude < east
        let amamiEdge = inAmamiIslands == true && longitude == kagoshimaAmamiEast
        let onLon = (longitude == kagoshimaWest || longitude == east) && !amamiEdge
        let withinLon = insideLon || onLon || amamiEdge
        if !withinLat || !withinLon { return ([2], false) }
        if onLat || onLon { return ([1, 2], false) }
        return ([1], false)
    }
}

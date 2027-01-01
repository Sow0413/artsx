import XCTest
@testable import SurveyCore

final class PlaneZoneAreaTests: XCTestCase {
    func testHokkaidoNamesInTheNoticeDecideTheZone() {
        for name in ["小樽市", "函館市", "伊達市", "北斗市", "豊浦町", "壮瞥町", "洞爺湖町"] {
            XCTAssertEqual(PlaneZoneAreas.zoneForMunicipality(prefecture: "北海道", municipality: name), 11, name)
        }
        for name in ["北見市", "帯広市", "釧路市", "網走市", "根室市", "美幌町", "津別町", "斜里町", "清里町", "小清水町", "訓子府町", "置戸町", "佐呂間町", "大空町"] {
            XCTAssertEqual(PlaneZoneAreas.zoneForMunicipality(prefecture: "北海道", municipality: name), 13, name)
        }
        XCTAssertNil(PlaneZoneAreas.zoneForMunicipality(prefecture: "北海道", municipality: "札幌市"))
        XCTAssertNil(PlaneZoneAreas.zoneForMunicipality(prefecture: "北海道", municipality: ""))
    }

    func testHokkaidoAreas() {
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道後志総合振興局の所管区域"), 11)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道渡島総合振興局の所管区域"), 11)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道檜山振興局の所管区域"), 11)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道十勝総合振興局の所管区域"), 13)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道釧路総合振興局の所管区域"), 13)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道根室振興局の所管区域"), 13)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道（XI系及びXIII系に規定する区域を除く。）"), 12)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "北海道", area: "北海道/北海道（XI系及びXIII系に規定する区域を除く。）"), 12)
    }

    func testTokyoKagoshimaOkinawaAreas() {
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "東京", area: "東京都（XIV系、XVIII系及びXIX系に規定する区域を除く。）"), 9)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "東京都", area: "東京都のうち北緯28度から南であり、かつ東経140度30分から東であり東経143度から西である区域"), 14)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "東京都", area: "東京都のうち北緯28度から南であり、かつ東経140度30分から西である区域"), 18)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "東京都", area: "東京都のうち北緯28度から南であり、かつ東経143度から東である区域"), 19)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "鹿児島", area: "鹿児島県（I系に規定する区域を除く。）"), 2)
        XCTAssertEqual(PlaneZoneAreas.areas(prefecture: "鹿児島県").first { $0.zone == 1 }.flatMap { PlaneZoneAreas.zoneForArea(prefecture: "鹿児島県", area: $0.label) }, 1)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "沖縄", area: "沖縄県のうち東経126度から東であり、かつ東経130度から西である区域"), 15)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "沖縄県", area: "沖縄県のうち東経126度から西である区域"), 16)
        XCTAssertEqual(PlaneZoneAreas.zoneForArea(prefecture: "沖縄県", area: "沖縄県のうち東経130度から東である区域"), 17)
        XCTAssertNil(PlaneZoneAreas.zoneForMunicipality(prefecture: "東京都", municipality: "新宿区"))
        XCTAssertNil(PlaneZoneAreas.zoneForMunicipality(prefecture: "沖縄県", municipality: "那覇市"))
        XCTAssertNil(PlaneZoneAreas.zoneForArea(prefecture: "東京都", area: "北海道後志総合振興局の所管区域"))
    }

    func testAreasCoverExactlyTheZonesOfEachSplitPrefecture() {
        for name in ["北海道", "東京都", "鹿児島県", "沖縄県"] {
            let record = PlaneZoneCatalog.named(name)!
            XCTAssertEqual(Set(PlaneZoneAreas.areas(prefecture: name).map(\.zone)), Set(record.zones), name)
        }
        XCTAssertEqual(PlaneZoneAreas.areas.count, Set(PlaneZoneAreas.areas.map(\.id)).count)
    }

    func testOtherPrefecturesAreUnchanged() {
        let expected: [String: Int] = [
            "青森県": 10, "岩手県": 10, "宮城県": 10, "秋田県": 10, "山形県": 10,
            "福島県": 9, "茨城県": 9, "栃木県": 9, "群馬県": 9, "埼玉県": 9, "千葉県": 9, "神奈川県": 9,
            "新潟県": 8, "山梨県": 8, "長野県": 8, "静岡県": 8,
            "富山県": 7, "石川県": 7, "岐阜県": 7, "愛知県": 7,
            "福井県": 6, "三重県": 6, "滋賀県": 6, "京都府": 6, "大阪府": 6, "奈良県": 6, "和歌山県": 6,
            "兵庫県": 5, "鳥取県": 5, "岡山県": 5,
            "徳島県": 4, "香川県": 4, "愛媛県": 4, "高知県": 4,
            "島根県": 3, "広島県": 3, "山口県": 3,
            "福岡県": 2, "佐賀県": 2, "熊本県": 2, "大分県": 2, "宮崎県": 2,
            "長崎県": 1,
        ]
        XCTAssertEqual(expected.count, 43)
        for (name, zone) in expected {
            XCTAssertEqual(PlaneZoneCatalog.zones(forPrefecture: name), [zone], name)
            XCTAssertEqual(PlaneZoneAreas.zoneForMunicipality(prefecture: name, municipality: "どこでも"), zone, name)
            XCTAssertTrue(PlaneZoneAreas.areas(prefecture: name).isEmpty, name)
        }
    }

    func testNoticeLinesDecideTokyoOkinawaAndLeaveHokkaidoToTheArea() {
        XCTAssertEqual(PlaneZoneAreas.zoneFor(latitude: 35.68, longitude: 139.69, prefecture: "東京都"), 9)
        XCTAssertEqual(PlaneZoneAreas.zoneFor(latitude: 26.21, longitude: 127.68, prefecture: "沖縄県"), 15)
        XCTAssertNil(PlaneZoneAreas.zoneFor(latitude: 43.06, longitude: 141.35, prefecture: "北海道"))
        XCTAssertEqual(PlaneZoneAreas.candidatesFor(latitude: 27, longitude: 140.5, prefecture: "東京都")?.zones, [14, 18])
    }
}

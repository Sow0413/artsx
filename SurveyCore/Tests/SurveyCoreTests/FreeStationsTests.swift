import XCTest
@testable import SurveyCore

final class FreeStationsTests: XCTestCase {
    func testRequestUsesLatAndLon() throws {
        let data = FreeStations.requestBody(latitude: 35.6812, longitude: 139.7671)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Double])
        XCTAssertEqual(json["lat"], 35.6812)
        XCTAssertEqual(json["lon"], 139.7671)
        XCTAssertNil(json["latitude"])
    }

    func testParsesTheProductionStationList() throws {
        let json = """
        {"stations":[{"network":"善意の基準局（個別）","host":"160.16.134.72","port":80,"tls":false,"mount":"CQ-RTCM3","place":"東京都文京区","login":"掲示板の該当局の欄で確認","terms":"https://rtk.silentsystem.jp/","relay":false,"km":6.0},{"network":"Drogger","host":"ntrip1.bizstation.jp","port":2101,"tls":false,"mount":"3C66B072","place":"東京都","login":"局ごとに確認（多くは不要）","terms":"https://drogger.hatenadiary.jp/entry/ntripCaster","relay":false,"km":10.3}],"max_km":20,"list_date":"2026-12-24","reason":""}
        """
        let reply = try XCTUnwrap(FreeStations.parse(Data(json.utf8)))
        XCTAssertEqual(reply.stations.count, 2)
        XCTAssertEqual(reply.maxKm, 20)
        XCTAssertEqual(reply.listDate, "2026-12-24")
        XCTAssertEqual(reply.stations[0].mount, "CQ-RTCM3")
        XCTAssertEqual(reply.stations[0].km, 6.0)
        XCTAssertFalse(reply.stations[0].loginLooksOptional)
        XCTAssertTrue(reply.stations[1].loginLooksOptional)
        XCTAssertEqual(reply.stations[1].port, 2101)
    }

    func testRejectsAStationWithoutAMount() {
        let json = #"{"stations":[{"host":"example","port":2101}],"reason":"none"}"#
        let reply = FreeStations.parse(Data(json.utf8))
        XCTAssertEqual(reply?.stations.count, 0)
        XCTAssertEqual(reply?.reason, "none")
    }
}

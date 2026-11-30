import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SurveyCore

final class ShipLinkTests: XCTestCase {
    private let base = URL(string: "https://ship.example")!

    /// 艦の口が返す形（値は架空）。
    private let sampleReply = """
    {"ok": true, "saved": "20250101_090000_iPhone.csv", "系": 6, "基準mm": 30.0, "高さ基準mm": 50.0, "点数": 1, "合": 0, "警告": 0,
     "書き出しの系": 9,
     "rows": [{"点名": "T2", "座標簿の点名": null, "解": "FIX", "北": -145000.000, "東": -18000.000, "平面差mm": null, "dN_mm": null,
               "dE_mm": null, "判定": "参照なし", "楕円体高": 140.500, "ジオイド高": 38.2500, "標高": 102.250, "座標簿の標高": null,
               "dH_mm": null, "高さ判定": null, "標高の出し方": "楕円体高−ジオイド高", "注意": ""}]}
    """

    func testObservationRequestCarriesKeyCaseAndBody() throws {
        let body = Data("点名,緯度\nT2,34.6\n".utf8)
        let request = try ShipLink.observationsRequest(base: base, key: " k-123 ", code: "T-001", body: body)
        XCTAssertEqual(request.url?.absoluteString, "https://ship.example/v1/cases/T-001/observations")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k-123")
        XCTAssertEqual(request.httpBody, body)
    }

    func testRawRequestEncodesTheFileName() throws {
        let request = try ShipLink.rawRequest(base: base, key: "k", code: "T-001", filename: "現場 A.ubx", body: Data([0xB5, 0x62]))
        let url = try XCTUnwrap(request.url?.absoluteString)
        XCTAssertTrue(url.hasPrefix("https://ship.example/v1/cases/T-001/raw?name="))
        XCTAssertFalse(url.contains(" "))
        XCTAssertEqual(URLComponents(string: url)?.queryItems?.first?.value, "現場 A.ubx")
    }

    func testQRGivesTheShipAndTheKey() {
        let qr = "https://ship.example/m?home=1#k=abc_DEF-123"
        XCTAssertEqual(ShipLink.base(fromQR: qr), URL(string: "https://ship.example"))
        XCTAssertEqual(ShipLink.key(fromQR: qr), "abc_DEF-123")
        XCTAssertEqual(ShipLink.key(fromQR: "  abc  "), "abc")
        XCTAssertNil(ShipLink.base(fromQR: "http://ship.example/m#k=abc"))
        XCTAssertNil(ShipLink.base(fromQR: "abc"))
        XCTAssertTrue(ShipLink.isShipQR(qr))
        XCTAssertFalse(ShipLink.isShipQR("https://example.com/menu"))
        XCTAssertFalse(ShipLink.isShipQR("https://ship.example/m#k="))
        XCTAssertFalse(ShipLink.isShipQR("WIFI:S:office;T:WPA;P:secret;;"))
    }

    func testCaseCodeMustNotLeaveThePath() {
        XCTAssertTrue(ShipLink.validCode("T-001"))
        XCTAssertFalse(ShipLink.validCode("../etc"))
        XCTAssertFalse(ShipLink.validCode("現場"))
        XCTAssertFalse(ShipLink.validCode("-x"))
        XCTAssertThrowsError(try ShipLink.observationsRequest(base: base, key: "k", code: "a/b", body: Data()))
    }

    func testReplyGivesOrthometricHeightAndZoneWarning() throws {
        let reply = try ShipLink.decodeReply(status: 200, data: Data(sampleReply.utf8))
        XCTAssertEqual(reply.zone, 6)
        XCTAssertEqual(reply.rows.count, 1)
        let row = try XCTUnwrap(reply.rows.first)
        XCTAssertEqual(row.name, "T2")
        XCTAssertEqual(row.orthometricHeight ?? 0, 102.25, accuracy: 1e-9)
        XCTAssertEqual(row.ellipsoidalHeight ?? 0, 140.5, accuracy: 1e-9)
        XCTAssertEqual(row.geoidHeight ?? 0, 38.25, accuracy: 1e-9)
        XCTAssertEqual((row.ellipsoidalHeight ?? 0) - (row.geoidHeight ?? 0), row.orthometricHeight ?? 0, accuracy: 0.001)
        XCTAssertEqual(row.verdict, "参照なし")
        XCTAssertTrue(reply.zoneWarning?.contains("第9系") == true)
    }

    func testRefusalsBecomeWordsForTheField() async {
        let unauthorized = ShipClient(base: base, key: "old") { _ in (401, Data(#"{"ok": false, "error": "鍵が無いか止められている"}"#.utf8)) }
        do {
            _ = try await unauthorized.sendObservations(code: "T-001", csv: Data("x".utf8))
            XCTFail("401 は失敗にする")
        } catch let error as ShipLinkError {
            XCTAssertEqual(error, .unauthorized)
            XCTAssertTrue(error.message.contains("鍵"))
        } catch {
            XCTFail("思わない失敗: \(error)")
        }

        let refused = ShipClient(base: base, key: "k") { _ in (400, Data(#"{"ok": false, "error": "1行目が約束の列でない"}"#.utf8)) }
        do {
            _ = try await refused.sendObservations(code: "T-001", csv: Data("x".utf8))
            XCTFail("400 は失敗にする")
        } catch let error as ShipLinkError {
            XCTAssertEqual(error, .server(status: 400, message: "1行目が約束の列でない"))
        } catch {
            XCTFail("思わない失敗: \(error)")
        }

        let empty = ShipClient(base: base, key: "  ") { _ in XCTFail("鍵が無いのに送った"); return (200, Data()) }
        do {
            _ = try await empty.cases()
            XCTFail("鍵が無ければ送らない")
        } catch let error as ShipLinkError {
            XCTAssertEqual(error, .noKey)
        } catch {
            XCTFail("思わない失敗: \(error)")
        }
    }

    func testCasesAreRead() async throws {
        let client = ShipClient(base: base, key: "k") { request in
            XCTAssertEqual(request.url?.path, "/v1/cases")
            return (200, Data(#"{"ok": true, "cases": [{"code": "T-001", "作成": "2025-01-01 09:00:00", "古い": false}]}"#.utf8))
        }
        let cases = try await client.cases()
        XCTAssertEqual(cases, [ShipCase(code: "T-001", created: "2025-01-01 09:00:00")])
    }

    // MARK: - 書き出しの高さ（地面に下ろす）

    func testPoleOrLaserLowersTheAntennaToTheGround() {
        let pole = GroundHeight.resolve(antenna: 508.611, instrumentGround: 506.811, instrumentMethod: "ポール高", statureGround: 507.2)
        XCTAssertEqual(pole.ellipsoidalMeters ?? 0, 506.811, accuracy: 1e-9)
        XCTAssertEqual(pole.antennaToGroundMeters ?? 0, 1.8, accuracy: 1e-9)
        XCTAssertEqual(pole.reference, "地面（ポール高）")
        let laser = GroundHeight.resolve(antenna: 100.0, instrumentGround: 98.6, instrumentMethod: "下レーザー", statureGround: nil)
        XCTAssertEqual(laser.reference, "地面（下レーザー）")
    }

    func testStatureIsUsedOnlyWithoutPoleOrLaser() {
        let r = GroundHeight.resolve(antenna: 50.0, instrumentGround: nil, instrumentMethod: "ポール高", statureGround: 48.6)
        XCTAssertEqual(r.ellipsoidalMeters ?? 0, 48.6, accuracy: 1e-9)
        XCTAssertEqual(r.reference, "地面（身長から推定）")
    }

    func testAntennaHeightIsSaidOutLoudWhenNothingLowersIt() {
        let r = GroundHeight.resolve(antenna: 508.611, instrumentGround: nil, instrumentMethod: nil, statureGround: nil)
        XCTAssertEqual(r.ellipsoidalMeters ?? 0, 508.611, accuracy: 1e-9)
        XCTAssertNil(r.antennaToGroundMeters)
        XCTAssertEqual(r.reference, GroundHeight.antennaReference)
    }

    func testCSVCarriesAntennaHeightAndReferenceAndReadsThemBack() {
        let entry = CoordinateBookEntry(name: "T2", latitudeDegrees: 34.6851, longitudeDegrees: 135.8048, ellipsoidalHeightMeters: 506.811,
                                        horizontalAccuracyMeters: 0.014, verticalAccuracyMeters: 0.02, satelliteCount: 20, fixDurationSeconds: 10,
                                        recordedAt: Date(timeIntervalSince1970: 1_792_454_400), kind: "観測", source: "観測", solution: .rtkFix,
                                        antennaHeightMeters: 1.8, heightReference: "地面（ポール高）",
                                        tiltMedianDegrees: 0.4, tiltMaxDegrees: 1.25)
        let csv = CoordinateDelivery.csv([entry], zone: 6)
        let lines = csv.split(separator: "\n")
        XCTAssertTrue(lines[0].hasSuffix(",高さ種別,アンテナ高m,高さの基準,傾き中央°,傾き最大°"))
        XCTAssertTrue(lines[1].hasSuffix(",1.800,地面（ポール高）,0.40,1.25"))
        let back = CoordinateExchange.parse(data: Data(csv.utf8), filename: "座標一覧.csv", zone: 6)
        XCTAssertEqual(back.first?.antennaHeightMeters ?? 0, 1.8, accuracy: 1e-9)
        XCTAssertEqual(back.first?.heightReference, "地面（ポール高）")
        XCTAssertEqual(back.first?.tiltMaxDegrees ?? 0, 1.25, accuracy: 1e-9)
    }

    // MARK: - 座標簿（book.sqlite）に新しい項目が残る

    func testBookStoreKeepsHeightReferenceTiltAndOrthometric() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("book-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = CoordinateBookEntry(name: "T2", latitudeDegrees: 34.6851, longitudeDegrees: 135.8048, ellipsoidalHeightMeters: 506.811,
                                        orthometricHeightMeters: 467.416, horizontalAccuracyMeters: 0.014, verticalAccuracyMeters: 0.02,
                                        satelliteCount: 20, fixDurationSeconds: 10, recordedAt: Date(timeIntervalSince1970: 1_792_454_400),
                                        kind: "観測", source: "観測", solution: .rtkFix,
                                        antennaHeightMeters: 1.8, heightReference: "地面（下レーザー）", tiltMedianDegrees: 0.3, tiltMaxDegrees: 0.45)
        try CoordinateBookStore.upsert([entry], projectDirectory: directory)
        let back = try XCTUnwrap(CoordinateBookStore.entries(projectDirectory: directory).first)
        XCTAssertEqual(back.ellipsoidalHeightMeters ?? 0, 506.811, accuracy: 1e-9)
        XCTAssertEqual(back.orthometricHeightMeters ?? 0, 467.416, accuracy: 1e-9)
        XCTAssertEqual(back.antennaHeightMeters ?? 0, 1.8, accuracy: 1e-9)
        XCTAssertEqual(back.heightReference, "地面（下レーザー）")
        XCTAssertEqual(back.tiltMedianDegrees ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(back.tiltMaxDegrees ?? 0, 0.45, accuracy: 1e-9)
        // 同じ表をもう一度開いても（列を足す処理が2回目でも）壊れない
        try CoordinateBookStore.upsert([entry], projectDirectory: directory)
        XCTAssertEqual(CoordinateBookStore.count(projectDirectory: directory), 1)
    }

    // MARK: - 受信機の文（NMEA）

    func testCorruptedSentenceIsDroppedAndMissingGeoidGivesNoEllipsoidalHeight() {
        var parser = NMEAParser()
        XCTAssertNil(parser.consume("$GNGGA,092750.000,3541.0000,N,13945.0000,E,4,12,0.9,40.5,M,36.7,M,2.0,1234*00"), "チェックサムが合わない行を FIX として入れない")
        XCTAssertEqual(parser.consume("$GNGGA,092750.000,3541.0000,N,13945.0000,E,4,12,0.9,40.5,M,36.7,M,2.0,1234*56")?.ellipsoidalHeightMeters ?? 0, 77.2, accuracy: 1e-6)
        XCTAssertNil(parser.consume("$GNGGA,092750.000,3541.0000,N,13945.0000,E,4,12,0.9,40.5,M,,M,2.0,1234*4A")?.ellipsoidalHeightMeters, "ジオイドの欄が空なら楕円体高は出さない")
    }

    func testErrorEstimateIsUsedForOneEpochOnly() {
        var parser = NMEAParser()
        _ = parser.consume("$GNGST,092750.000,0.02,0.01,0.01,0,0.006,0.008,0.015*56")
        XCTAssertEqual(parser.consume("$GNGGA,092751.000,3541.0000,N,13945.0000,E,4,12,0.9,40.5,M,36.7,M,2.0,1234*57")?.horizontalAccuracyMeters ?? 0, 0.01, accuracy: 1e-6)
        XCTAssertEqual(parser.consume("$GNGGA,092752.000,3541.0000,N,13945.0000,E,4,12,0.9,40.5,M,36.7,M,2.0,1234*54")?.horizontalAccuracyMeters ?? 0, 0.009, accuracy: 1e-6, "古い誤差を使い回さない")
    }

    // MARK: - 下レーザーで地面に下ろす

    func testLaserDropIsHousingPlusDistanceAndTiltShortensIt() {
        let instrument = SiteInstrument(antennaMethod: "laser", laserMeters: 1.5)
        let drop = AntennaHeight.lowerLaserHousingMeters + 1.5
        XCTAssertEqual(instrument.antennaToGroundMeters ?? 0, drop, accuracy: 1e-9)
        XCTAssertEqual(instrument.groundMarkMeters(ellipsoidal: 100, tiltDegrees: 0) ?? 0, 100 - drop, accuracy: 1e-9)
        XCTAssertEqual(instrument.groundMarkMeters(ellipsoidal: 100, tiltDegrees: 10) ?? 0, 100 - drop * cos(10 * .pi / 180), accuracy: 1e-9)
        XCTAssertEqual(instrument.groundMarkMeters(ellipsoidal: 100) ?? 0, 100 - drop, accuracy: 1e-9)
    }

    func testLaserWithoutAReadingCannotLowerTheHeight() {
        XCTAssertNil(SiteInstrument(antennaMethod: "laser", laserMeters: nil).groundMarkMeters(ellipsoidal: 100, tiltDegrees: 0))
    }

    func testOnlyTheLaserMethodMeasuresEachRecord() {
        XCTAssertTrue(LaserRecordPlan.measuresEachRecord(antennaMethod: "laser"))
        XCTAssertFalse(LaserRecordPlan.measuresEachRecord(antennaMethod: "pole"))
        XCTAssertGreaterThan(LaserRecordPlan.timeoutSeconds, Double(LaserRecordPlan.measureSeconds) + LaserRecordPlan.lightLeadSeconds)
    }

    // MARK: - 書き出しの系

    /// 第VI系の例（奈良市の中心あたりの公開の位置）。
    private let sixLatitudes = [34.6851, 34.6853, 34.6849]
    private let sixLongitudes = [135.8048, 135.8050, 135.8046]

    func testPackZoneWinsOverTheDefaultNine() {
        let decision = ExportZone.decide(trusted: 6, latitudes: sixLatitudes, longitudes: sixLongitudes, current: 9)
        XCTAssertEqual(decision.zone, 6)
        XCTAssertTrue(decision.note?.contains("第IX系") == true)
        XCTAssertTrue(decision.note?.contains("第VI系") == true)
    }

    func testPointsDecideWhenNoZoneIsTrusted() {
        let decision = ExportZone.decide(trusted: nil, latitudes: sixLatitudes, longitudes: sixLongitudes, current: 9)
        XCTAssertEqual(decision.zone, 6)
        XCTAssertNotNil(decision.note)
    }

    func testNothingToSayWhenEverythingAgrees() {
        XCTAssertEqual(ExportZone.decide(trusted: 6, latitudes: sixLatitudes, longitudes: sixLongitudes, current: 6),
                       ExportZone.Decision(zone: 6, note: nil))
        XCTAssertEqual(ExportZone.decide(trusted: nil, latitudes: [], longitudes: [], current: 7),
                       ExportZone.Decision(zone: 7, note: nil))
    }

    func testTrustedZoneThatDisagreesWithThePointsIsKeptButFlagged() {
        let decision = ExportZone.decide(trusted: 7, latitudes: sixLatitudes, longitudes: sixLongitudes, current: 7)
        XCTAssertEqual(decision.zone, 7)
        XCTAssertTrue(decision.note?.contains("第VI系") == true)
    }
}

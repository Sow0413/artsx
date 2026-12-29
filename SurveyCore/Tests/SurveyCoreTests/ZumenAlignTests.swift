import Foundation
import XCTest
@testable import SurveyCore

final class ZumenAlignTests: XCTestCase {
    func testParsePlacedFrameAndHiddenLayers() {
        let data = Data("""
        {"zumen":{"1":{"sou":[{"na":"0","jotai":"","kazu":4,"yakuwari":"図形"},{"na":"旧線","jotai":"非表示","kazu":2,"yakuwari":"分からない"}],"omosa":{"内訳":{"ハッチングと塗り":[9001,24]}},"kijun_wariai":0.4}},"waku":[{"zumen":1,"na":"平面.dxf","ban":1,"waku":"全体","shurui":"平面図","kiku":null,"riyuu":"","kei":7,"ichi":5,"ima":5,"kakutei":false,"houhou":"図面の座標","tsukatta":4,"saidai_zure_mm":3,"chui":["測地系は人が決めます"]}],"tonari":[]}
        """.utf8)
        let frames = ZumenAlignParse.frames(data)
        XCTAssertEqual(frames?.waku.count, 1)
        XCTAssertEqual(frames?.waku[0].ichi, 5)
        XCTAssertNil(frames?.waku[0].kiku)
        XCTAssertEqual(frames?.zumen["1"]?.hidden.map(\.na), ["旧線"])
        XCTAssertEqual(frames?.zumen["1"]?.left, ["ハッチングと塗り 9001個（24MB）"])
        XCTAssertEqual(ZumenAlignRoute.afterRead(frames?.waku ?? [], fresh: true)?.na, "平面.dxf")
    }

    func testUnplacedSheetGoesToPointsAndDoesNotGuess() {
        let frame = ZumenFrame(zumen: 2, na: "任意.dxf", waku: "全体", shurui: "平面図", kiku: "合わせる", riyuu: "国家座標でも、座標データの点番号でも置けません")
        XCTAssertNil(frame.ichi)
        XCTAssertEqual(frame.reason, ZumenAlignCopy.noPlace)
        XCTAssertEqual(ZumenAlignRoute.afterRead([frame], fresh: true)?.kiku, "合わせる")
        XCTAssertTrue(ZumenAlignRoute.ready([frame]).isEmpty)
    }

    func testConfirmHoldsUntilDatumAndWorldOnly() {
        let frame = ZumenFrame(zumen: 1, na: "平面.dxf", waku: "全体", shurui: "平面図", ichi: 5, houhou: "図面の座標", tsukatta: 4)
        XCTAssertEqual(ZumenAlignRoute.holdReason(frame: frame, datum: nil, reason: ""), "上の「測地系」に答えてください")
        XCTAssertNotNil(ZumenAlignRoute.holdReason(frame: frame, datum: ZumenAlignCopy.oldDatum, reason: ""))
        XCTAssertNotNil(ZumenAlignRoute.holdReason(frame: frame, datum: ZumenAlignCopy.unknownDatum, reason: ""))
        XCTAssertNil(ZumenAlignRoute.holdReason(frame: frame, datum: ZumenAlignCopy.worldDatum, reason: ""))
    }

    func testTwoPointMeasureCannotConfirm() {
        let frame = ZumenFrame(zumen: 1, na: "平面.dxf", waku: "全体", ichi: 9, houhou: ZumenAlignCopy.measured, tsukatta: 2)
        XCTAssertEqual(
            ZumenAlignRoute.holdReason(frame: frame, datum: ZumenAlignCopy.worldDatum, reason: ""),
            "2点だけの位置は、まだ使えません。もう1点測ってください"
        )
    }

    func testTroubleNeedsAWrittenReason() {
        let check = ZumenCheck(terashita: [ZumenEvidence(nani: "座標データ", kekka: "合わない", bun: "点が合いません")])
        let frame = ZumenFrame(zumen: 1, na: "平面.dxf", waku: "全体", kiku: "確かめる", ichi: 5, houhou: "座標データ", kakunin: check)
        XCTAssertEqual(ZumenAlignRoute.holdReason(frame: frame, datum: nil, reason: ""), "合わない物があります。それでも使う時は、訳を書いてください")
        XCTAssertNil(ZumenAlignRoute.holdReason(frame: frame, datum: ZumenAlignCopy.worldDatum, reason: "古い番号が残っているため"))
        XCTAssertTrue(ZumenAlignRoute.ready([frame]).isEmpty)
    }

    func testBatchConfirmOnlyWhenNothingToAsk() {
        let ready = ZumenFrame(zumen: 1, na: "a.dxf", waku: "全体", shurui: "平面図", ichi: 1)
        let ask = ZumenFrame(zumen: 2, na: "b.dxf", waku: "全体", shurui: "平面図", kiku: "確かめる", ichi: 2)
        XCTAssertEqual(ZumenAlignRoute.ready([ready, ask]).map(\.na), ["a.dxf"])
        XCTAssertNil(ZumenAlignRoute.afterRead([ready, ask], fresh: true))
    }

    func testAyamariIsShownAsIs() async {
        let http = FakeZumenHTTP()
        http.replies["POST"] = (403, Data(#"{"ayamari":"図面合わせを使うには、この端末の契約が要ります"}"#.utf8))
        let client = ZumenClient(
            base: "https://example.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "secret"),
            http: http
        )
        let result = await client.align(site: "site-1", town: "愛知県名古屋市中区", includeSurveyor: false)
        guard case let .failure(failure) = result else {
            return XCTFail("合わせが通った")
        }
        XCTAssertEqual(failure.reason, "図面合わせを使うには、この端末の契約が要ります")
        XCTAssertEqual(http.sent.last?.headers["Authorization"], "Device d-1 secret")
        XCTAssertFalse(http.sent.last?.headers["Authorization"]?.contains("Bearer") ?? true)
        XCTAssertEqual(http.sent.last?.headers["Content-Length"], String(http.sent.last?.body?.count ?? -1))
        XCTAssertTrue(http.sent.last?.url.contains("/zumen/v1/genba/site-1/awaseru") ?? false)
    }

    func testLinesStayOffTheMapUntilParsedFromConfirmedCopy() {
        let data = Data(#"{"sen":[[136.9021,35.1156,136.9031,35.1156]],"en":[],"ten":[["T-1",136.9021,35.1156]],"habuita":0}"#.utf8)
        let lines = ZumenAlignParse.lines(data)
        XCTAssertEqual(lines?.sen.count, 1)
        let paths = ZumenAlignDraw.mapPaths(lines!)
        XCTAssertEqual(paths.count, 1)
        XCTAssertEqual(paths[0].coordinates[0].longitudeDegrees, 136.9021)
        XCTAssertEqual(paths[0].coordinates[0].latitudeDegrees, 35.1156)
    }

    func testPackIgnoresUnconfirmedAndKeepsConfirmed() {
        let empty = ZumenAlignParse.pack(Data(#"{"katachi":1,"genba":"g","han":"0","zumen":[]}"#.utf8))
        XCTAssertEqual(empty?.zumen.count, 0)
        let held = ZumenAlignParse.pack(Data(#"{"katachi":1,"genba":"g","han":"1","zumen":[{"ichi":7,"zumen":1,"na":"平面.dxf","ban":1,"waku":"全体","kei":7}]}"#.utf8))
        XCTAssertEqual(held?.zumen.map(\.ichi), [7])
        let same = ZumenAlignParse.pack(Data(#"{"kawari_nashi":true,"han":"1"}"#.utf8))
        XCTAssertEqual(same?.kawariNashi, true)
    }

    func testTownsAndCheckAndVerdict() {
        let towns = ZumenAlignParse.towns(Data(#"{"愛知県":["名古屋市中区"],"沖縄県":["那覇市"]}"#.utf8))
        XCTAssertEqual(towns?["愛知県"], ["名古屋市中区"])
        let check = ZumenAlignParse.checkReply(Data(#"{"kakunin":{"matome":"まとめの文","terashita":[{"nani":"座標データ","kekka":"合った","oita":true,"bun":"4点のうち4点が合いました"}],"mada":["測地系は人が決めます"],"sokuru":[{"ten":"T-1","X":1,"Y":2}],"shirase":[]},"genchi":[]}"#.utf8))
        XCTAssertEqual(check?.0.matome, "まとめの文")
        XCTAssertEqual(check?.0.sokuru.first?.ten, "T-1")
        let verdict = ZumenAlignParse.verdict(Data(#"{"hantei":"合った","bun":"ずれは小さいです","zure_mm":[12],"idou_m":0.01}"#.utf8))
        XCTAssertEqual(verdict?.bun, "ずれは小さいです")
    }

    func testDraftRoundTripKeepsTown() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-align-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("現場A", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try ZumenAlignStore.saveDraft(ZumenAlignDraft(shichouson: "愛知県名古屋市中区"), projectName: "現場A", at: root)
        XCTAssertEqual(ZumenAlignStore.loadDraft(projectName: "現場A", at: root).shichouson, "愛知県名古屋市中区")
        try ZumenAlignStore.savePack(Data(#"{"katachi":1,"genba":"g","han":"1","zumen":[{"ichi":7,"zumen":1,"na":"平面.dxf","kei":7}]}"#.utf8), projectName: "現場A", at: root)
        try ZumenAlignStore.saveLines(Data(#"{"sen":[[136.9,35.1,136.91,35.1]],"en":[],"ten":[],"habuita":0}"#.utf8), ichi: 7, projectName: "現場A", at: root)
        XCTAssertEqual(ZumenAlignStore.overlayPaths(projectName: "現場A", at: root).count, 1)
    }
}

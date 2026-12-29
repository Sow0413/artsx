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

    func testPlaceTransformRoundTripAndRealAimShape() {
        let place = ZumenPlace(
            ichi: 3,
            zumen: 1,
            na: "平面.dxf",
            kei: 7,
            a: [0.3, -0.7],
            b: [-12_345.6, 78_901.2],
            uragaeshi: true
        )
        let ground = place.ground(x: 3, y: 4)
        XCTAssertNotNil(ground)
        let drawing = place.drawing(east: ground!.x, north: ground!.y)
        XCTAssertEqual(drawing?.x ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(drawing?.y ?? 0, 4, accuracy: 1e-9)
        let flipped = place.ground(x: 3, y: 4)
        let plain = ZumenPlace(ichi: 3, zumen: 1, na: "平面.dxf", kei: 7, a: [0.3, -0.7], b: [-12_345.6, 78_901.2], uragaeshi: false)
        XCTAssertNotEqual(flipped?.y ?? 0, plain.ground(x: 3, y: 4)?.y ?? 0)

        let aim = ZumenAlignParse.aims([["ten": "T-1", "X": 20.0, "Y": 10.0, "zu": [3.0, 4.0]]]).first
        XCTAssertEqual(aim?.drawingX, 3)
        XCTAssertEqual(aim?.drawingY, 4)
        XCTAssertEqual(aim?.north, 20)
        XCTAssertEqual(aim?.east, 10)

        let check = ZumenAlignParse.check(["matome": "まとめ", "yokeru": [[1.0, 2.0]], "sokuru": []])
        XCTAssertEqual(check.yokeru, [[1, 2]])
        let verdict = ZumenAlignParse.verdict(["bun": "ずれ", "idou_m": [0.01, -0.02]])
        XCTAssertEqual(verdict?.idouM, [0.01, -0.02])

        let pack = ZumenAlignParse.pack(Data(#"{"katachi":1,"genba":"g","han":"2","zumen":[{"ichi":7,"zumen":1,"na":"平面.dxf","kei":7,"a":[1,0],"b":[10,20],"uragaeshi":false}]}"#.utf8))
        XCTAssertEqual(pack?.zumen.first?.hasTransform, true)
        XCTAssertEqual(pack?.zumen.first?.ground(x: 2, y: 3)?.x, 12)

        let pair = ZumenFieldCheck.pair(place: pack!.zumen[0], east: 12, north: 23, measuredEast: 12, measuredNorth: 23)
        XCTAssertEqual(pair, [2, 3, 12, 23])
        XCTAssertEqual(ZumenFieldCheck.compare(place: pack!.zumen[0], kumi: [pair!])?.hantei, "合った")
    }

    func testGroundSpaceTapKeepsGroundPointAndPairReturnsDrawingCoordinates() throws {
        let place = ZumenPlace(
            ichi: 7,
            zumen: 1,
            na: "置いた図面.dxf",
            kei: 7,
            a: [0.3, -0.7],
            b: [-12_345.6, 78_901.2],
            uragaeshi: false
        )
        let drawing = PlanarPoint(x: 12, y: -8)
        let vertex = try XCTUnwrap(place.ground(x: drawing.x, y: drawing.y))
        let dxf = """
        0
        SECTION
        2
        ENTITIES
        0
        LINE
        8
        0
        10
        \(vertex.x)
        20
        \(vertex.y)
        11
        \(vertex.x + 10)
        21
        \(vertex.y)
        0
        ENDSEC
        0
        EOF
        """
        let sheet = try DXFParser.parse(Data(dxf.utf8))
        let hit = try XCTUnwrap(ZumenAlignSnap.hit(in: sheet, at: PlanarPoint(x: vertex.x + 0.01, y: vertex.y - 0.01), tolerance: 0.05))
        let target = ZumenFieldTarget.ground(fromHit: hit)
        let mark = ZumenFieldTarget.highlight(east: target.east, north: target.north)
        XCTAssertEqual(target.east, vertex.x, accuracy: 1e-9)
        XCTAssertEqual(target.north, vertex.y, accuracy: 1e-9)
        XCTAssertEqual(mark.x, target.east, accuracy: 1e-9)
        XCTAssertEqual(mark.y, target.north, accuracy: 1e-9)
        XCTAssertNotEqual(hit.x, drawing.x, accuracy: 1e-6)
        let pair = try XCTUnwrap(ZumenFieldCheck.pair(
            place: place,
            east: target.east,
            north: target.north,
            measuredEast: target.east,
            measuredNorth: target.north
        ))
        XCTAssertEqual(pair[0], drawing.x, accuracy: 1e-8)
        XCTAssertEqual(pair[1], drawing.y, accuracy: 1e-8)
        XCTAssertEqual(pair[2], target.east, accuracy: 1e-9)
        XCTAssertEqual(pair[3], target.north, accuracy: 1e-9)
    }

    func testLinesStayOffTheMapUntilParsedFromConfirmedCopy() {
        let data = Data(#"{"sen":[[136.9021,35.1156,136.9031,35.1156]],"en":[],"ten":[["T-1",136.9021,35.1156]],"habuita":0}"#.utf8)
        let lines = ZumenAlignParse.lines(data)
        XCTAssertEqual(lines?.sen.count, 1)
        let paths = ZumenAlignDraw.mapPaths(lines!)
        XCTAssertEqual(paths.count, 3)
        XCTAssertEqual(paths[0].coordinates[0].longitudeDegrees, 136.9021)
        XCTAssertEqual(paths[0].coordinates[0].latitudeDegrees, 35.1156)
        let pointsOnly = ZumenAlignParse.lines(Data(#"{"sen":[],"en":[],"ten":[["T-1",136.9021,35.1156]],"habuita":0}"#.utf8))
        XCTAssertEqual(ZumenAlignDraw.mapPaths(pointsOnly!).count, 2)
        XCTAssertGreaterThan(ZumenAlignDraw.document(lines!).entities.first?.color.red ?? 0, 0.9)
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
        XCTAssertEqual(check?.0.sokuru.first?.north, 1)
        XCTAssertEqual(check?.0.sokuru.first?.east, 2)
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

    func testProductionRequestAndResponseFieldNames() async {
        let http = FakeZumenHTTP()
        http.replies["GET https://example.test/zumen/v1/shichouson"] = (200, Data(#"{"愛知県":["名古屋市中区"]}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/chikai?ido=35.1&keido=136.9"] = (200, Data(#"["愛知県名古屋市中区"]"#.utf8))
        http.replies["POST https://example.test/zumen/v1/genba/site-1/awaseru"] = (200, Data(#"{"zumen":{"1":{"na":"平面.dxf","sou":[],"kakure":[],"omosa":{},"kijun_wariai":1,"wakaranai":[]}},"waku":[{"zumen":1,"na":"平面.dxf","ban":1,"waku":"全体","shurui":"平面図","kiku":null,"riyuu":"","kei":7,"ichi":5,"ima":4,"kakutei":false,"houhou":"図面の座標","tsukatta":4,"saidai_zure_mm":3,"mikomi_zure_m":0.01,"chui":[],"hani":[[136.9,35.1]]}],"tonari":[]}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/genba/site-1/sen?ichi=5"] = (200, Data(#"{"sen":[[136.9,35.1,136.91,35.1]],"en":[[136.9,35.1,2]],"ten":[["T-1",136.9,35.1]],"habuita":0}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/genba/site-1/zu?zumen=1&waku=%E5%85%A8%E4%BD%93"] = (200, Data(#"{"sen":[[0,0,10,0]],"en":[],"ten":[["T-1",0,0]],"habuita":0}"#.utf8))
        http.replies["POST https://example.test/zumen/v1/genba/site-1/genchi"] = (200, Data(#"{"ichi":9,"ima":null,"zure_mm":[1,2,3],"hazure":[],"mikomi_zure_m":0.01,"chui":[]}"#.utf8))
        http.replies["POST https://example.test/zumen/v1/genba/site-1/kakutei"] = (200, Data(#"{"ima":7}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/genba/site-1/kakunin?ichi=7"] = (200, Data(#"{"kakunin":{"matome":"まとめ","terashita":[{"nani":"座標データ","kekka":"合った","bun":"合った","oita":true}],"mada":["測地系"],"sokuru":[{"ten":"T-1","X":10,"Y":20}],"shirase":[]},"genchi":[]}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/genba/site-1/sokuru?ichi=7&ido=35.1&keido=136.9"] = (200, Data(#"{"hankei":300,"sokuru":[{"ten":"T-1","X":10,"Y":20}]}"#.utf8))
        http.replies["POST https://example.test/zumen/v1/genba/site-1/tashikameru"] = (200, Data(#"{"hantei":"合った","bun":"ずれは小さいです","zure_mm":[8],"idou_m":0.01}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/genba/site-1/ichi"] = (200, Data(#"{"katachi":1,"genba":"site-1","han":"1","zumen":[{"ichi":7,"zumen":1,"na":"平面.dxf","ban":1,"waku":"全体","kei":7,"hani":[]}]}"#.utf8))
        http.replies["GET https://example.test/zumen/v1/genba/site-1/oita?ichi=7"] = (200, Data("0\nEOF\n".utf8))

        let client = ZumenClient(
            base: "https://example.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "secret", surveyorToken: "sv-1"),
            http: http
        )

        let towns = await client.towns(includeSurveyor: true)
        XCTAssertEqual((try? towns.get())?["愛知県"], ["名古屋市中区"])
        let near = await client.nearTowns(latitude: 35.1, longitude: 136.9, includeSurveyor: true)
        XCTAssertEqual(near, ["愛知県名古屋市中区"])

        let aligned = await client.align(site: "site-1", town: "愛知県名古屋市中区", includeSurveyor: true)
        XCTAssertEqual(try? aligned.get().waku.first?.ima, 4)
        let alignBody = json(http.sent.last?.body)
        XCTAssertEqual(alignBody?["shichouson"] as? String, "愛知県名古屋市中区")

        let lines = await client.lines(site: "site-1", ichi: 5, layers: [], includeSurveyor: true)
        XCTAssertEqual(try? lines.get().0.ten.first?.name, "T-1")
        XCTAssertEqual(try? lines.get().0.ten.first?.x, 136.9)
        XCTAssertEqual(try? lines.get().0.ten.first?.y, 35.1)

        let sheet = await client.sheet(site: "site-1", zumen: 1, waku: "全体", includeSurveyor: true)
        XCTAssertEqual(try? sheet.get().sen.count, 1)

        let fit = await client.measured(site: "site-1", zumen: 1, waku: "全体", kei: 7, pairs: [[0, 0, 10, 20]], includeSurveyor: true)
        XCTAssertEqual(try? fit.get().ichi, 9)
        let genchi = json(http.sent.last?.body)
        XCTAssertEqual(genchi?["zumen"] as? Int, 1)
        XCTAssertEqual(genchi?["waku"] as? String, "全体")
        XCTAssertEqual(genchi?["kei"] as? Int, 7)
        XCTAssertEqual((genchi?["kumi"] as? [[Double]])?.first, [0, 0, 10, 20])

        let confirmed = await client.confirm(site: "site-1", ichi: 5, seen: 4, datum: ZumenAlignCopy.worldDatum, layers: ["旧線"], reason: "", includeSurveyor: true)
        XCTAssertEqual(try? confirmed.get(), 7)
        let kakutei = json(http.sent.last?.body)
        XCTAssertEqual(kakutei?["ichi"] as? Int, 5)
        XCTAssertEqual(kakutei?["mita"] as? Int, 4)
        XCTAssertEqual(kakutei?["sokuchi"] as? String, "世界測地系")
        XCTAssertEqual(kakutei?["riyuu"] as? String, "")
        XCTAssertEqual(kakutei?["sou"] as? [String], ["旧線"])

        let check = await client.check(site: "site-1", ichi: 7, includeSurveyor: true)
        XCTAssertEqual(try? check.get().0.matome, "まとめ")
        XCTAssertEqual(try? check.get().0.sokuru.first?.north, 10)
        XCTAssertEqual(try? check.get().0.sokuru.first?.east, 20)

        let aims = await client.aims(site: "site-1", ichi: 7, latitude: 35.1, longitude: 136.9, includeSurveyor: true)
        XCTAssertEqual(aims.first?.ten, "T-1")

        let verdict = await client.tried(site: "site-1", ichi: 7, pairs: [[0, 0, 10, 20]], includeSurveyor: true)
        XCTAssertEqual(try? verdict.get().bun, "ずれは小さいです")
        let trial = json(http.sent.last?.body)
        XCTAssertEqual(trial?["ichi"] as? Int, 7)
        XCTAssertNotNil(trial?["kumi"])

        let pack = await client.pack(site: "site-1", held: nil, includeSurveyor: true)
        XCTAssertEqual(try? pack.get().zumen.first?.ichi, 7)

        let copy = await client.placedCopy(site: "site-1", ichi: 7, includeSurveyor: true)
        XCTAssertEqual(try? copy.get(), Data("0\nEOF\n".utf8))
        XCTAssertTrue(http.sent.contains { $0.url.hasSuffix("/oita?ichi=7") })
        XCTAssertFalse(http.sent.contains { $0.url.contains("kouho=1") && $0.url.contains("/oita?") && !$0.url.contains("ichi=5") })

        XCTAssertTrue(http.sent.allSatisfy { $0.headers["Authorization"] == "Device d-1 secret" })
        XCTAssertTrue(http.sent.contains { $0.headers["X-Arts-Surveyor"] == "sv-1" })
        XCTAssertTrue(http.sent.filter { $0.method == "POST" }.allSatisfy { $0.headers["Content-Length"] == String($0.body?.count ?? -1) })
    }

    private func json(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

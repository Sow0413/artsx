import Foundation
import XCTest
@testable import SurveyCore

final class FakeZumenHTTP: ZumenHTTP, @unchecked Sendable {
    struct Sent {
        var method: String
        var url: String
        var headers: [String: String]
        var body: Data?
    }

    var sent: [Sent] = []
    var offline = false
    var replies: [String: (Int, Data)] = [:]

    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        if offline { throw URLError(.notConnectedToInternet) }
        sent.append(Sent(method: method, url: url, headers: headers, body: body))
        if let reply = replies["\(method) \(url)"] { return reply }
        if let reply = replies[method] { return reply }
        return (404, Data(#"{"ayamari":"その口はありません"}"#.utf8))
    }
}

final class ZumenSendTests: XCTestCase {
    func testConfirmCountsDrawingsAndOneCoordinate() {
        let files = [
            ZumenFile(name: "平面.dxf", kind: .drawing, byteCount: 1_200_000),
            ZumenFile(name: "縦断.sfc", kind: .drawing, byteCount: 800_000),
            ZumenFile(name: "点.sima", kind: .coordinate, byteCount: 40_000),
        ]
        let plan = ZumenPlanBuilder.plan(files: files)
        XCTAssertEqual(plan.drawingCount, 2)
        XCTAssertEqual(plan.coordinateCount, 1)
        XCTAssertEqual(plan.confirmText, "図面 2枚、座標 1件（合わせて 1.9MB）をサーバーへ送ります。")
        XCTAssertFalse(plan.needsCoordinateChoice)
    }

    func testMultipleCoordinatesNeedAChoice() {
        let files = [
            ZumenFile(name: "a.csv", kind: .coordinate, byteCount: 10),
            ZumenFile(name: "b.sima", kind: .coordinate, byteCount: 20),
        ]
        let open = ZumenPlanBuilder.plan(files: files)
        XCTAssertTrue(open.needsCoordinateChoice)
        XCTAssertEqual(open.coordinateCount, 0)
        let chosen = ZumenPlanBuilder.plan(files: files, chosenCoordinateName: "b.sima")
        XCTAssertFalse(chosen.needsCoordinateChoice)
        XCTAssertEqual(chosen.coordinateCount, 1)
        XCTAssertEqual(chosen.chosenCoordinate?.name, "b.sima")
        XCTAssertEqual(chosen.sendItems.map(\.name), ["b.sima"])
    }

    func testSizeLimitsBlockOversizedFiles() {
        let files = [
            ZumenFile(name: "重い.dxf", kind: .drawing, byteCount: ZumenLimits.drawingBytes + 1),
            ZumenFile(name: "軽い.dxf", kind: .drawing, byteCount: 100),
            ZumenFile(name: "重い.csv", kind: .coordinate, byteCount: ZumenLimits.coordinateBytes + 1),
        ]
        let plan = ZumenPlanBuilder.plan(files: files)
        XCTAssertEqual(plan.drawings.map(\.name), ["軽い.dxf"])
        XCTAssertTrue(plan.coordinates.isEmpty)
        XCTAssertEqual(plan.blocked.map(\.name).sorted(), ["重い.csv", "重い.dxf"])
        XCTAssertTrue(plan.blocked.contains { $0.reason.contains("50MB") })
        XCTAssertTrue(plan.blocked.contains { $0.reason.contains("10MB") })
    }

    func testSiteDrawingCapIsSixty() {
        let files = (1...61).map { ZumenFile(name: String(format: "図%02d.dxf", $0), kind: .drawing, byteCount: 10) }
        let plan = ZumenPlanBuilder.plan(files: files)
        XCTAssertEqual(plan.drawings.count, 60)
        XCTAssertEqual(plan.blocked.count, 1)
        XCTAssertTrue(plan.blocked[0].reason.contains("60枚"))
    }

    func testBusinessSiteKeepsSharedNumber() {
        XCTAssertEqual(
            ZumenSite.number(businessSiteID: "S-0123456789ab", deviceSiteID: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"),
            "S-0123456789ab"
        )
        XCTAssertEqual(
            ZumenSite.number(businessSiteID: nil, deviceSiteID: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"),
            "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        )
        XCTAssertEqual(
            ZumenSite.number(businessSiteID: "PREVIEW", deviceSiteID: "site_1"),
            "site_1"
        )
        XCTAssertTrue(ZumenSite.isShared("S-0123456789ab"))
        XCTAssertFalse(ZumenSite.isShared("site_1"))
    }

    func testDecideUsesSharedSiteOnlyForCommanderWithSite() {
        let commander = ZumenMe(mode: "commander", siteID: "S-0123456789ab")
        XCTAssertEqual(
            ZumenSite.decide(me: .success(commander), surveyorToken: "sv-1", deviceSiteID: "device-1"),
            .send(site: "S-0123456789ab", includeSurveyor: true)
        )
        let left = ZumenMe(mode: "solo", siteID: nil)
        XCTAssertEqual(
            ZumenSite.decide(me: .success(left), surveyorToken: "sv-1", deviceSiteID: "device-1"),
            .send(site: "device-1", includeSurveyor: false)
        )
        XCTAssertEqual(
            ZumenSite.decide(
                me: .success(left),
                surveyorToken: nil,
                deviceSiteID: "device-1",
                sharedSiteConnected: true
            ),
            .stop(reason: ZumenCopy.sharedSiteStandalone, offline: false)
        )
        XCTAssertEqual(
            ZumenSite.decide(
                me: .success(left),
                surveyorToken: nil,
                deviceSiteID: "device-1",
                sharedSiteConnected: true,
                allowDeviceOnly: true
            ),
            .send(site: "device-1", includeSurveyor: false)
        )
        XCTAssertEqual(
            ZumenSite.decide(
                me: .success(commander),
                surveyorToken: "sv-1",
                deviceSiteID: "device-1",
                sharedSiteConnected: true,
                allowDeviceOnly: true
            ),
            .send(site: "device-1", includeSurveyor: false)
        )
        let commanderWithoutSite = ZumenMe(mode: "commander", siteID: nil)
        XCTAssertEqual(
            ZumenSite.decide(me: .success(commanderWithoutSite), surveyorToken: "sv-1", deviceSiteID: "device-1"),
            .send(site: "device-1", includeSurveyor: false)
        )
    }

    func testDecideStopsWhenMeFailsExceptOffline() {
        let denied = ZumenFailure(name: "", reason: "この現場には入れません")
        XCTAssertEqual(
            ZumenSite.decide(me: .failure(denied), surveyorToken: "sv-1", deviceSiteID: "device-1"),
            .stop(reason: "この現場には入れません", offline: false)
        )
        let offline = ZumenFailure(name: "", reason: ZumenCopy.offline)
        XCTAssertEqual(
            ZumenSite.decide(me: .failure(offline), surveyorToken: nil, deviceSiteID: "device-1"),
            .stop(reason: ZumenCopy.offline, offline: true)
        )
    }

    func testDecideDoesNotFallBackWhenCommanderHasNoSurveyor() {
        let commander = ZumenMe(mode: "commander", siteID: "S-0123456789ab")
        XCTAssertEqual(
            ZumenSite.decide(me: .success(commander), surveyorToken: nil, deviceSiteID: "device-1"),
            .stop(reason: ZumenCopy.missingSurveyor, offline: false)
        )
        XCTAssertEqual(
            ZumenSite.decide(me: .success(commander), surveyorToken: "  ", deviceSiteID: "device-1"),
            .stop(reason: ZumenCopy.missingSurveyor, offline: false)
        )
        XCTAssertEqual(
            ZumenSite.decide(
                me: .success(commander),
                surveyorToken: nil,
                deviceSiteID: "device-1",
                sharedSiteConnected: true,
                allowDeviceOnly: true
            ),
            .stop(reason: ZumenCopy.missingSurveyor, offline: false)
        )
    }

    func testDecideTreatsChildAsChild() {
        let child = ZumenMe(mode: "child", siteID: "S-0123456789ab")
        XCTAssertEqual(
            ZumenSite.decide(me: .success(child), surveyorToken: nil, deviceSiteID: "device-1"),
            .child
        )
        XCTAssertEqual(
            ZumenSite.decide(
                me: .success(child),
                surveyorToken: "sv-1",
                deviceSiteID: "device-1",
                sharedSiteConnected: true,
                allowDeviceOnly: true
            ),
            .child
        )
    }

    func testAyamariIsShownAsReturned() {
        let body = Data(#"{"ayamari":"座標データです。「座標データを足す」から上げてください"}"#.utf8)
        XCTAssertEqual(
            ZumenReply.ayamari(code: 400, body: body),
            "座標データです。「座標データを足す」から上げてください"
        )
        XCTAssertNil(ZumenReply.ayamari(code: 200, body: Data(#"{"zumen":1}"#.utf8)))
        XCTAssertEqual(ZumenReply.ayamari(code: 502, body: Data("<html>bad gateway</html>".utf8)), ZumenCopy.unreadableReply)
        XCTAssertEqual(ZumenReply.coordinatePoints(from: Data(#"{"ten":12,"takasa_ari":3}"#.utf8)), 12)
    }

    func testPutUsesDeviceKeyAndZumenPath() async throws {
        let http = FakeZumenHTTP()
        let site = "S-0123456789ab"
        let name = "平面図.dxf"
        let encoded = name.addingPercentEncoding(withAllowedCharacters: {
            var set = CharacterSet.urlQueryAllowed
            set.remove(charactersIn: "&=?+")
            return set
        }())!
        let url = "https://srv.test/zumen/v1/genba/\(site)/zumen?na=\(encoded)"
        http.replies["PUT \(url)"] = (200, Data(#"{"zumen":1,"atarashii_ban":true}"#.utf8))
        let client = ZumenClient(
            base: "https://srv.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "tok", surveyorToken: "sv-1"),
            http: http
        )
        let file = ZumenFile(name: name, kind: .drawing, byteCount: 4)
        let result = await client.put(site: site, file: file, data: Data("DXF\n".utf8), includeSurveyor: true)
        guard case .success = result else { return XCTFail("送れなかった") }
        let sent = try XCTUnwrap(http.sent.first)
        XCTAssertEqual(sent.headers["Authorization"], "Device d-1 tok")
        XCTAssertEqual(sent.headers["X-Arts-Surveyor"], "sv-1")
        XCTAssertEqual(sent.headers["Content-Length"], "4")
        XCTAssertEqual(sent.body, Data("DXF\n".utf8))
        XCTAssertTrue(sent.url.contains("/zumen/v1/genba/\(site)/zumen?na="))
        XCTAssertFalse(sent.url.contains("/field/"))
        XCTAssertFalse(sent.url.contains("/v1/sites"))
    }

    func testStandalonePutOmitsSurveyor() async throws {
        let http = FakeZumenHTTP()
        http.replies["PUT"] = (200, Data(#"{"ten":3}"#.utf8))
        let client = ZumenClient(
            base: "https://srv.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "tok", surveyorToken: "sv-1"),
            http: http
        )
        let file = ZumenFile(name: "点.csv", kind: .coordinate, byteCount: 3)
        _ = await client.put(site: "local-1", file: file, data: Data("a,b".utf8), includeSurveyor: false)
        let sent = try XCTUnwrap(http.sent.first)
        XCTAssertEqual(sent.headers["Authorization"], "Device d-1 tok")
        XCTAssertNil(sent.headers["X-Arts-Surveyor"])
        XCTAssertTrue(sent.url.contains("/zahyo?na="))
    }

    func testSenderShowsAyamariAndKeepsGoing() async {
        let http = FakeZumenHTTP()
        http.replies["PUT"] = (400, Data(#"{"ayamari":"ファイルが空です"}"#.utf8))
        let client = ZumenClient(
            base: "https://srv.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "tok"),
            http: http
        )
        let items = [
            ZumenFile(name: "a.dxf", kind: .drawing, byteCount: 1),
            ZumenFile(name: "b.dxf", kind: .drawing, byteCount: 1),
        ]
        let outcome = await ZumenSender.send(
            items: items,
            site: "local-1",
            client: client,
            includeSurveyor: false,
            read: { _ in Data("x".utf8) }
        )
        XCTAssertEqual(outcome.failures.count, 2)
        XCTAssertEqual(outcome.failures[0].reason, "ファイルが空です")
        XCTAssertEqual(outcome.partialText, "2枚は送れませんでした。")
        XCTAssertFalse(outcome.offline)
    }

    func testOfflineStopsWithoutRetryQueue() async {
        let http = FakeZumenHTTP()
        http.offline = true
        let client = ZumenClient(
            base: "https://srv.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "tok"),
            http: http
        )
        let items = [ZumenFile(name: "a.dxf", kind: .drawing, byteCount: 1)]
        let outcome = await ZumenSender.send(
            items: items,
            site: "local-1",
            client: client,
            includeSurveyor: false,
            read: { _ in Data("x".utf8) }
        )
        XCTAssertTrue(outcome.offline)
        XCTAssertEqual(ZumenCopy.offline, "電波がありません。つながってから、もう一度押してください。")
        XCTAssertEqual(outcome.remaining.map(\.name), ["a.dxf"])
    }

    func testCollectReadsProjectFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "送信試験", at: root)
        let directory = try ProjectStore.projectDirectory(project.name, at: root)
        try Data("DXF".utf8).write(to: directory.appendingPathComponent("設計/平面.dxf"))
        try Data("PDF".utf8).write(to: directory.appendingPathComponent("下敷き/案内.pdf"))
        try Data("png".utf8).write(to: directory.appendingPathComponent("下敷き/写真.png"))
        try ZumenSiteFiles.saveCoordinateOriginal(
            data: Data("A01,1,T1,0,0,0".utf8),
            fileName: "点.sima",
            projectName: project.name,
            at: root
        )
        let files = ZumenSiteFiles.collect(projectName: project.name, at: root)
        XCTAssertEqual(Set(files.map(\.name)), ["平面.dxf", "案内.pdf", "点.sima"])
        XCTAssertEqual(files.filter { $0.kind == .drawing }.count, 2)
        XCTAssertEqual(files.filter { $0.kind == .coordinate }.count, 1)
    }

    func testGetAndPutZahyoAreDistinct() async throws {
        let http = FakeZumenHTTP()
        let putURL = "https://srv.test/zumen/v1/genba/local-1/zahyo?na=points.csv"
        let getURL = "https://srv.test/zumen/v1/genba/local-1/zahyo?kara=0&kazu=5000"
        http.replies["PUT \(putURL)"] = (200, Data(#"{"ten":2,"takasa_ari":0,"takasa_shurui":"不明","chui":["途中で切れた"]}"#.utf8))
        http.replies["GET \(getURL)"] = (200, Data(#"{"na":"points.csv","sha256":"abc","kazu":2,"takasa_shurui":"不明","kei":null,"chui":[],"kara":0,"tsugi":null,"ten":[{"na":"T1","x":10,"y":20,"z":null}]}"#.utf8))
        let client = ZumenClient(
            base: "https://srv.test",
            identity: ZumenIdentity(deviceId: "d-1", token: "tok"),
            http: http
        )
        let file = ZumenFile(name: "points.csv", kind: .coordinate, byteCount: 3)
        let put = await client.put(site: "local-1", file: file, data: Data("a,b".utf8), includeSurveyor: false)
        guard case let .success(putBody) = put else { return XCTFail("PUT が失敗") }
        XCTAssertEqual(ZumenReply.coordinatePoints(from: putBody), 2)
        XCTAssertEqual(ZumenReply.notes(from: putBody), ["途中で切れた"])
        let got = await client.getCoordinates(site: "local-1", start: 0, count: 5000, includeSurveyor: false)
        guard case let .success(pair) = got else { return XCTFail("GET が失敗") }
        XCTAssertEqual(pair.0, 200)
        XCTAssertEqual(http.sent.map(\.method), ["PUT", "GET"])
        XCTAssertTrue(http.sent[1].url.contains("kara=0"))
        XCTAssertFalse(http.sent[1].url.contains("na="))
    }

    func testFetchPagesUntilNextIsNull() async {
        let http = FakeZumenHTTP()
        let sha = "aa"
        http.replies["GET https://srv.test/zumen/v1/genba/local-1/zahyo?kara=0&kazu=5000"] = (200, Data("""
        {"na":"点.csv","sha256":"\(sha)","kazu":2,"takasa_shurui":"標高","kei":8,"chui":["注意"],"kara":0,"tsugi":1,"ten":[{"na":"T1","x":1,"y":2,"z":3}]}
        """.utf8))
        http.replies["GET https://srv.test/zumen/v1/genba/local-1/zahyo?kara=1&kazu=5000"] = (200, Data("""
        {"na":"点.csv","sha256":"\(sha)","kazu":2,"takasa_shurui":"標高","kei":8,"chui":["注意"],"kara":1,"tsugi":null,"ten":[{"na":"T2","x":4,"y":5,"z":null}]}
        """.utf8))
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let outcome = await ZumenCoordinateFetch.fetchAll(site: "local-1", client: client, includeSurveyor: false, uploadedSHA256: sha)
        guard case let .list(list) = outcome else { return XCTFail("一覧が取れなかった") }
        XCTAssertEqual(list.points.map(\.name), ["T1", "T2"])
        XCTAssertEqual(list.points[0].northingMeters, 1)
        XCTAssertEqual(list.points[0].eastingMeters, 2)
        XCTAssertEqual(list.points[0].heightMeters, 3)
        XCTAssertNil(list.points[1].heightMeters)
        XCTAssertEqual(list.zone, 8)
        XCTAssertEqual(list.heightKind, "標高")
        XCTAssertEqual(list.notes, ["注意"])
    }

    func testFetchRestartsWhenHashChanges() async {
        let http = ChangingHashHTTP()
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let outcome = await ZumenCoordinateFetch.fetchAll(site: "local-1", client: client, includeSurveyor: false, uploadedSHA256: "bb")
        guard case let .list(list) = outcome else { return XCTFail("取り直しのあと一覧が無い") }
        XCTAssertEqual(list.sha256, "bb")
        XCTAssertEqual(list.points.map(\.name), ["N1"])
        XCTAssertGreaterThanOrEqual(http.starts.filter { $0 == 0 }.count, 2)
    }

    func testFetchRejectsHashThatDoesNotMatchUpload() async {
        let http = FakeZumenHTTP()
        http.replies["GET https://srv.test/zumen/v1/genba/local-1/zahyo?kara=0&kazu=5000"] = (200, Data(#"{"na":"点.csv","sha256":"ffff","kazu":1,"takasa_shurui":"不明","kei":null,"chui":[],"kara":0,"tsugi":null,"ten":[{"na":"T1","x":1,"y":2,"z":null}]}"#.utf8))
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let outcome = await ZumenCoordinateFetch.fetchAll(site: "local-1", client: client, includeSurveyor: false, uploadedSHA256: "abcd")
        guard case let .failed(failure) = outcome else { return XCTFail("違う sha256 を通した") }
        XCTAssertEqual(failure.reason, ZumenCopy.hashMismatch)
    }

    func testFetchStopsWhenNextDoesNotAdvance() async {
        let http = FakeZumenHTTP()
        http.replies["GET https://srv.test/zumen/v1/genba/local-1/zahyo?kara=0&kazu=5000"] = (200, Data(#"{"na":"点.csv","sha256":"aa","kazu":1,"takasa_shurui":"不明","kei":null,"chui":[],"kara":0,"tsugi":0,"ten":[{"na":"T1","x":1,"y":2,"z":null}]}"#.utf8))
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let outcome = await ZumenCoordinateFetch.fetchAll(site: "local-1", client: client, includeSurveyor: false, uploadedSHA256: "aa")
        guard case let .failed(failure) = outcome else { return XCTFail("進まない tsugi で止まらなかった") }
        XCTAssertEqual(failure.reason, ZumenCopy.unreadableReply)
        XCTAssertEqual(http.sent.count, 1)
    }

    func testFetchTreatsMissingEndpointAsUnavailable() async {
        let http = FakeZumenHTTP()
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let outcome = await ZumenCoordinateFetch.fetchAll(site: "local-1", client: client, includeSurveyor: false, uploadedSHA256: "aa")
        XCTAssertEqual(outcome, .unavailable)
    }

    func testBookCSVKeepsNorthEastAndOmitsUnknownHeight() {
        let list = ZumenReturnedList(
            name: "点.csv",
            sha256: "aa",
            count: 2,
            heightKind: "不明",
            zone: nil,
            notes: [],
            points: [
                ZumenReturnedPoint(name: "T1", northingMeters: 11, eastingMeters: 22, heightMeters: 33),
                ZumenReturnedPoint(name: "T2", northingMeters: 44, eastingMeters: 55, heightMeters: nil),
            ]
        )
        let text = String(data: list.bookCSV(), encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("点名,北,東,標高,楕円体高"))
        XCTAssertTrue(text.contains("T1,11.0,22.0,,"))
        XCTAssertFalse(text.contains("33"))
        XCTAssertFalse(text.contains("ポール高適用"))
        let parsed = CoordinateExchange.parse(data: list.bookCSV(), filename: "点.csv", zone: 8)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertNil(parsed[0].ellipsoidalHeightMeters)
        XCTAssertNil(parsed[0].orthometricHeightMeters)
        XCTAssertNil(parsed[0].poleHeightApplied)
        let plane = PlaneRectangular.forward(latitudeDegrees: parsed[0].latitudeDegrees, longitudeDegrees: parsed[0].longitudeDegrees, zone: 8)
        XCTAssertEqual(plane?.northingMeters ?? 0, 11, accuracy: 0.02)
        XCTAssertEqual(plane?.eastingMeters ?? 0, 22, accuracy: 0.02)
    }

    func testReturnedPointsKeepCommaNamesAndSkipExisting() throws {
        let list = ZumenReturnedList(
            name: "点.sima",
            sha256: "aa",
            count: 2,
            heightKind: "楕円体高",
            zone: 8,
            notes: [],
            points: [
                ZumenReturnedPoint(name: "A01,北", northingMeters: 11, eastingMeters: 22, heightMeters: 5),
                ZumenReturnedPoint(name: "T2", northingMeters: 44, eastingMeters: 55, heightMeters: nil),
            ]
        )
        let entries = list.bookEntries(zone: 8, recordedAt: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(entries.map(\.name), ["A01,北", "T2"])
        XCTAssertEqual(entries[0].ellipsoidalHeightMeters, 5)
        XCTAssertNil(entries[0].poleHeightApplied)
        let plane = PlaneRectangular.forward(latitudeDegrees: entries[0].latitudeDegrees, longitudeDegrees: entries[0].longitudeDegrees, zone: 8)
        XCTAssertEqual(plane?.northingMeters ?? 0, 11, accuracy: 0.02)
        XCTAssertEqual(plane?.eastingMeters ?? 0, 22, accuracy: 0.02)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-book-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "受け取り", at: root)
        let measured = CoordinateBookEntry(
            name: "T2",
            latitudeDegrees: 35,
            longitudeDegrees: 136,
            ellipsoidalHeightMeters: 40,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: 0.03,
            satelliteCount: 12,
            fixDurationSeconds: 8,
            recordedAt: Date(timeIntervalSince1970: 10),
            kind: "観測",
            source: "rtk",
            solution: .rtkFix,
            receiverLabel: "受信機",
            name2: "2号機",
            poleHeightApplied: true
        )
        try ProjectStore.saveCoordinates([measured], projectName: project.name, at: root)
        let prepared = ZumenBookImport.prepare(entries: entries, existing: [measured])
        XCTAssertEqual(prepared.added.map(\.name), ["A01,北", "T2"])
        XCTAssertTrue(prepared.skippedNames.isEmpty)
        try ProjectStore.saveCoordinates(prepared.added, projectName: project.name, at: root)
        let book = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        let kept = try XCTUnwrap(book.first { $0.name == "T2" && $0.source == "rtk" })
        XCTAssertEqual(book.filter { $0.name == "T2" }.count, 2)
        XCTAssertEqual(kept.horizontalAccuracyMeters, 0.02, accuracy: 1e-9)
        XCTAssertEqual(kept.satelliteCount, 12)
        XCTAssertEqual(kept.receiverLabel, "受信機")
        XCTAssertEqual(kept.name2, "2号機")
        XCTAssertEqual(kept.poleHeightApplied, true)
        XCTAssertEqual(kept.ellipsoidalHeightMeters, 40)
        let again = ZumenBookImport.prepare(entries: entries, existing: book)
        XCTAssertTrue(again.added.isEmpty)
        XCTAssertEqual(again.skippedNames, ["A01,北", "T2"])
        let directory = try ProjectStore.projectDirectory(project.name, at: root)
        let original = directory.appendingPathComponent("座標簿/点.sima")
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
    }

    func testOrthometricHeightSurvivesBookSaveWithoutMixingEllipsoidal() throws {
        let parsed = CoordinateExchange.parse(
            data: Data("点名,北,東,標高\nT1,0,0,12.5\n".utf8),
            filename: "点.csv",
            zone: 8
        )
        XCTAssertEqual(parsed.first?.orthometricHeightMeters ?? 0, 12.5, accuracy: 1e-9)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-h-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "標高", at: root)
        try ProjectStore.saveCoordinates(parsed, projectName: project.name, at: root)
        let restored = ProjectStore.coordinateBookEntries(projectName: project.name, at: root)
        XCTAssertEqual(restored.first?.orthometricHeightMeters ?? 0, 12.5, accuracy: 1e-9)
        XCTAssertNil(restored.first?.ellipsoidalHeightMeters)
        let returned = ZumenReturnedList(
            name: "点.csv",
            sha256: "aa",
            count: 1,
            heightKind: "標高",
            zone: 8,
            notes: [],
            points: [ZumenReturnedPoint(name: "T9", northingMeters: 0, eastingMeters: 0, heightMeters: 8.25)]
        )
        let imported = returned.bookEntries(zone: 8)
        XCTAssertEqual(imported.first?.orthometricHeightMeters ?? 0, 8.25, accuracy: 1e-9)
        XCTAssertNil(imported.first?.ellipsoidalHeightMeters)
    }

    func testGeneratedCoordinateFileRefreshesAndLeavesUserFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-gen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "自動", at: root)
        let first = CoordinateBookEntry(
            name: "T1",
            latitudeDegrees: 35.1,
            longitudeDegrees: 136.9,
            ellipsoidalHeightMeters: 1,
            horizontalAccuracyMeters: 0,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date()
        )
        XCTAssertTrue(try ZumenSiteFiles.refreshGeneratedCoordinates(points: [first], zone: 8, projectName: project.name, at: root))
        let directory = try ProjectStore.projectDirectory(project.name, at: root)
        let generated = directory.appendingPathComponent("座標簿/座標一覧.csv")
        let firstText = try String(contentsOf: generated, encoding: .utf8)
        XCTAssertTrue(firstText.contains("T1"))
        let second = CoordinateBookEntry(
            name: "T9",
            latitudeDegrees: 35.2,
            longitudeDegrees: 136.9,
            ellipsoidalHeightMeters: 2,
            horizontalAccuracyMeters: 0,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date()
        )
        XCTAssertTrue(try ZumenSiteFiles.refreshGeneratedCoordinates(points: [second], zone: 8, projectName: project.name, at: root))
        let secondText = try String(contentsOf: generated, encoding: .utf8)
        XCTAssertTrue(secondText.contains("T9"))
        XCTAssertFalse(secondText.contains("T1"))

        let userRoot = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-user-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: userRoot) }
        let userProject = try ProjectStore.create(name: "利用者", at: userRoot)
        try ZumenSiteFiles.saveCoordinateOriginal(
            data: Data("利用者が入れた".utf8),
            fileName: "座標一覧.csv",
            projectName: userProject.name,
            at: userRoot
        )
        XCTAssertFalse(try ZumenSiteFiles.refreshGeneratedCoordinates(points: [first], zone: 8, projectName: userProject.name, at: userRoot))
        let userDirectory = try ProjectStore.projectDirectory(userProject.name, at: userRoot)
        let kept = try String(contentsOf: userDirectory.appendingPathComponent("座標簿/座標一覧.csv"), encoding: .utf8)
        XCTAssertEqual(kept, "利用者が入れた")

        try ZumenSiteFiles.saveCoordinateOriginal(
            data: Data("利用者が上書き".utf8),
            fileName: "座標一覧.csv",
            projectName: project.name,
            at: root
        )
        XCTAssertFalse(ZumenSiteFiles.isGeneratedCoordinate(fileName: "座標一覧.csv", projectName: project.name, at: root))
        XCTAssertFalse(try ZumenSiteFiles.refreshGeneratedCoordinates(points: [second], zone: 8, projectName: project.name, at: root))
        let overwritten = try String(contentsOf: generated, encoding: .utf8)
        XCTAssertEqual(overwritten, "利用者が上書き")
    }

    func testDrawingSendMemoryOnlyKeepsExplicitDeviceOnlyForSameSharedSite() throws {
        XCTAssertEqual(
            ZumenDrawingSendMemory.afterSend(
                sentDrawings: true,
                succeeded: true,
                explicitDeviceOnly: false,
                sharedSiteID: nil
            ),
            .clear
        )
        XCTAssertEqual(
            ZumenDrawingSendMemory.afterSend(
                sentDrawings: true,
                succeeded: true,
                explicitDeviceOnly: true,
                sharedSiteID: "S-0123456789ab"
            ),
            .deviceOnly(sharedSiteID: "S-0123456789ab")
        )
        XCTAssertEqual(
            ZumenDrawingSendMemory.afterSend(
                sentDrawings: false,
                succeeded: true,
                explicitDeviceOnly: true,
                sharedSiteID: "S-0123456789ab"
            ),
            .unchanged
        )
        XCTAssertTrue(
            ZumenDrawingSendMemory.allowDeviceOnly(
                rememberedSharedSiteID: "S-0123456789ab",
                currentSharedSiteID: "S-0123456789ab"
            )
        )
        XCTAssertFalse(
            ZumenDrawingSendMemory.allowDeviceOnly(
                rememberedSharedSiteID: "S-0123456789ab",
                currentSharedSiteID: "S-ffffffffffff"
            )
        )
        XCTAssertFalse(
            ZumenDrawingSendMemory.allowDeviceOnly(
                rememberedSharedSiteID: "S-0123456789ab",
                currentSharedSiteID: nil
            )
        )
        XCTAssertFalse(
            ZumenDrawingSendMemory.allowDeviceOnly(
                rememberedSharedSiteID: nil,
                currentSharedSiteID: "S-0123456789ab"
            )
        )

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zumen-dest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "置き場", at: root)
        XCTAssertNil(ZumenSentStore.loadDeviceOnlySharedSite(projectName: project.name, at: root))
        try ZumenSentStore.saveDeviceOnly(sharedSiteID: "S-0123456789ab", projectName: project.name, at: root)
        XCTAssertEqual(ZumenSentStore.loadDeviceOnlySharedSite(projectName: project.name, at: root), "S-0123456789ab")
        try ZumenSentStore.clearDeviceOnly(projectName: project.name, at: root)
        XCTAssertNil(ZumenSentStore.loadDeviceOnlySharedSite(projectName: project.name, at: root))
    }

    func testConfirmReturnsWhenPreviewWasDeviceOnlyButSendIsShared() {
        XCTAssertTrue(
            ZumenSite.shouldRedisplaySharedConfirm(
                previewShared: false,
                allowDeviceOnly: false,
                resolvedSite: "S-0123456789ab"
            )
        )
        XCTAssertFalse(
            ZumenSite.shouldRedisplaySharedConfirm(
                previewShared: true,
                allowDeviceOnly: false,
                resolvedSite: "S-0123456789ab"
            )
        )
        XCTAssertFalse(
            ZumenSite.shouldRedisplaySharedConfirm(
                previewShared: false,
                allowDeviceOnly: true,
                resolvedSite: "device-1"
            )
        )
        XCTAssertFalse(
            ZumenSite.shouldRedisplaySharedConfirm(
                previewShared: false,
                allowDeviceOnly: false,
                resolvedSite: "device-1"
            )
        )
    }

    func testFetchRejectsCountThatDoesNotMatchKazu() async {
        let http = FakeZumenHTTP()
        http.replies["GET https://srv.test/zumen/v1/genba/local-1/zahyo?kara=0&kazu=5000"] = (200, Data(#"{"na":"点.csv","sha256":"aa","kazu":2,"takasa_shurui":"不明","kei":null,"chui":[],"kara":0,"tsugi":null,"ten":[{"na":"T1","x":1,"y":2,"z":null}]}"#.utf8))
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let outcome = await ZumenCoordinateFetch.fetchAll(site: "local-1", client: client, includeSurveyor: false, uploadedSHA256: "aa")
        guard case let .failed(failure) = outcome else { return XCTFail("点数の食い違いを通した") }
        XCTAssertEqual(failure.reason, ZumenCopy.countMismatch)
    }

    func testZoneGateReportsBothZones() {
        XCTAssertEqual(
            ZumenZoneGate.conflict(returned: 9, site: 8, siteChosen: true),
            "返った系は 9系、現場の系は 8系です。取り込みません。"
        )
        XCTAssertNil(ZumenZoneGate.conflict(returned: 8, site: 8, siteChosen: true))
        XCTAssertNil(ZumenZoneGate.conflict(returned: 9, site: 8, siteChosen: false))
    }

    func testEmptyReturnedListIsRejectedByCount() {
        let list = ZumenReturnedList(name: "点.csv", sha256: "aa", count: 0, heightKind: "不明", zone: 8, notes: [], points: [])
        XCTAssertTrue(list.points.isEmpty)
        XCTAssertEqual(ZumenCopy.emptyReturnedList, "返ってきた座標が0点です。取り込みません。")
    }

    func testSenderRecordsUploadHashAndNotes() async {
        let http = FakeZumenHTTP()
        http.replies["PUT"] = (200, Data(#"{"ten":2,"chui":["途中で切れた SFC"]}"#.utf8))
        let client = ZumenClient(base: "https://srv.test", identity: ZumenIdentity(deviceId: "d-1", token: "tok"), http: http)
        let data = Data("点名,北,東\nT1,0,0\n".utf8)
        let outcome = await ZumenSender.send(
            items: [ZumenFile(name: "点.csv", kind: .coordinate, byteCount: data.count)],
            site: "local-1",
            client: client,
            includeSurveyor: false,
            read: { _ in data }
        )
        XCTAssertEqual(outcome.uploadNotes, ["途中で切れた SFC"])
        XCTAssertEqual(outcome.uploadedCoordinateSHA256, ZumenDigest.sha256Hex(data))
        XCTAssertEqual(outcome.uploadedCoordinateName, "点.csv")
    }
}

/// 1回目の続きで sha256 が変わり、取り直すと新しい一覧になる。
final class ChangingHashHTTP: ZumenHTTP, @unchecked Sendable {
    var starts: [Int] = []
    private var firstWalk = true

    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        let start = url.contains("kara=1") ? 1 : 0
        starts.append(start)
        if firstWalk && start == 0 {
            return (200, Data(#"{"na":"点.csv","sha256":"aa","kazu":2,"takasa_shurui":"不明","kei":null,"chui":[],"kara":0,"tsugi":1,"ten":[{"na":"T1","x":1,"y":2,"z":null}]}"#.utf8))
        }
        if firstWalk && start == 1 {
            firstWalk = false
            return (200, Data(#"{"na":"点.csv","sha256":"bb","kazu":1,"takasa_shurui":"不明","kei":null,"chui":[],"kara":1,"tsugi":null,"ten":[{"na":"T2","x":3,"y":4,"z":null}]}"#.utf8))
        }
        return (200, Data(#"{"na":"点.csv","sha256":"bb","kazu":1,"takasa_shurui":"不明","kei":null,"chui":[],"kara":0,"tsugi":null,"ten":[{"na":"N1","x":9,"y":8,"z":null}]}"#.utf8))
    }
}

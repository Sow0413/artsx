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
}

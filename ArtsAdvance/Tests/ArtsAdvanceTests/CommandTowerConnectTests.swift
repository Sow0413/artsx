import XCTest
import Foundation
@testable import ArtsAdvance

@MainActor
final class CommandTowerConnectTests: XCTestCase {
    func testFieldURLUsesBuiltInPath() {
        XCTAssertEqual(CommandTowerConnect.fieldBaseURL("https://example.invalid")?.absoluteString, "https://example.invalid/field")
        XCTAssertEqual(CommandTowerConnect.fieldBaseURL("https://example.invalid/")?.absoluteString, "https://example.invalid/field")
        XCTAssertEqual(CommandTowerConnect.fieldBaseURL("https://example.invalid/field")?.absoluteString, "https://example.invalid/field")
        XCTAssertNil(CommandTowerConnect.fieldBaseURL("not-a-url"))
    }

    func testConfigKeepsDeviceIdentity() {
        let url = URL(string: "https://example.invalid/field")!
        let config = CommandTowerConnect.config(baseURL: url, deviceID: "ipad-own", token: { "device-secret" })
        XCTAssertEqual(config.deviceID, "ipad-own")
        XCTAssertNotEqual(config.deviceID, "command-tower")
        XCTAssertEqual(config.token(), "device-secret")
        XCTAssertEqual(config.baseURL, url)
    }

    func testAuthInvalidClearsOnlyWhenKnown() {
        XCTAssertTrue(CommandTowerConnect.isAuthInvalid(GatewayError.unauthorized))
        XCTAssertTrue(CommandTowerConnect.isAuthInvalid(GatewayError.forbidden("commander_only")))
        XCTAssertTrue(CommandTowerConnect.isAuthInvalid(GatewayError.forbidden("not_surveyor")))
        XCTAssertFalse(CommandTowerConnect.isAuthInvalid(GatewayError.transport("offline")))
        XCTAssertFalse(CommandTowerConnect.isAuthInvalid(GatewayError.upstreamDown))
        XCTAssertFalse(CommandTowerConnect.isAuthInvalid(GatewayError.forbidden("not_member")))
        XCTAssertFalse(CommandTowerConnect.isAuthInvalid(GatewayError.rateLimited))
        XCTAssertTrue(CommandTowerConnect.isTransport(GatewayError.transport("offline")))
        XCTAssertFalse(CommandTowerConnect.isTransport(GatewayError.unauthorized))
    }

    func testMeParseAndResume() {
        let commander = CommandTowerMe.parse(["mode": "commander", "site_id": "S-9", "site_no": "123456"])
        XCTAssertEqual(CommandTowerResumeCheck.decide(hadToken: true, me: commander), .open(siteID: "S-9"))

        let empty = CommandTowerMe.parse(["mode": "commander", "site_id": NSNull()])
        XCTAssertEqual(CommandTowerResumeCheck.decide(hadToken: true, me: empty), .noSite)

        let standalone = CommandTowerMe.parse(["mode": "standalone"])
        XCTAssertEqual(CommandTowerResumeCheck.decide(hadToken: true, me: standalone), .needLogin)
        XCTAssertEqual(CommandTowerResumeCheck.decide(hadToken: false, me: standalone), .needLogin)

        XCTAssertEqual(CommandTowerResumeCheck.decide(hadToken: true, error: GatewayError.unauthorized), .needLogin)
        if case .retry = CommandTowerResumeCheck.decide(hadToken: true, error: GatewayError.transport("offline")) {
        } else {
            XCTFail("通信失敗では再ログインにしない")
        }
    }

    func testLoginThenMeOpensSite() async throws {
        StubServer.set { method, path, body in
            switch (method, path) {
            case ("POST", "/v1/login/qr"):
                XCTAssertEqual(body?["mode"] as? String, "surveyor")
                return (200, ["qr": "login:v1:" + String(repeating: "a", count: 32) + ":" + String(repeating: "B", count: 24), "qid": "q-live"])
            case ("GET", "/v1/login/qr/q-live"):
                return (200, ["status": "approved", "surveyor_token": "sv-live", "expires_in": 28800])
            case ("GET", "/v1/me"):
                return (200, ["mode": "commander", "site_id": "S-1", "site_no": "123456", "kind": "ipad"])
            default:
                return (404, ["error": "no_route"])
            }
        }
        let commander = StubServer.commander(surveyor: nil)
        XCTAssertEqual(commander.client.config.deviceID, "iA")
        let started = try await commander.startSurveyorLogin()
        XCTAssertTrue(LoginPayload.isValid(started.qr))
        let approved = try await commander.pollSurveyorLogin(qid: started.qid)
        XCTAssertTrue(approved)
        XCTAssertEqual(commander.client.surveyorToken, "sv-live")
        let me = CommandTowerMe.parse(try await commander.me())
        XCTAssertEqual(CommandTowerResumeCheck.decide(hadToken: true, me: me), .open(siteID: "S-1"))
        XCTAssertFalse(StubServer.hits.contains { ($0.body?["token"] as? String) != nil })
    }

    func testExpiredLoginPoll() async {
        StubServer.set { method, path, _ in
            switch (method, path) {
            case ("POST", "/v1/login/qr"):
                return (200, ["qr": "login:v1:" + String(repeating: "a", count: 32) + ":" + String(repeating: "B", count: 24), "qid": "q-exp"])
            case ("GET", "/v1/login/qr/q-exp"):
                return (410, ["status": "expired"])
            default:
                return (404, ["error": "no_route"])
            }
        }
        let clock = ManualClock()
        let store = AdvanceStore(commander: StubServer.commander(surveyor: nil), surveyor: "sv", clock: clock)
        await store.login.start()
        XCTAssertNotNil(store.login.payload)
        await store.login.poll()
        XCTAssertEqual(store.login.state, .expired)
        await store.login.start()
        XCTAssertNotNil(store.login.payload, "期限切れのあと出し直せる")
    }

    func testTransportDoesNotLookLikeAuthFailure() async {
        StubServer.set { _, _, _ in (-1, ["error": "offline"]) }
        let commander = StubServer.commander(surveyor: "sv-keep")
        do {
            _ = try await commander.me()
            XCTFail("圏外は失敗する")
        } catch {
            XCTAssertFalse(CommandTowerConnect.isAuthInvalid(error))
            XCTAssertEqual(commander.client.surveyorToken, "sv-keep")
            if case .retry = CommandTowerResumeCheck.decide(hadToken: true, error: error) {
            } else {
                XCTFail("通信失敗では印を残してやり直す")
            }
        }
    }
}

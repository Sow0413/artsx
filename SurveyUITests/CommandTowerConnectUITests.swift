import UIKit
import XCTest

/// iPad 司令塔の実接続。モックだけで、本番へは送らない。
final class CommandTowerConnectUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLoginQRAppearsWithoutManualFields() throws {
        let app = launch(["-commandTowerConnectMock"])
        let login = app.descendants(matching: .any)["tower-login"]
        XCTAssertTrue(login.waitForExistence(timeout: 25), "測量士ログインが出ない")
        XCTAssertTrue(app.descendants(matching: .any)["tower-login-qr"].waitForExistence(timeout: 8), "ログインの QR が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["tower-login-status"].waitForExistence(timeout: 5), "承認待ちの文言が無い")
        XCTAssertFalse(app.textFields["tower-url"].exists, "サーバー URL の手入力が残っている")
        XCTAssertFalse(app.textFields["tower-site"].exists, "現場 ID の手入力が残っている")
        XCTAssertFalse(app.secureTextFields["tower-token"].exists, "トークンの手入力が残っている")
        XCTAssertTrue(app.descendants(matching: .any)["tower-demo"].waitForExistence(timeout: 5), "デモを見るが無い")
        shot("tower-login-qr")
    }

    func testExpiredQRCanBeReissued() throws {
        let app = launch(["-commandTowerConnectMock", "-commandTowerConnectMockExpired"])
        XCTAssertTrue(app.descendants(matching: .any)["tower-login"].waitForExistence(timeout: 25), "測量士ログインが出ない")
        let reissue = app.descendants(matching: .any)["tower-login-reissue"]
        XCTAssertTrue(reissue.waitForExistence(timeout: 12), "期限切れの出し直しが無い")
        shot("tower-login-expired")
        reissue.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tower-login-qr"].waitForExistence(timeout: 8), "出し直した QR が出ない")
        shot("tower-login-reissued")
    }

    func testApproveThenOpensBoard() throws {
        let app = launch(["-commandTowerConnectMock", "-commandTowerConnectMockApprove"])
        XCTAssertTrue(app.descendants(matching: .any)["advance-ready"].waitForExistence(timeout: 30), "承認のあとボードが開かない")
        XCUIDevice.shared.orientation = .landscapeLeft
        let site = app.descendants(matching: .any)["tower-site-name"].firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 8), "現場名が出ない")
        XCTAssertTrue(site.label.contains("接続試験の現場"), "現場名が \(site.label)")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        shot("tower-connect-board")
    }

    func testNoSiteShowsGuidance() throws {
        let app = launch(["-commandTowerConnectMock", "-commandTowerConnectMockApprove", "-commandTowerConnectMockNoSite"])
        let notice = app.descendants(matching: .any)["tower-no-site"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "現場が無いときの案内が出ない")
        let message = app.descendants(matching: .any)["tower-no-site-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "案内の文が無い")
        XCTAssertTrue(message.label.contains("開いている現場がありません"), "案内が \(message.label)")
        shot("tower-no-site")
    }

    func testDemoStillOpensFromLogin() throws {
        let app = launch(["-commandTowerConnectMock"])
        XCTAssertTrue(app.descendants(matching: .any)["tower-demo"].waitForExistence(timeout: 25), "デモを見るが無い")
        app.descendants(matching: .any)["tower-demo"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["advance-ready"].waitForExistence(timeout: 25), "デモが開かない")
        XCTAssertTrue(app.descendants(matching: .any)["demo-banner"].waitForExistence(timeout: 8), "デモの表示が無い")
        shot("tower-demo-from-login")
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ] + extra
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("survey-ui-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
    }
}

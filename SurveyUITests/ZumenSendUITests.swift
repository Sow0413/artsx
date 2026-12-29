import UIKit
import XCTest

/// データ管理にサーバー送信ボタンが出ることを、iPhone と iPad で見る。サーバーへは送らない。
final class ZumenSendUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-zumenSendFixture",
            "-zumenSendMock",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        allowSystemPrompts()
    }

    func testLedgerShowsServerSendButton() {
        createSite("送信現場")
        openLedger()
        let section = app.staticTexts["zumen-section"]
        XCTAssertTrue(section.waitForExistence(timeout: 8), "図面・座標が無い")
        let send = app.buttons["zumen-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 8), "サーバー送信が無い")
        XCTAssertTrue(send.label.contains("サーバー送信"), "ボタンの名前が \(send.label)")
        shot(UIDevice.current.userInterfaceIdiom == .pad ? "zumen-send-ipad" : "zumen-send-iphone")
        send.tap()
        let confirm = app.staticTexts["zumen-confirm-text"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8), "送る前の確認が無い")
        XCTAssertTrue(confirm.label.contains("サーバーへ送ります"), "確認の文が \(confirm.label)")
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 5), "送るが無い")
        XCTAssertTrue(app.buttons["zumen-cancel"].waitForExistence(timeout: 5), "やめるが無い")
        shot(UIDevice.current.userInterfaceIdiom == .pad ? "zumen-confirm-ipad" : "zumen-confirm-iphone")
        app.buttons["zumen-cancel"].tap()
    }

    private func createSite(_ name: String) {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8))
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        let site = app.buttons["open-site"]
        XCTAssertTrue(site.waitForExistence(timeout: 8), "現場管理が無い")
        site.tap()
        let field = app.textFields["basic-project-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["basic-create"].tap()
        XCTAssertTrue(app.staticTexts["site-result"].waitForExistence(timeout: 5))
    }

    private func openLedger() {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8))
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        let ledger = app.buttons["open-ledger"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5), "データ管理が無い")
        ledger.tap()
        XCTAssertTrue(app.scrollViews["screen-ledger"].waitForExistence(timeout: 5), "データ管理が開かない")
    }

    private func allowSystemPrompts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 2) else { return }
            if alert.buttons["Allow While Using App"].exists {
                alert.buttons["Allow While Using App"].tap()
            } else if alert.buttons["許可"].exists {
                alert.buttons["許可"].tap()
            } else if alert.buttons.firstMatch.exists {
                alert.buttons.firstMatch.tap()
            }
        }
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

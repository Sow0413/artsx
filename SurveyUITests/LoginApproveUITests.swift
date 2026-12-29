import XCTest

/// iPhone のログイン QR 承認画面。モックだけで、本番へは送らない。
final class LoginApproveUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testSurveyorLoginCopy() throws {
        let app = launch(kind: "surveyor")
        let title = app.descendants(matching: .any)["qr-login-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "承認画面が出ない")
        XCTAssertEqual(title.label, "iPad 司令塔のログインの承認")
        let explain = app.descendants(matching: .any)["qr-login-explain"]
        XCTAssertTrue(explain.waitForExistence(timeout: 5), "説明が無い")
        XCTAssertTrue(explain.label.contains("iPad の画面に出た QR"), "説明が \(explain.label)")
        XCTAssertFalse(explain.label.contains("PC の画面"), "測量士ログインに PC の文言が出た")
        shot("login-approve-surveyor")
        app.descendants(matching: .any)["qr-login-approve"].tap()
        let message = app.descendants(matching: .any)["qr-login-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "承認後の文言が無い")
        XCTAssertEqual(message.label, "承認しました。iPad の画面が進みます。")
        shot("login-approve-surveyor-done")
    }

    func testPCLoginCopyUnchanged() throws {
        let app = launch(kind: "pc")
        let title = app.descendants(matching: .any)["qr-login-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "承認画面が出ない")
        XCTAssertEqual(title.label, "PC のログインの承認")
        let explain = app.descendants(matching: .any)["qr-login-explain"]
        XCTAssertTrue(explain.waitForExistence(timeout: 5), "説明が無い")
        XCTAssertEqual(explain.label, "PC の画面に出た QR です。自分が今ログインしようとしている時だけ承認してください。")
        shot("login-approve-pc")
        app.descendants(matching: .any)["qr-login-approve"].tap()
        let message = app.descendants(matching: .any)["qr-login-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "承認後の文言が無い")
        XCTAssertEqual(message.label, "承認しました。PC の画面が進みます。")
        shot("login-approve-pc-done")
    }

    private func launch(kind: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-loginApprovePreview", kind,
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

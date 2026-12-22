import XCTest

/// iPhone でスナップショットの受け取り画面が出て、中身を見られることを見る。
final class SnapshotReceiveUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testReceivePreviewShowsVerifiedContents() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-snapshotReceivePreview",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        let screen = app.descendants(matching: .any)["snapshot-receive"]
        XCTAssertTrue(screen.waitForExistence(timeout: 15), "受け取りの画面が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["snapshot-receive-summary"].waitForExistence(timeout: 8), "受け取った内容が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["snapshot-import"].waitForExistence(timeout: 5), "取り込みの入口が無い")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iphone-snapshot-receive"
        shot.lifetime = .keepAlways
        add(shot)
    }
}

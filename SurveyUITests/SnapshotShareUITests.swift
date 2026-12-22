import UIKit
import XCTest

/// iPad 司令塔でスナップショットを作り、件数と共有の入口が出ることを見る。
final class SnapshotShareUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCreateAndShareControlsAppear() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-commandTowerPreview",
            "-snapshotCreatePreview",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        let ready = app.descendants(matching: .any)["advance-ready"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 25), "合成の現場が開かない")
        let panel = app.descendants(matching: .any)["snapshot-panel"].firstMatch
        let create = app.descendants(matching: .any)["snapshot-create"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10) || create.waitForExistence(timeout: 2), "スナップショットの画面が出ない")
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["snapshot-summary"].firstMatch.waitForExistence(timeout: 5), "件数が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["snapshot-share"].firstMatch.waitForExistence(timeout: 5), "共有の入口が無い")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "ipad-snapshot-create-share"
        shot.lifetime = .keepAlways
        add(shot)
    }
}

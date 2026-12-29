import UIKit
import XCTest

/// デモの司令塔で差異の一覧を開き、両方の値を見て理由つきで解決する。
final class CommandTowerConflictUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLandscapeConflictResolve() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-commandTowerDemo",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["advance-ready"].waitForExistence(timeout: 25), "デモが開かない")
        XCUIDevice.shared.orientation = .landscapeLeft
        let open = app.descendants(matching: .any)["conflict-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 12), "差異の入口が無い")
        open.tap()
        XCTAssertTrue(app.descendants(matching: .any)["conflict-panel"].waitForExistence(timeout: 8), "差異の画面が無い")
        XCTAssertTrue(app.descendants(matching: .any)["conflict-server-value"].waitForExistence(timeout: 6), "サーバー側の値が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["conflict-incoming-value"].waitForExistence(timeout: 4), "届いた側の値が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["conflict-server-by"].exists, "サーバー側の端末が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["conflict-incoming-by"].exists, "届いた側の端末が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["conflict-opened-at"].exists, "時刻が出ない")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        shot("conflict-landscape")
        let reason = app.descendants(matching: .any)["conflict-reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 4), "理由欄が無い")
        reason.tap()
        reason.typeText("後から届いた値を使う")
        app.descendants(matching: .any)["conflict-choice-ipad"].tap()
        let empty = app.descendants(matching: .any)["conflict-empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 8), "解決した差異が残っている")
        shot("conflict-resolved")
        XCTAssertTrue(app.descendants(matching: .any)["advance-sidebar"].exists, "差異の画面でも左の列が消えた")
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

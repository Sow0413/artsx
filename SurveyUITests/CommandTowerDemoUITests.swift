import UIKit
import XCTest

/// 実機と同じ入口のデモ。縦横で開き、現場名とやり直す操作を見る。
final class CommandTowerDemoUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPortrait() throws {
        try exercise(.portrait, name: "demo-portrait")
    }

    func testLandscape() throws {
        try exercise(.landscapeLeft, name: "demo-landscape")
    }

    private func exercise(_ orientation: UIDeviceOrientation, name: String) throws {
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
        setOrientation(orientation, app: app)
        XCTAssertTrue(app.descendants(matching: .any)["demo-banner"].waitForExistence(timeout: 8), "デモの表示が無い")
        XCTAssertTrue(app.descendants(matching: .any)["demo-reset"].waitForExistence(timeout: 5), "やり直すボタンが無い")
        let site = app.descendants(matching: .any)["tower-site-name"].firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 8), "架空の現場名が出ない")
        XCTAssertTrue(site.label.contains("みどり野公園"), "現場名が \(site.label)")
        XCTAssertTrue(app.descendants(matching: .any)["gsi-attribution"].waitForExistence(timeout: 8), "出典が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["map-fit-all"].waitForExistence(timeout: 5), "全体表示が無い")
        XCTAssertTrue(app.descendants(matching: .any)["point-mark-P1"].waitForExistence(timeout: 8), "点の印が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["rover-mark-R01"].waitForExistence(timeout: 8), "開始直後に子機の矢印が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["tower-main-bar"].waitForExistence(timeout: 5), "主要ボタンが無い")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        if orientation == .landscapeLeft {
            XCTAssertTrue(app.descendants(matching: .any)["advance-sidebar"].waitForExistence(timeout: 5), "横向きで左の見る欄が無い")
            XCTAssertTrue(app.descendants(matching: .any)["sidebar-rovers"].waitForExistence(timeout: 5), "横向きで子機の状況が無い")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        app.descendants(matching: .any)["map-fit-all"].tap()
        app.descendants(matching: .any)["demo-reset"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["advance-ready"].waitForExistence(timeout: 15), "やり直したあとデモが戻らない")
    }

    private func setOrientation(_ orientation: UIDeviceOrientation, app: XCUIApplication) {
        XCUIDevice.shared.orientation = orientation
        let window = app.windows.firstMatch
        let wantsLandscape = orientation == .landscapeLeft || orientation == .landscapeRight
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if window.exists {
                let wide = window.frame.width > window.frame.height
                if wantsLandscape == wide { return }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }
}

/// iPad の地図で、状態表示と現場名が一行に並ぶことを見る。
final class MapStatusRowUITests: XCTestCase {
    func testPadStatusAndSiteShareOneRow() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        let badge = app.descendants(matching: .any)["accuracy-badge"]
        let site = app.descendants(matching: .any)["site-name"]
        XCTAssertTrue(badge.waitForExistence(timeout: 20), "状態表示が出ない")
        XCTAssertTrue(site.waitForExistence(timeout: 10), "現場名が出ない")
        XCTAssertEqual(badge.frame.midY, site.frame.midY, accuracy: 18, "状態表示と現場名が一行になっていない")
        XCTAssertLessThan(badge.frame.maxX, site.frame.minX + 8, "状態表示が左、現場名が右になっていない")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "map-status-row"
        shot.lifetime = .keepAlways
        add(shot)
    }
}

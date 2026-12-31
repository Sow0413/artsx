import UIKit
import XCTest

/// 同じ名前の座標簿の行を、日時と名前2で見分けられることを画面で見る。
final class ZzBookIdentityUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-uitestResetStore",
            "-uitestScene", "duplicate-book",
            "-uitestLatitude", "35.1156",
            "-uitestLongitude", "136.9021",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        allowSystemPrompts()
        setOrientation(.portrait)
    }

    override func tearDownWithError() throws {
        // 測設の板がタブバーを覆う。やめてから地図へ戻し、次の試験がデータ画面を引き継がないようにする。
        if app.state == .runningForeground || app.state == .runningBackground {
            if app.buttons["stakeout-stop"].waitForExistence(timeout: 2) {
                app.buttons["stakeout-stop"].tap()
            }
            if app.buttons["data-back"].exists {
                app.buttons["data-back"].tap()
            }
            let map = app.buttons["tab-map"]
            if map.waitForExistence(timeout: 3) {
                map.tap()
            }
        }
        setOrientation(.portrait)
        app.terminate()
        // 画面の現場選びは「選ぶ」でも外れない。試験用の起動で現場を外し、次の試験が未選択から始まるようにする。
        app.launchArguments = ["-surveyUITest", "-skipStatureAsk", "-uitestResetStore", "-uitestDeselectSite"]
        app.launch()
        allowSystemPrompts()
        assertSiteCleared("現場の解除が保存されない")
        app.terminate()
        // 解除の旗なしで起動し直し、外した現場が戻らないことを見る。
        app.launchArguments = ["-surveyUITest", "-skipStatureAsk"]
        app.launch()
        allowSystemPrompts()
        assertSiteCleared("起動し直すと外した現場が戻る")
        app.terminate()
    }

    private func assertSiteCleared(_ message: String) {
        let map = app.buttons["tab-map"]
        if map.waitForExistence(timeout: 8), !map.isSelected {
            map.tap()
        }
        let site = app.staticTexts["site-name"]
        XCTAssertTrue(site.waitForExistence(timeout: 8), message)
        XCTAssertEqual(site.label, "現場なし", "\(message): \(site.label)")
    }

    func testDuplicateNamesShowDateName2OnListMapAndStakeout() {
        openLedger()
        let first = app.descendants(matching: .any)["book-name-T1-dup-t1-a"]
        let second = app.descendants(matching: .any)["book-name-T1-dup-t1-b"]
        XCTAssertTrue(first.waitForExistence(timeout: 8), "1件目の T1 が無い")
        XCTAssertTrue(second.waitForExistence(timeout: 5), "2件目の T1 が無い")
        XCTAssertTrue(first.label.contains("T1"), "1件目の表示が \(first.label)")
        XCTAssertTrue(second.label.contains("T1"), "2件目の表示が \(second.label)")
        XCTAssertTrue(app.descendants(matching: .any)["book-name2-T1-dup-t1-a"].waitForExistence(timeout: 5), "1号機が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["book-name2-T1-dup-t1-b"].waitForExistence(timeout: 5), "2号機が出ない")
        shot("book-duplicate-list")

        app.buttons["aim-dup-t1-b"].tap()
        let stakeName = app.staticTexts["stakeout-name"]
        XCTAssertTrue(stakeName.waitForExistence(timeout: 8), "測設の点名が無い")
        XCTAssertTrue(stakeName.label.contains("T1"), "測設の点名が \(stakeName.label)")
        XCTAssertTrue(stakeName.label.contains("2号機") || stakeName.label.contains("2023") || stakeName.label.contains("2024"), "測設で同名を見分けられない: \(stakeName.label)")
        shot("book-duplicate-stakeout")

        let map = app.buttons["tab-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        map.tap()
        shot("book-duplicate-map")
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

    private func shot(_ stem: String) {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad {
            setOrientation(.portrait)
            save("\(stem)-ipad-portrait")
            setOrientation(.landscapeLeft)
            save("\(stem)-ipad-landscape")
            setOrientation(.portrait)
        } else {
            save("\(stem)-iphone")
        }
    }

    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("survey-ui-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func setOrientation(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
    }

    private func allowSystemPrompts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow While Using App", "Allow Once", "Allow", "OK", "許可", "Appの使用中は許可", "一度だけ許可"] {
            let button = springboard.buttons[title]
            if button.waitForExistence(timeout: 1) {
                button.tap()
            }
        }
    }
}

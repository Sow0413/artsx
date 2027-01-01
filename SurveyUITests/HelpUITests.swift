import UIKit
import XCTest

/// ホームの使い方、項目一覧、説明1件、測設カードの「？」。
final class HelpUITests: XCTestCase {
    private var app = XCUIApplication()
    private var shotDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("survey-ui-shots", isDirectory: true)

    override func setUpWithError() throws {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-uitestResetStore",
            "-uitestDeselectSite",
            "-uitestLatitude", "34.6",
            "-uitestLongitude", "135.8",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        allowSystemPrompts()
        setOrientation(.portrait)
    }

    override func tearDownWithError() throws {
        // 作った現場が残ると、次の画面試験が「先にここ」を見失う。
        app.terminate()
        app.launchArguments = ["-surveyUITest", "-skipStatureAsk", "-uitestResetStore", "-uitestDeselectSite"]
        app.launch()
        allowSystemPrompts()
        app.terminate()
    }

    func testHomeHelpListAndTopic() {
        openHome()
        let help = app.buttons["open-help"]
        XCTAssertTrue(help.waitForExistence(timeout: 8), "使い方がホームに無い")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(help.isHittable, "現場を選ぶ前でも使い方に届かない")
        }
        scrollUntilShown(help)
        XCTAssertTrue(help.isHittable, "使い方が押せない")
        shotShown("help-home", help)
        help.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen-help"].waitForExistence(timeout: 8), "使い方の一覧が開かない")
        XCTAssertTrue(app.buttons["help-topic-start"].waitForExistence(timeout: 5), "項目一覧が無い")
        XCTAssertTrue(app.buttons["help-topic-stakeout"].waitForExistence(timeout: 5), "測設の項目が無い")
        shotBoth("help-list")
        let stakeoutTopic = app.buttons["help-topic-stakeout"]
        scrollUntilShown(stakeoutTopic)
        stakeoutTopic.tap()
        let title = app.staticTexts["help-topic-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "説明が開かない")
        XCTAssertTrue(title.label.contains("測設カード"), "説明の題が \(title.label)")
        XCTAssertTrue(app.staticTexts["help-step-1"].waitForExistence(timeout: 5), "番号付きの手順が無い")
        shotBoth("help-topic")
    }

    func testStakeoutQuestionKeepsCard() {
        openCoordinateStakeout()
        let question = app.buttons["help-q-stakeout"]
        XCTAssertTrue(question.waitForExistence(timeout: 8), "測設カードの？が無い")
        XCTAssertTrue(question.isHittable, "測設カードの？が押せない")
        let bubble = app.descendants(matching: .any)["level-bubble"]
        XCTAssertTrue(bubble.waitForExistence(timeout: 5), "気泡が無い")
        XCTAssertFalse(question.frame.intersects(bubble.frame), "？が気泡に重なっている")
        let stop = app.buttons["stakeout-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "測設をやめるが無い")
        XCTAssertFalse(question.frame.intersects(stop.frame), "？が測設をやめるに重なっている")
        shotBoth("help-stakeout-q")
        question.tap()
        XCTAssertTrue(app.staticTexts["help-topic-title"].waitForExistence(timeout: 5), "？から説明が開かない")
        XCTAssertTrue(app.staticTexts["help-topic-title"].label.contains("測設カード"))
        app.buttons["help-close"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["stakeout-guide"].waitForExistence(timeout: 5), "説明を閉じると測設が消えた")
        XCTAssertTrue(app.buttons["stakeout-record"].waitForExistence(timeout: 5), "説明を閉じると測設を残すが消えた")
        XCTAssertTrue(app.buttons["help-q-stakeout"].waitForExistence(timeout: 5), "説明を閉じると？が消えた")
    }

    func testCoordinateBookListHidesInternalLabels() {
        app.terminate()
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
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8), "測るタブが無い")
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        let ledger = app.buttons["open-ledger"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5), "データ管理が無い")
        ledger.tap()
        XCTAssertTrue(app.scrollViews["screen-ledger"].waitForExistence(timeout: 5), "データ管理が開かない")
        let first = app.descendants(matching: .any)["book-name-T1-dup-t1-a"]
        let second = app.descendants(matching: .any)["book-name-T1-dup-t1-b"]
        XCTAssertTrue(first.waitForExistence(timeout: 8), "1件目の T1 が無い")
        XCTAssertTrue(second.waitForExistence(timeout: 5), "2件目の T1 が無い")
        XCTAssertTrue(first.label.contains("1号機"), "同名の題に名前2が無い: \(first.label)")
        XCTAssertTrue(second.label.contains("2号機"), "同名の題に名前2が無い: \(second.label)")
        XCTAssertFalse(app.staticTexts["zumen"].exists, "内部の符丁 zumen が画面に出ている")
        let drawingLine = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "図面")).firstMatch
        XCTAssertTrue(drawingLine.waitForExistence(timeout: 5), "図面の出典が出ない")
        scrollUntilShown(first)
        shotShown("book-list", first)
    }

    private func openHome() {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8), "測るタブが無い")
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        XCTAssertTrue(app.buttons["open-export"].waitForExistence(timeout: 8), "データ書き出しが無い")
    }

    private func openCoordinateStakeout() {
        openHome()
        let site = app.buttons["open-site"]
        XCTAssertTrue(site.waitForExistence(timeout: 8), "現場管理が無い")
        site.tap()
        let name = app.textFields["basic-project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "現場名が無い")
        name.tap()
        name.typeText("使い方測設")
        app.buttons["basic-create"].tap()
        XCTAssertTrue(app.staticTexts["site-result"].waitForExistence(timeout: 5), "現場を作れない")
        app.buttons["data-back"].tap()
        let export = app.buttons["tab-export"]
        XCTAssertTrue(export.waitForExistence(timeout: 8), "出すタブが無い")
        export.tap()
        let coordinate = app.buttons["open-coordinate"]
        XCTAssertTrue(coordinate.waitForExistence(timeout: 8), "座標測設が無い")
        coordinate.tap()
        let sheet = app.scrollViews["screen-coordinate"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 8), "座標測設が開かない")
        replace(app.textFields["stakeout-height"], with: "50")
        let stake = app.buttons["basic-stakeout"]
        XCTAssertTrue(stake.waitForExistence(timeout: 5), "この座標へが無い")
        if !stake.isHittable { sheet.swipeUp() }
        stake.tap()
        let map = app.buttons["tab-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 5), "地図タブが無い")
        map.tap()
        XCTAssertTrue(app.descendants(matching: .any)["stakeout-guide"].waitForExistence(timeout: 8), "測設カードが開かない")
    }

    private func shotBoth(_ stem: String) {
        shotShown(stem, nil)
    }

    private func shotShown(_ stem: String, _ element: XCUIElement?) {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad {
            setOrientation(.portrait)
            if let element { scrollUntilShown(element) }
            shot("\(stem)-ipad-portrait")
            setOrientation(.landscapeLeft)
            if let element { scrollUntilShown(element) }
            shot("\(stem)-ipad-landscape")
            setOrientation(.portrait)
        } else {
            shot("\(stem)-iphone")
        }
    }

    private func scrollUntilHittable(_ element: XCUIElement) {
        var tries = 0
        while !element.isHittable && tries < 8 {
            app.swipeUp()
            tries += 1
        }
    }

    /// タブバーの裏に隠れない位置まで送り、画面写真に項目が写るようにする。
    private func scrollUntilShown(_ element: XCUIElement) {
        let window = app.windows.firstMatch
        var tries = 0
        while tries < 8 {
            if element.exists, element.isHittable {
                let visibleBottom = window.frame.maxY - 96
                if element.frame.minY > 88, element.frame.maxY < visibleBottom {
                    return
                }
            }
            app.swipeUp()
            tries += 1
        }
    }

    private func replace(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let current = (field.value as? String) ?? ""
        if !current.isEmpty, current != "高さ m", current != "任意" {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: min(current.count, 12)))
        }
        field.typeText(text)
    }

    private func setOrientation(_ orientation: UIDeviceOrientation) {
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

    private func allowSystemPrompts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = ["Allow While Using App", "Allow Once", "Allow", "OK", "許可", "Appの使用中は許可", "アプリの使用中は許可", "一度だけ許可"]
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 2) else { return }
            var tapped = false
            for label in labels where alert.buttons[label].exists {
                alert.buttons[label].tap()
                tapped = true
                break
            }
            if !tapped, alert.buttons.firstMatch.exists {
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
        let url = shotDirectory.appendingPathComponent("\(name).png")
        try? screenshot.pngRepresentation.write(to: url)
    }
}

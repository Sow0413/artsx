import UIKit
import XCTest

/// 測設カードの気泡、高さの順、ポール高、小さくする帯を iPhone と iPad で撮る。
final class StakeoutCardUITests: XCTestCase {
    private var app = XCUIApplication()
    private var shotDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("survey-ui-shots", isDirectory: true)

    override func setUpWithError() throws {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-uitestLatitude", "34.6",
            "-uitestLongitude", "135.8",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        allowSystemPrompts()
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    func testStakeoutCardShowsBubbleAndFoldStrip() {
        openCoordinateStakeout()
        let bubble = app.descendants(matching: .any)["level-bubble"]
        XCTAssertTrue(bubble.waitForExistence(timeout: 8), "測設カードの気泡が無い")
        XCTAssertTrue(bubble.frame.intersects(app.frame), "気泡が画面の外")
        XCTAssertTrue(bubble.label.contains("気泡管"), "気泡の読み上げが \(bubble.label)")
        let height = app.staticTexts["stakeout-cutfill"]
        XCTAssertTrue(height.waitForExistence(timeout: 8), "高さの差が無い")
        if app.staticTexts["stakeout-big"].exists {
            XCTAssertLessThan(app.staticTexts["stakeout-big"].frame.minY, height.frame.minY, "距離が高さより下にある")
        } else if app.staticTexts["stakeout-distance"].exists {
            XCTAssertLessThan(app.staticTexts["stakeout-distance"].frame.minY, height.frame.minY, "距離が高さより下にある")
        }
        if app.staticTexts["stakeout-north"].exists {
            XCTAssertLessThan(app.staticTexts["stakeout-north"].frame.minY, height.frame.minY, "方角が高さより下にある")
        }
        XCTAssertTrue(app.textFields["pole-height-inline"].waitForExistence(timeout: 5), "未確定のポール高欄が開いていない")
        XCTAssertTrue(app.buttons["stakeout-stop"].label.contains("測設をやめる"))
        XCTAssertTrue(app.buttons["selection-back"].label.contains("戻る"))
        XCTAssertTrue(height.frame.intersects(app.frame), "高さが画面の外")
        XCTAssertTrue(app.buttons["selection-back"].frame.intersects(app.frame), "戻るが画面の外")
        XCTAssertFalse(height.label.contains("切り") || height.label.contains("盛り"), "高さに切り盛りの言葉がある。今は \(height.label)")
        let keep = app.buttons["stakeout-record"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "測設を残すが無い")
        XCTAssertTrue(keep.isHittable || app.frame.intersects(keep.frame), "測設を残すが押せない")
        shot(deviceShot("stakeout-card-expanded"))

        confirmPole("1.500")
        XCTAssertTrue(app.staticTexts["stakeout-cutfill"].label.contains("＋")
            || app.staticTexts["stakeout-cutfill"].label.contains("−")
            || app.staticTexts["stakeout-cutfill"].label.contains("±"),
            "ポール高のあとの高さが \(app.staticTexts["stakeout-cutfill"].label)")
        XCTAssertFalse(app.textFields["pole-height-inline"].exists, "確定後もポール高の欄が開いている")
        let keyboardGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter().wait(for: [keyboardGone], timeout: 5), .completed, "入れるのあとキーボードが残っている")
        XCTAssertTrue(app.staticTexts["pole-height-state"].label.contains("1.500"), "確定後のポール高が \(app.staticTexts["pole-height-state"].label)")
        shot(deviceShot("stakeout-card-pole-confirmed"))
        app.staticTexts["pole-height-state"].tap()
        XCTAssertTrue(app.textFields["pole-height-inline"].waitForExistence(timeout: 5), "一行を押してもポール高の欄が開かない")
        app.buttons["pole-height-apply"].tap()
        XCTAssertTrue(app.staticTexts["pole-height-state"].waitForExistence(timeout: 5))

        let fold = app.buttons["stakeout-fold"]
        XCTAssertTrue(fold.waitForExistence(timeout: 5), "小さくするが無い")
        fold.tap()
        let strip = app.staticTexts["stakeout-folded"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "小さくした帯が無い")
        XCTAssertTrue(strip.label.contains("測設中"), "帯の文が \(strip.label)")
        XCTAssertTrue(app.buttons["stakeout-unfold"].waitForExistence(timeout: 5), "開くが無い")
        XCTAssertTrue(strip.frame.intersects(app.frame), "帯が画面の外")
        shot(deviceShot("stakeout-card-folded"))

        app.buttons["stakeout-unfold"].tap()
        XCTAssertTrue(app.buttons["stakeout-stop"].waitForExistence(timeout: 5), "開いても測設が終わっている")
        XCTAssertTrue(app.descendants(matching: .any)["level-bubble"].waitForExistence(timeout: 5), "開いても気泡が無い")
        XCTAssertTrue(app.staticTexts["stakeout-cutfill"].waitForExistence(timeout: 5), "開いても高さが無い")
        XCTAssertTrue(app.buttons["stakeout-record"].waitForExistence(timeout: 5), "開いても測設を残すが無い")
        app.buttons["stakeout-record"].tap()
        let recorded = app.staticTexts["stakeout-recorded"]
        XCTAssertTrue(recorded.waitForExistence(timeout: 5), "残した結果が無い")
        XCTAssertFalse(recorded.label.isEmpty, "残した結果が空")
        XCTAssertFalse(recorded.label.contains("切り") || recorded.label.contains("盛り"), "結果に切り盛りの言葉がある")
        app.buttons["stakeout-stop"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.descendants(matching: .any)["stakeout-guide"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "測設をやめても案内が残る")
    }

    func testDrawingPointCanBeAddedToTheBookOnce() {
        app.terminate()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-uitestField", "vi",
            "-uitestLatitude", "34.60045",
            "-uitestLongitude", "135.8",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        allowSystemPrompts()
        let map = app.buttons["tab-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 8), "地図タブが無い")
        map.tap()
        let zone = app.staticTexts["map-zone"]
        if !zone.waitForExistence(timeout: 8) {
            openDrawingOnMap()
        }
        XCTAssertTrue(zone.waitForExistence(timeout: 25), "図面が出ない")
        let before = app.staticTexts["survey-points"]
        XCTAssertTrue(before.waitForExistence(timeout: 8), "測点が出ない")
        let beforeCount = Int(before.label.replacingOccurrences(of: "測点 ", with: "")) ?? 0
        openLoadMenu()
        let vertex = app.buttons["cad-tap-vertex"]
        XCTAssertTrue(vertex.waitForExistence(timeout: 5), "図面の頂点が無い")
        vertex.tap()
        XCTAssertTrue(app.buttons["cad-stake"].waitForExistence(timeout: 5), "ここへ測設が無い")
        let add = app.buttons["cad-add"]
        if add.waitForExistence(timeout: 3) {
            add.tap()
            let added = app.staticTexts["cad-added"]
            XCTAssertTrue(added.waitForExistence(timeout: 5), "座標簿に足した印が無い")
            XCTAssertTrue(added.label.contains("図面から出した位置"), "出どころが \(added.label)")
            XCTAssertFalse(app.buttons["cad-add"].exists, "足したあとも座標簿に足すが残っている")
            let after = app.staticTexts["survey-points"]
            XCTAssertTrue(after.waitForExistence(timeout: 5))
            let afterCount = Int(after.label.replacingOccurrences(of: "測点 ", with: "")) ?? 0
            XCTAssertEqual(afterCount, beforeCount + 1, "同じ点を足したのに測点が \(beforeCount) から \(afterCount)")
            shot(deviceShot("stakeout-card-cad-added"))
        } else {
            XCTAssertFalse(app.buttons["cad-add"].exists, "座標簿にある点に足すが出ている")
        }
        XCTAssertTrue(app.buttons["cad-stake"].exists, "ここへ測設が消えた")
    }

    private func ensureProject() {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8), "測るタブが無い")
        measure.tap()
        let site = app.buttons["open-site"]
        XCTAssertTrue(site.waitForExistence(timeout: 8), "現場管理が無い")
        site.tap()
        let name = app.textFields["basic-project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "現場名が無い")
        name.tap()
        name.typeText("測設カード")
        app.buttons["basic-create"].tap()
        XCTAssertTrue(app.staticTexts["site-result"].waitForExistence(timeout: 5), "現場を作れない")
    }

    private func openLoadMenu() {
        let menu = app.buttons["map-load"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8), "読込が無い")
        if !app.buttons["cad-tap-vertex"].exists && !app.buttons["図面の頂点"].exists {
            menu.tap()
        }
    }

    private func openCoordinateStakeout() {
        ensureProject()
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

    private func confirmPole(_ meters: String) {
        let field = app.textFields["pole-height-inline"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "ポール高の欄が無い")
        replace(field, with: meters)
        let typed = expectation(for: NSPredicate(format: "value CONTAINS %@", meters), evaluatedWith: field)
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 4), .completed, "ポール高の欄に \(meters) が入らない")
        let before = poleHeightProbe()
        app.buttons["pole-height-apply"].tap()
        let state = app.staticTexts["pole-height-state"]
        XCTAssertTrue(state.waitForExistence(timeout: 5), "ポール高の表示が無い。\(before)")
        let after = poleHeightProbe()
        XCTAssertTrue(
            state.label.contains(meters),
            "ポール高が \(meters) にならない。今は \(state.label)。押す前 \(before)。押したあと \(after)"
        )
    }

    /// 失敗したとき、同じ id の個数、位置、欄の値を残す。
    private func poleHeightProbe() -> String {
        let fields = app.textFields.matching(identifier: "pole-height-inline")
        let applies = app.buttons.matching(identifier: "pole-height-apply")
        let states = app.staticTexts.matching(identifier: "pole-height-state")
        var parts = [
            "欄 \(fields.count)",
            "入れる \(applies.count)",
            "表示 \(states.count)",
            "キーボード \(app.keyboards.count)",
        ]
        for index in 0..<min(fields.count, 4) {
            let field = fields.element(boundBy: index)
            parts.append("欄\(index) \(field.frame) 値 \(String(describing: field.value)) 押せる \(field.isHittable)")
        }
        for index in 0..<min(applies.count, 4) {
            let apply = applies.element(boundBy: index)
            parts.append("入れる\(index) \(apply.frame) 押せる \(apply.isHittable)")
        }
        for index in 0..<min(states.count, 4) {
            let state = states.element(boundBy: index)
            parts.append("表示\(index) \(state.frame) \(state.label)")
        }
        if app.keyboards.firstMatch.exists {
            parts.append("キーボード位置 \(app.keyboards.firstMatch.frame)")
        }
        return parts.joined(separator: " / ")
    }

    private func openDrawingOnMap() {
        let export = app.buttons["tab-export"]
        XCTAssertTrue(export.waitForExistence(timeout: 8), "出すタブが無い")
        export.tap()
        let draw = app.buttons["open-draw"]
        XCTAssertTrue(draw.waitForExistence(timeout: 8), "図面を読み込むが無い")
        draw.tap()
        let place = app.buttons["view-on-map"]
        XCTAssertTrue(place.waitForExistence(timeout: 25), "地図で見るが無い")
        place.tap()
        let map = app.buttons["tab-map"]
        if map.waitForExistence(timeout: 5) { map.tap() }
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

    private func deviceShot(_ stem: String) -> String {
        UIDevice.current.userInterfaceIdiom == .pad ? "\(stem)-ipad" : "\(stem)-iphone"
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

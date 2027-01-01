import XCTest

/// 点名の採番、名前2、現場ごとの分離を画面で見る。
final class PointNamingUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-uitestLatitude", "34.6",
            "-uitestLongitude", "135.8",
        ]
        app.launch()
        allowSystemPrompts()
    }

    func testJapanesePrefixName2AndSiteIsolation() {
        createSite("採番A")
        setPrefix("杭")
        setDeviceName("2号機")
        openSite()
        XCTAssertTrue(app.staticTexts["next-point-name"].waitForExistence(timeout: 5), "次の点名が出ない")
        XCTAssertEqual(app.staticTexts["next-point-name"].label, "次の点名は 杭1")
        shot("naming-prefix-a")

        recordPoint()
        openLedger()
        XCTAssertTrue(app.descendants(matching: .any)["book-name-杭1"].waitForExistence(timeout: 8), "杭1が台帳に無い")
        let name2 = app.descendants(matching: .any)["book-name2-杭1"]
        XCTAssertTrue(name2.waitForExistence(timeout: 5), "名前2が出ない")
        XCTAssertTrue(name2.label.contains("2号機"), "名前2が \(name2.label)")
        shot("naming-name2")

        createSite("採番B")
        setPrefix("杭")
        openSite()
        XCTAssertTrue(app.staticTexts["next-point-name"].waitForExistence(timeout: 5), "現場Bの次の点名が出ない")
        XCTAssertEqual(app.staticTexts["next-point-name"].label, "次の点名は 杭1")
        recordPoint()
        openLedger()
        XCTAssertTrue(app.descendants(matching: .any)["book-name-杭1"].waitForExistence(timeout: 8), "現場Bの杭1が無い")
        XCTAssertTrue(app.descendants(matching: .any)["book-name2-杭1"].waitForExistence(timeout: 5), "現場Bの名前2が出ない")
        shot("naming-site-b")

        selectSite("採番A")
        openLedger()
        XCTAssertTrue(app.descendants(matching: .any)["book-name-杭1"].waitForExistence(timeout: 8), "現場Aの杭1が戻らない")
        shot("naming-site-a-restored")
    }

    private func recordPoint() {
        let map = app.buttons["tab-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        map.tap()
        let record = app.buttons["map-record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8), "記録が無い")
        record.tap()
        openLedger()
        let accept = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'accept-'")).firstMatch
        if accept.waitForExistence(timeout: 4) {
            accept.tap()
        }
    }

    private func openLedger() {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8))
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        let ledger = app.buttons["open-ledger"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5), "データ管理が無い")
        ledger.tap()
    }

    private func setPrefix(_ prefix: String) {
        openSite()
        let field = app.textFields["point-prefix"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "点名の頭が無い")
        field.tap()
        field.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 1) {
            app.menuItems["Select All"].tap()
        } else if app.menuItems["すべてを選択"].waitForExistence(timeout: 1) {
            app.menuItems["すべてを選択"].tap()
        }
        field.typeText(prefix)
        app.buttons["data-back"].tap()
    }

    private func setDeviceName(_ name: String) {
        openSite()
        let field = app.textFields["device-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "端末の名前が無い")
        field.tap()
        field.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 1) {
            app.menuItems["Select All"].tap()
        } else if app.menuItems["すべてを選択"].waitForExistence(timeout: 1) {
            app.menuItems["すべてを選択"].tap()
        }
        field.typeText(name)
        app.buttons["data-back"].tap()
    }

    private func createSite(_ name: String) {
        openSite()
        let field = app.textFields["basic-project-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["basic-create"].tap()
        XCTAssertTrue(app.staticTexts["site-result"].waitForExistence(timeout: 5))
    }

    private func selectSite(_ name: String) {
        openSite()
        let picker = app.descendants(matching: .any)["basic-projects"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let choice = app.buttons[name]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(name) を選べない")
        choice.tap()
    }

    private func openSite() {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8))
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        let site = app.buttons["open-site"]
        XCTAssertTrue(site.waitForExistence(timeout: 8))
        site.tap()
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

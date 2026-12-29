import XCTest

/// 受信機の一覧。おすすめと R10 が出て、Drogger RWS.DC03 の名前は変わらない。
final class ReceiverListUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testRecommendedReceiversAndR10() {
        let app = XCUIApplication()
        app.launchArguments = ["-surveyUITest", "-skipStatureAsk", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        allowPrompts(app)

        // 前の画面試験が「データ」タブを残すことがある。RTK のボタンは地図にだけある。
        let map = app.buttons["tab-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10), "地図タブが出ない")
        if !map.isSelected { map.tap() }
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: map)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 5), .completed, "地図タブが選ばれない")

        let rtk = app.buttons["rtk-entry"]
        XCTAssertTrue(rtk.waitForExistence(timeout: 8), "RTK のボタンが無い")
        if !rtk.isHittable, app.scrollViews["map-controls"].exists {
            app.scrollViews["map-controls"].swipeUp()
        }
        XCTAssertTrue(rtk.isHittable, "RTK のボタンをタップできない")
        rtk.tap()
        XCTAssertTrue(app.navigationBars["RTK"].waitForExistence(timeout: 6), "RTK のシートが開かない")
        // iPad の RTK は短いシート。役割の欄が先に出て、接続の行は送らないと画面に出ない。
        let form = app.collectionViews["rtk-settings"]
        XCTAssertTrue(form.waitForExistence(timeout: 5), "RTK の画面が無い")
        let status = app.descendants(matching: .any)["vidoc-status"]
        reveal(status, in: form)
        XCTAssertTrue(status.waitForExistence(timeout: 3), "接続の行が無い")
        shot(app, UIDevice.current.userInterfaceIdiom == .pad ? "rtk-connect-ipad" : "rtk-connect-iphone")

        let receiver = app.buttons["receiver-model"]
        reveal(receiver, in: form)
        XCTAssertTrue(receiver.waitForExistence(timeout: 6), "受信機の行が無い")
        XCTAssertTrue(receiver.isHittable, "受信機の行をタップできない")
        receiver.tap()
        XCTAssertTrue(app.navigationBars["受信機を選ぶ"].waitForExistence(timeout: 6), "受信機の一覧が開かない")
        XCTAssertTrue(app.staticTexts["おすすめの受信機"].waitForExistence(timeout: 5), "おすすめの欄が無い")
        XCTAssertTrue(app.buttons["receiver-pick-vidoc"].waitForExistence(timeout: 5), "おすすめに ViDoc が無い")
        XCTAssertTrue(app.buttons["receiver-pick-allynav-r10"].waitForExistence(timeout: 5), "おすすめに R10 が無い")
        shot(app, UIDevice.current.userInterfaceIdiom == .pad ? "receivers-ipad" : "receivers-iphone")
        // おすすめの下にある「つなげる機種」は、一覧を送らないと画面に出ない。
        let r10 = app.buttons["receiver-allynav-r10"]
        scrollUntilFound(r10, in: app)
        XCTAssertTrue(r10.exists, "つなげる機種に R10 が無い")
        let dc03 = app.buttons["receiver-drogger-rws-dc03"]
        scrollUntilFound(dc03, in: app)
        XCTAssertTrue(dc03.exists, "RWS.DC03 が一覧に無い")
        XCTAssertTrue(dc03.label.contains("RWS.DC03"), "RWS.DC03 の名前が変わっている")
        scrollUntilFound(r10, in: app)
        r10.tap()
        XCTAssertTrue(app.buttons["receiver-model"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["receiver-model"].label.contains("R10"), "R10 を選べない")
        shot(app, UIDevice.current.userInterfaceIdiom == .pad ? "rtk-r10-ipad" : "rtk-r10-iphone")
    }

    private func reveal(_ element: XCUIElement, in scroller: XCUIElement) {
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            if element.exists, element.frame.midY < scroller.frame.minY {
                scroller.swipeDown()
            } else {
                scroller.swipeUp()
            }
        }
    }

    private func scrollUntilFound(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !element.exists {
            app.swipeUp()
        }
    }

    private func allowPrompts(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow While Using App", "Allow", "OK", "許可", "Appの使用中は許可"] {
            let button = springboard.buttons[title]
            if button.waitForExistence(timeout: 1) { button.tap() }
        }
        if app.buttons["あとで"].waitForExistence(timeout: 2) { app.buttons["あとで"].tap() }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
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

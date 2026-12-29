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
        // iPad の一覧も同じ短いシート。おすすめの下と「つなげる機種」は送らないと出ない。
        let list = app.descendants(matching: .any)["receiver-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "受信機の一覧の表が無い")
        let recommended = app.staticTexts["おすすめの受信機"]
        reveal(recommended, in: list)
        XCTAssertTrue(recommended.waitForExistence(timeout: 5), "おすすめの欄が無い")
        let pickViDoc = app.buttons["receiver-pick-vidoc"]
        reveal(pickViDoc, in: list)
        XCTAssertTrue(pickViDoc.waitForExistence(timeout: 5), "おすすめに ViDoc が無い")
        let pickR10 = app.buttons["receiver-pick-allynav-r10"]
        reveal(pickR10, in: list)
        XCTAssertTrue(pickR10.waitForExistence(timeout: 5), "おすすめに R10 が無い")
        XCTAssertTrue(pickR10.isHittable, "おすすめの R10 をタップできない")
        shot(app, UIDevice.current.userInterfaceIdiom == .pad ? "receivers-ipad" : "receivers-iphone")
        let r10 = app.buttons["receiver-allynav-r10"]
        reveal(r10, in: list)
        XCTAssertTrue(r10.waitForExistence(timeout: 3), "つなげる機種に R10 が無い")
        XCTAssertTrue(r10.isHittable, "つなげる機種の R10 をタップできない")
        let dc03 = app.buttons["receiver-drogger-rws-dc03"]
        reveal(dc03, in: list)
        XCTAssertTrue(dc03.waitForExistence(timeout: 3), "RWS.DC03 が一覧に無い")
        XCTAssertTrue(dc03.isHittable, "RWS.DC03 の行をタップできない")
        XCTAssertTrue(dc03.label.contains("RWS.DC03"), "RWS.DC03 の名前が変わっている")
        reveal(r10, in: list)
        XCTAssertTrue(r10.isHittable, "つなげる機種の R10 をタップできない")
        r10.tap()
        let chosenForm = app.collectionViews["rtk-settings"]
        XCTAssertTrue(chosenForm.waitForExistence(timeout: 5), "選んだあとの RTK 画面が無い")
        let chosen = app.buttons["receiver-model"]
        reveal(chosen, in: chosenForm)
        XCTAssertTrue(chosen.waitForExistence(timeout: 5), "選んだあとの受信機の行が無い")
        XCTAssertTrue(chosen.label.contains("R10"), "R10 を選べない")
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

import UIKit
import XCTest

/// 図面の位置合わせ。モックだけで、本番へは送らない。
final class ZumenAlignUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAlignAfterSendPlacesDrawingOnMap() {
        launchApp()
        sendDrawings()
        XCTAssertTrue(app.buttons["zumen-align-after-send"].waitForExistence(timeout: 8), "送ったあとの位置合わせが無い")
        shotBoth("zumen-align-offer")
        app.buttons["zumen-align-after-send"].tap()
        pickPlace()
        confirmPlacedSheet()
        finishCheckAndMap()
    }

    func testAlignReopensFromLedger() {
        launchApp()
        sendDrawings()
        app.buttons["zumen-close"].tap()
        let align = app.buttons["zumen-align"]
        if !align.waitForExistence(timeout: 3) {
            app.swipeUp()
        }
        XCTAssertTrue(align.waitForExistence(timeout: 8), "図面・座標の位置合わせが無い")
        scrollUntilHittable(align)
        shotBoth("zumen-align-ledger")
        app.buttons["zumen-align"].tap()
        pickPlace()
        XCTAssertTrue(app.buttons["zumen-use"].waitForExistence(timeout: 8), "重ねて確かめるが無い")
        shotBoth("zumen-align-confirm")
        app.buttons["zumen-align-back"].tap()
    }

    func testNeedPointsMeasureAndList() {
        launchApp(extra: ["-zumenAlignNeedPoints", "-zumenAlignTwoSheets"])
        sendDrawings()
        app.buttons["zumen-align-after-send"].tap()
        pickPlace()
        XCTAssertTrue(app.staticTexts["zumen-group-合わせる"].waitForExistence(timeout: 8), "合わせるの一覧が無い")
        shotBoth("zumen-align-list")
        app.buttons["zumen-frame-試験図面.dxf"].tap()
        XCTAssertTrue(app.buttons["zumen-add-points"].waitForExistence(timeout: 8), "座標データを足すが無い")
        shotBoth("zumen-align-points")
        app.buttons["zumen-no-points"].tap()
        XCTAssertTrue(app.staticTexts["zumen-guide"].waitForExistence(timeout: 8), "現地で測る案内が無い")
        shotBoth("zumen-align-measure")
        pickThreePoints()
        XCTAssertTrue(app.buttons["zumen-fit"].waitForExistence(timeout: 5), "合わせるが無い")
        app.buttons["zumen-fit"].tap()
        XCTAssertTrue(app.buttons["zumen-use"].waitForExistence(timeout: 8), "測ったあとの重ねが無い")
        app.buttons["zumen-align-back"].tap()
    }

    func testStakeAlignOnDevice() {
        launchApp(extra: ["-kuiFixture"])
        createSite("杭\(UUID().uuidString.prefix(6))")
        openLedger()
        let open = app.buttons["kui-open"]
        if !open.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(open.waitForExistence(timeout: 8), "杭に合わせるが無い")
        scrollUntilHittable(open)
        open.tap()
        if app.buttons["kui-file-杭図面.dxf"].waitForExistence(timeout: 3) {
            app.buttons["kui-file-杭図面.dxf"].tap()
        }
        XCTAssertTrue(app.staticTexts["kui-guide"].waitForExistence(timeout: 8), "杭合わせの案内が無い")
        shotBoth("kui-pick")
        for name in ["K1", "K2", "K3"] {
            XCTAssertTrue(app.buttons["kui-pick-\(name)"].waitForExistence(timeout: 5), "\(name) が無い")
            app.buttons["kui-pick-\(name)"].tap()
            XCTAssertTrue(app.buttons["kui-choose"].waitForExistence(timeout: 3))
            app.buttons["kui-choose"].tap()
            XCTAssertTrue(app.buttons["kui-stake-\(name)"].waitForExistence(timeout: 5), "杭 \(name) が無い")
            app.buttons["kui-stake-\(name)"].tap()
        }
        XCTAssertTrue(app.buttons["kui-compare"].waitForExistence(timeout: 5))
        app.buttons["kui-compare"].tap()
        XCTAssertTrue(app.staticTexts["kui-edge"].waitForExistence(timeout: 5), "距離の行が無い")
        shotBoth("kui-compare")
        app.buttons["kui-fit"].tap()
        XCTAssertTrue(app.staticTexts["kui-done"].waitForExistence(timeout: 5), "合わせ終わりが無い")
        shotBoth("kui-done")
        app.buttons["kui-map"].tap()
        XCTAssertTrue(app.staticTexts["zumen-map-overlay"].waitForExistence(timeout: 8), "合わせた図面が地図に出ない")
    }

    func testLayersScreen() {
        launchApp()
        sendDrawings()
        app.buttons["zumen-align-after-send"].tap()
        pickPlace()
        XCTAssertTrue(app.buttons["zumen-layers"].waitForExistence(timeout: 8), "非表示のレイヤーが無い")
        app.buttons["zumen-layers"].tap()
        XCTAssertTrue(app.buttons["zumen-layer-旧線"].waitForExistence(timeout: 5), "隠したレイヤーが無い")
        shotBoth("zumen-align-layers")
        app.buttons["zumen-layers-done"].tap()
        XCTAssertTrue(app.buttons["zumen-use"].waitForExistence(timeout: 5), "レイヤーのあと重ねに戻らない")
    }

    private func launchApp(extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-zumenSendFixture",
            "-zumenSendMock",
            "-uitestLatitude", "35.1156",
            "-uitestLongitude", "136.9021",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ] + extra
        app.launch()
        allowSystemPrompts()
        setOrientation(.portrait)
    }

    private func sendDrawings() {
        createSite("合わせ\(UUID().uuidString.prefix(6))")
        openLedger()
        XCTAssertTrue(app.buttons["zumen-send"].waitForExistence(timeout: 8), "サーバー送信が無い")
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 8), "送るが無い")
        app.buttons["zumen-send-confirm"].tap()
        XCTAssertTrue(app.staticTexts["zumen-done"].waitForExistence(timeout: 8), "送り終わりが無い")
    }

    private func pickPlace() {
        let near = app.buttons["zumen-near-愛知県名古屋市中区"]
        if near.waitForExistence(timeout: 6) {
            shotBoth("zumen-align-place")
            near.tap()
            return
        }
        XCTAssertTrue(app.staticTexts["zumen-align-place-ask"].waitForExistence(timeout: 6), "場所を選ぶが無い")
        shotBoth("zumen-align-place")
        app.buttons["zumen-town-愛知県"].tap()
        XCTAssertTrue(app.buttons["zumen-town-名古屋市中区"].waitForExistence(timeout: 5), "市町村が無い")
        app.buttons["zumen-town-名古屋市中区"].tap()
    }

    private func confirmPlacedSheet() {
        let reading = app.staticTexts["zumen-align-reading"]
        if reading.waitForExistence(timeout: 2) {
            shotBoth("zumen-align-reading")
        }
        XCTAssertTrue(app.buttons["zumen-use"].waitForExistence(timeout: 8), "この位置で使うが無い")
        XCTAssertTrue(app.staticTexts["zumen-datum"].waitForExistence(timeout: 5), "測地系の問いが無い")
        shotBoth("zumen-align-confirm")
        XCTAssertFalse(app.buttons["zumen-use"].isEnabled, "測地系の前に使えている")
        app.buttons["zumen-datum-世界測地系"].tap()
        XCTAssertTrue(app.buttons["zumen-use"].waitForExistence(timeout: 5))
        app.buttons["zumen-use"].tap()
        XCTAssertTrue(app.staticTexts["zumen-align-done"].waitForExistence(timeout: 8), "覚えましたが出ない")
        shotBoth("zumen-align-done")
    }

    private func finishCheckAndMap() {
        XCTAssertTrue(app.staticTexts["zumen-matome"].waitForExistence(timeout: 5), "確認のまとめが無い")
        shotBoth("zumen-align-check")
        app.buttons["zumen-go-field"].tap()
        XCTAssertTrue(app.staticTexts["zumen-goal"].waitForExistence(timeout: 8), "現地で確かめるが無い")
        shotBoth("zumen-align-field")
        if app.buttons["zumen-field-pick-T-1"].waitForExistence(timeout: 3) {
            scrollUntilHittable(app.buttons["zumen-field-pick-T-1"])
            app.buttons["zumen-field-pick-T-1"].tap()
        }
        app.buttons["zumen-try"].tap()
        XCTAssertTrue(app.staticTexts["zumen-verdict"].waitForExistence(timeout: 5), "測った結果が無い")
        app.buttons["zumen-align-back"].tap()
        XCTAssertTrue(app.buttons["zumen-to-map"].waitForExistence(timeout: 5), "地図へが無い")
        app.buttons["zumen-to-map"].tap()
        XCTAssertTrue(app.staticTexts["zumen-map-overlay"].waitForExistence(timeout: 8), "地図に合わせた図面が出ない")
        shotBoth("zumen-align-map")
    }

    private func pickThreePoints() {
        for name in ["T-1", "T-2", "T-3"] {
            let pick = app.buttons["zumen-pick-\(name)"]
            XCTAssertTrue(pick.waitForExistence(timeout: 5), "\(name) が無い")
            scrollUntilHittable(pick)
            pick.tap()
            XCTAssertTrue(app.buttons["zumen-take"].waitForExistence(timeout: 3))
            app.buttons["zumen-take"].tap()
        }
    }

    private func createSite(_ name: String) {
        let measure = app.buttons["tab-measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 8))
        measure.tap()
        if app.buttons["data-back"].exists { app.buttons["data-back"].tap() }
        let site = app.buttons["open-site"]
        XCTAssertTrue(site.waitForExistence(timeout: 8), "現場管理が無い")
        site.tap()
        let field = app.textFields["basic-project-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["basic-create"].tap()
        XCTAssertTrue(app.staticTexts["site-result"].waitForExistence(timeout: 5))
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

    private func scrollUntilHittable(_ element: XCUIElement) {
        var tries = 0
        while element.exists && !element.isHittable && tries < 6 {
            app.swipeUp()
            tries += 1
        }
    }

    private func shotBoth(_ stem: String) {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad {
            setOrientation(.portrait)
            shot("\(stem)-ipad-portrait")
            setOrientation(.landscapeLeft)
            shot("\(stem)-ipad-landscape")
            setOrientation(.portrait)
        } else {
            shot("\(stem)-iphone")
        }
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

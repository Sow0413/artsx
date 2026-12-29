import UIKit
import XCTest

/// データ管理のサーバー送信。モックだけで、本番へは送らない。
final class ZumenSendUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLedgerShowsServerSendButton() {
        launchApp()
        openPreparedLedger()
        assertSendButton()
        shotBoth("zumen-send")
        app.buttons["zumen-send"].tap()
        let confirm = app.staticTexts["zumen-confirm-text"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8), "送る前の確認が無い")
        XCTAssertTrue(confirm.label.contains("サーバーへ送ります"), "確認の文が \(confirm.label)")
        XCTAssertTrue(app.staticTexts["zumen-destination"].waitForExistence(timeout: 5), "送り先の表示が無い")
        XCTAssertEqual(app.staticTexts["zumen-destination"].label, "サーバーの、この端末専用の置き場に送ります。")
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 5), "送るが無い")
        XCTAssertTrue(app.buttons["zumen-cancel"].waitForExistence(timeout: 5), "やめるが無い")
        shotBoth("zumen-confirm")
        app.buttons["zumen-cancel"].tap()
    }

    func testSharedSiteCanChooseDeviceOnly() {
        launchApp(extra: ["-zumenSharedSitePreview"])
        openPreparedLedger()
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.staticTexts["zumen-confirm-text"].waitForExistence(timeout: 8), "送る前の確認が無い")
        XCTAssertEqual(app.staticTexts["zumen-destination"].label, "共有の現場へ送ります。")
        XCTAssertTrue(app.buttons["zumen-device-only"].waitForExistence(timeout: 5), "端末専用の選択が無い")
        shotBoth("zumen-shared-destination")
        app.buttons["zumen-device-only"].tap()
        XCTAssertEqual(app.staticTexts["zumen-destination"].label, "サーバーの、この端末専用の置き場に送ります。")
        XCTAssertFalse(app.buttons["zumen-device-only"].exists, "選んだあとも端末専用のボタンが残っている")
        shotBoth("zumen-device-only-destination")
        app.buttons["zumen-cancel"].tap()
    }

    func testSendingScreen() {
        launchApp(extra: ["-zumenSendMockSlow"])
        openPreparedLedger()
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 8), "送るが無い")
        app.buttons["zumen-send-confirm"].tap()
        let progress = app.staticTexts["zumen-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 8), "送信中の表示が無い")
        XCTAssertTrue(progress.label.contains("送っています"), "送信中の文が \(progress.label)")
        shotBoth("zumen-sending", sending: true)
        app.buttons["zumen-cancel-send"].tap()
    }

    func testDoneAndImportScreens() {
        launchApp()
        openPreparedLedger()
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 8), "送るが無い")
        app.buttons["zumen-send-confirm"].tap()
        let done = app.staticTexts["zumen-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8), "送り終わりの表示が無い")
        XCTAssertTrue(done.label.contains("送りました"), "終わりの文が \(done.label)")
        XCTAssertTrue(app.staticTexts["zumen-returned-count"].waitForExistence(timeout: 5), "返ってきた点数が無い")
        XCTAssertTrue(app.staticTexts["zumen-returned-height"].waitForExistence(timeout: 5), "高さの種類が無い")
        XCTAssertTrue(app.buttons["zumen-import-book"].waitForExistence(timeout: 5), "座標簿に入れるが無い")
        XCTAssertTrue(app.buttons["zumen-close"].waitForExistence(timeout: 5), "閉じるが無い")
        scrollUntilHittable(app.buttons["zumen-close"])
        XCTAssertTrue(app.buttons["zumen-close"].isHittable, "閉じるが押せない")
        XCTAssertTrue(app.buttons["zumen-align-after-send"].waitForExistence(timeout: 5), "図面の位置を合わせるが無い")
        shotBoth("zumen-done")
        app.buttons["zumen-import-book"].tap()
        XCTAssertTrue(
            app.staticTexts["zumen-choose-zone"].waitForExistence(timeout: 5) || app.staticTexts["zumen-list-notice"].waitForExistence(timeout: 5),
            "取り込みの結果が無い"
        )
        if app.staticTexts["zumen-choose-zone"].exists {
            tapZone(8)
        }
        let notice = app.staticTexts["zumen-list-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "取り込みの知らせが無い")
        XCTAssertTrue(notice.label.contains("入れました"), "取り込みの文が \(notice.label)")
        let importGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["zumen-import-book"]
        )
        XCTAssertEqual(XCTWaiter().wait(for: [importGone], timeout: 5), .completed, "同じ一覧を二重に入れられる")
        XCTAssertTrue(app.buttons["zumen-see-map"].waitForExistence(timeout: 5), "地図で見るが無い")
        XCTAssertTrue(app.buttons["zumen-close"].waitForExistence(timeout: 5), "取り込んだあと閉じるが無い")
        scrollUntilHittable(app.buttons["zumen-close"])
        XCTAssertTrue(app.buttons["zumen-close"].isHittable, "取り込んだあと閉じるが押せない")
        shotBoth("zumen-imported")
        app.buttons["zumen-close"].tap()
        XCTAssertTrue(app.staticTexts["zumen-section"].waitForExistence(timeout: 5), "閉じたあとデータ管理に戻らない")
    }

    func testLegacyServerKeepsPlainDoneScreen() {
        launchApp(extra: ["-zumenSendMockNoList"])
        openPreparedLedger()
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 8))
        app.buttons["zumen-send-confirm"].tap()
        let done = app.staticTexts["zumen-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8), "送り終わりの表示が無い")
        XCTAssertTrue(done.label.contains("送りました"), "終わりの文が \(done.label)")
        XCTAssertFalse(app.buttons["zumen-import-book"].exists, "古いサーバーなのに取り込みが出ている")
        XCTAssertFalse(app.staticTexts["zumen-returned-count"].exists, "古いサーバーなのに一覧が出ている")
        shotBoth("zumen-done-legacy")
        app.buttons["zumen-close"].tap()
    }

    func testPartialFailureScreen() {
        launchApp(extra: ["-zumenSendMockPartial"])
        openPreparedLedger()
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 8))
        app.buttons["zumen-send-confirm"].tap()
        let partial = app.staticTexts["zumen-partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 8), "一部失敗の表示が無い")
        XCTAssertTrue(partial.label.contains("送れませんでした"), "一部失敗の文が \(partial.label)")
        XCTAssertTrue(app.buttons["zumen-retry"].waitForExistence(timeout: 5), "残りを送るが無い")
        shotBoth("zumen-partial")
        app.buttons["zumen-close"].tap()
    }

    func testOfflineScreen() {
        launchApp(extra: ["-zumenSendMockOffline"])
        openPreparedLedger()
        app.buttons["zumen-send"].tap()
        XCTAssertTrue(app.buttons["zumen-send-confirm"].waitForExistence(timeout: 8))
        app.buttons["zumen-send-confirm"].tap()
        let offline = app.staticTexts["zumen-offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 8), "圏外の表示が無い")
        XCTAssertEqual(offline.label, "電波がありません。つながってから、もう一度押してください。")
        shotBoth("zumen-offline")
        app.buttons["zumen-close"].tap()
    }

    func testChildShowsCommanderNotice() {
        launchApp(extra: ["-zumenChildPreview"])
        openPreparedLedger()
        let notice = app.staticTexts["zumen-child-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 8), "子機の案内が無い")
        XCTAssertEqual(notice.label, "図面は司令塔が送ります")
        XCTAssertFalse(app.buttons["zumen-send"].exists, "子機にサーバー送信が出ている")
        XCTAssertTrue(app.buttons["zumen-child-see"].waitForExistence(timeout: 5), "司令塔の図面を見るが無い")
        shotBoth("zumen-child")
        app.buttons["zumen-child-see"].tap()
        XCTAssertTrue(app.buttons["zumen-child-map"].waitForExistence(timeout: 8), "子機の地図で見るが無い")
        shotBoth("zumen-child-drawings")
        app.buttons["zumen-child-map"].tap()
        XCTAssertTrue(app.staticTexts["zumen-map-overlay"].waitForExistence(timeout: 8), "子機の地図に図面が出ない")
    }

    private func launchApp(extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-skipStatureAsk",
            "-zumenSendFixture",
            "-zumenSendMock",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ] + extra
        app.launch()
        allowSystemPrompts()
        setOrientation(.portrait)
    }

    private func openPreparedLedger() {
        createSite("送信\(UUID().uuidString.prefix(6))")
        openLedger()
        XCTAssertTrue(app.staticTexts["zumen-section"].waitForExistence(timeout: 8), "図面・座標が無い")
    }

    private func assertSendButton() {
        let send = app.buttons["zumen-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 8), "サーバー送信が無い")
        XCTAssertTrue(send.label.contains("サーバー送信"), "ボタンの名前が \(send.label)")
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

    private func shotBoth(_ stem: String, sending: Bool = false) {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad {
            setOrientation(.portrait)
            if sending { assertSendingStillVisible() }
            shot("\(stem)-ipad-portrait")
            setOrientation(.landscapeLeft)
            if sending { assertSendingStillVisible() }
            shot("\(stem)-ipad-landscape")
            setOrientation(.portrait)
        } else {
            if sending { assertSendingStillVisible() }
            shot("\(stem)-iphone")
        }
    }

    private func scrollUntilHittable(_ element: XCUIElement) {
        var tries = 0
        while element.exists && !element.isHittable && tries < 6 {
            app.swipeUp()
            tries += 1
        }
    }

    private func tapZone(_ zone: Int) {
        let button = app.buttons["zumen-book-zone-\(zone)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(zone)系が無い")
        var tries = 0
        while !button.isHittable && tries < 8 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(button.isHittable, "\(zone)系が見えない")
        button.tap()
    }

    private func assertSendingStillVisible() {
        let progress = app.staticTexts["zumen-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 3), "撮影の直前に送信中が消えた")
        XCTAssertTrue(progress.label.contains("送っています"), "撮影の直前の文が \(progress.label)")
        XCTAssertFalse(app.staticTexts["zumen-done"].exists, "撮影の前に完了画面になった")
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

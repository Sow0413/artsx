import XCTest

/// YouTube 第2-1話の素材撮り。許可 → 地図（単独）→ RTK → 補正オフで接続、を
/// 録画で追えるよう、各画面で少し止めながら進める。試験の合否は見ない。
final class YouTubeFootageTests: XCTestCase {
    private var app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let shotDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("survey-ui-shots", isDirectory: true)

    override func setUpWithError() throws {
        continueAfterFailure = true
        try FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)
    }

    func testFootage21() {
        app.launchArguments = ["-surveyUITest", "-skipStatureAsk"]
        app.launch()
        hold(3)

        // ② 許可のダイアログ（出たものを順に撮ってから許可する）
        for index in 1...3 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 6) else { break }
            hold(2)
            shot("yt21-02-permission-\(index)")
            hold(2)
            let labels = ["Appの使用中は許可", "アプリの使用中は許可", "許可", "OK",
                          "Allow While Using App", "Allow", "OK"]
            var tapped = false
            for label in labels where alert.buttons[label].exists {
                alert.buttons[label].tap()
                tapped = true
                break
            }
            if !tapped { alert.buttons.firstMatch.tap() }
            hold(2)
        }
        let later = app.buttons["あとで"]
        if later.waitForExistence(timeout: 2) { later.tap() }

        // ④ 地図（端末の位置＝単独）
        let map = app.buttons["tab-map"]
        if map.waitForExistence(timeout: 10) { map.tap() }
        hold(10)
        shot("yt21-04-map-standalone")
        hold(2)

        // ③ RTK の画面
        let rtk = app.buttons["rtk-entry"]
        guard rtk.waitForExistence(timeout: 10) else {
            shot("yt21-xx-no-rtk-button")
            return
        }
        rtk.tap()
        _ = app.navigationBars["RTK"].waitForExistence(timeout: 8)
        hold(3)
        shot("yt21-03-rtk")
        hold(2)

        let detail = app.descendants(matching: .any)["rtk-detail"]
        if detail.waitForExistence(timeout: 5) {
            detail.tap()
            hold(2)
        }
        let toggle = app.switches["補正"]
        if toggle.waitForExistence(timeout: 5) {
            if (toggle.value as? String) == "1" {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            }
            hold(2)
            shot("yt21-03-rtk-correction-off")
        }
        app.swipeDown()
        hold(1)
        let connect = app.buttons["接続"]
        if connect.waitForExistence(timeout: 5) {
            if !connect.isHittable { app.swipeDown() }
            connect.tap()
            hold(2)
            // 接続後に Bluetooth の許可が出る場合
            let alert = springboard.alerts.firstMatch
            if alert.waitForExistence(timeout: 4) {
                hold(1)
                shot("yt21-02-permission-bluetooth")
                hold(2)
                if alert.buttons["許可"].exists { alert.buttons["許可"].tap() }
                else if alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
                else { alert.buttons.firstMatch.tap() }
            }
            hold(8)
            shot("yt21-03-rtk-after-connect")
            hold(2)
        }
        let close = app.buttons["閉じる"]
        if close.exists { close.tap() }
        hold(6)
        shot("yt21-04-map-after-rtk")
        hold(2)
    }

    private func hold(_ seconds: TimeInterval) {
        let done = expectation(description: "hold")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? screenshot.pngRepresentation.write(to: shotDirectory.appendingPathComponent("\(name).png"))
    }
}

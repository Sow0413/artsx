import XCTest

/// YouTube 第2-2話の紹介映像。単独 → 補正の設定（模擬のID・パスワード）→ FLOAT → FIX を
/// `-uitestRTKDemo` の模擬で流し、録画で追えるよう各画面で止める。試験の合否は見ない。
final class YouTubeFootage22Tests: XCTestCase {
    private var app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let shotDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("survey-ui-shots", isDirectory: true)

    override func setUpWithError() throws {
        continueAfterFailure = true
        try FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)
    }

    func testFootage22() {
        app.launchArguments = ["-surveyUITest", "-skipStatureAsk", "-uitestRTKDemo"]
        app.launch()
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 4) else { break }
            for label in ["Appの使用中は許可", "アプリの使用中は許可", "許可", "OK", "Allow While Using App", "Allow"]
            where alert.buttons[label].exists {
                alert.buttons[label].tap()
                break
            }
        }
        let later = app.buttons["あとで"]
        if later.waitForExistence(timeout: 2) { later.tap() }
        let map = app.buttons["tab-map"]
        if map.waitForExistence(timeout: 10) { map.tap() }

        // ① 単独（端末の GPS）
        hold(8)
        shot("yt22-01-standalone")
        hold(2)

        // ② 補正の設定
        let rtk = app.buttons["rtk-entry"]
        guard rtk.waitForExistence(timeout: 10) else { shot("yt22-xx-no-rtk"); return }
        rtk.tap()
        _ = app.navigationBars["RTK"].waitForExistence(timeout: 8)
        hold(3)
        shot("yt22-02-rtk")
        let detail = app.descendants(matching: .any)["rtk-detail"]
        if detail.waitForExistence(timeout: 5) { detail.tap() }
        hold(2)
        let user = app.textFields["ID"]
        for _ in 0..<6 where !(user.exists && user.isHittable) { app.swipeUp() }
        hold(2)
        shot("yt22-02-correction-settings")

        // ③ ID・パスワード（模擬の値）
        if user.exists {
            user.tap()
            hold(1)
            user.typeText("demo-user")
            hold(1)
        }
        let password = app.secureTextFields["パスワード"]
        if password.exists {
            password.tap()
            hold(1)
            password.typeText("demo1234\n")
            hold(1)
        }
        app.navigationBars["RTK"].tap()
        if app.keyboards.firstMatch.exists {
            for label in ["完了", "Done", "Return", "改行", "return"] where app.keyboards.buttons[label].exists {
                app.keyboards.buttons[label].tap()
                break
            }
        }
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        hold(2)
        shot("yt22-03-id-password")
        hold(1)

        // ④ 接続 → 単独 → FLOAT → FIX
        let connect = app.buttons["接続"]
        for _ in 0..<6 where !(connect.exists && connect.isHittable) { app.swipeDown() }
        hold(2)
        connect.tap()
        for _ in 0..<4 { app.swipeDown(); hold(0.5) }
        hold(2)
        shot("yt22-04-standalone-rtk")
        hold(5)
        shot("yt22-04-float")
        hold(2)
        let close = app.buttons["閉じる"]
        if close.exists { close.tap() }
        hold(3)
        shot("yt22-04-map-float")
        hold(10)
        shot("yt22-04-map-fix")
        hold(5)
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

import UIKit
import XCTest

/// 司令塔の作図。縦と横で、線・面積・記号を操作して撮る。
/// 探す要素の種類を先に決める。種類を順に試すと、地図の問い合わせが積み上がる。
final class CommandTowerSketchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPortraitSketchTools() throws {
        try exercise(.portrait, name: "sketch-portrait")
    }

    func testLandscapeSketchToolsKeepRoverList() throws {
        try exercise(.landscapeLeft, name: "sketch-landscape")
    }

    private var pointSpots: [String: XCUICoordinate] = [:]

    private func exercise(_ orientation: UIDeviceOrientation, name: String) throws {
        pointSpots = [:]
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-commandTowerDemo",
            "-commandTowerDemoStill",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        XCTAssertTrue(app.otherElements["advance-ready"].waitForExistence(timeout: 25), "デモが開かない")
        setOrientation(orientation, app: app)
        let fit = app.buttons["map-fit-all"]
        XCTAssertTrue(fit.waitForExistence(timeout: 8), "全体表示が無い")
        fit.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(4))

        let pad = app.otherElements["tower-sketch-pad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 8), "作図の操作が無い")
        let expand = app.buttons["tower-sketch-expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5), "作図の折りたたみが無い")
        expand.tap()
        let detail = app.scrollViews["advance-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8), "右の欄が無い")
        XCTAssertTrue(pad.frame.intersects(detail.frame), "作図の操作が右の操作欄に無い")
        let window = app.windows.firstMatch
        XCTAssertGreaterThan(pad.frame.midX, window.frame.midX, "作図の操作が右に無い")
        let bar = app.scrollViews["tower-main-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "中央下の主要ボタンが無い")
        XCTAssertLessThan(pad.frame.maxY, bar.frame.minY + 8, "作図の操作が中央下の列に入っている")
        XCTAssertGreaterThan(bar.frame.midX, window.frame.width * 0.25, "主要ボタンが中央下に無い")
        XCTAssertLessThan(bar.frame.midX, window.frame.width * 0.75, "主要ボタンが中央下に無い")

        if orientation == .landscapeLeft {
            XCTAssertTrue(app.scrollViews["advance-sidebar"].waitForExistence(timeout: 8), "横向きで左の列が無い")
            XCTAssertTrue(mark(app, "rover-mark-R01").waitForExistence(timeout: 8), "横向きで子機の印が無い")
        }

        shot(name + "-open")
        // 作図を始める前に印の位置を控える。線を足したあとは読み上げの問い合わせが止まることがある。
        for pointName in ["P1", "P2", "P5"] {
            rememberPoint(app, pointName)
        }

        let line = app.buttons["tower-sketch-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 5), "線の道具が無い")
        line.tap()
        tapPoint(app, "P1")
        tapPoint(app, "P2")
        tapPoint(app, "P5")
        let draft = app.staticTexts["tower-sketch-draft-count"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5), "作図中の点の数が無い")
        XCTAssertTrue(draft.label.contains("3"), "3点が線に入っていない: \(draft.label)")
        tapButton(app, "tower-sketch-undo")
        XCTAssertTrue(draft.label.contains("2"), "1つ戻したあと2点になっていない: \(draft.label)")
        tapButton(app, "tower-sketch-color-red")
        tapButton(app, "tower-sketch-style-dashed")
        shot(name + "-line")
        tapButton(app, "tower-sketch-complete")
        XCTAssertTrue(app.buttons["tower-sketch-delete"].waitForExistence(timeout: 5), "引いた線が残っていない")

        tapButton(app, "tower-sketch-area")
        tapPoint(app, "P1")
        tapPoint(app, "P2")
        tapPoint(app, "P5")
        XCTAssertTrue(app.staticTexts["tower-sketch-area-value"].waitForExistence(timeout: 5), "面積が出ない")
        shot(name + "-area")
        tapButton(app, "tower-sketch-complete")

        tapButton(app, "tower-sketch-symbol")
        tapPoint(app, "P1")
        let triangle = app.buttons["tower-sketch-symbol-triangle"]
        XCTAssertTrue(triangle.waitForExistence(timeout: 5), "三角の記号が無い")
        triangle.tap()
        shot(name + "-symbol")
        tapButton(app, "tower-sketch-symbol-reset")

        if orientation == .landscapeLeft {
            XCTAssertTrue(app.scrollViews["advance-sidebar"].exists, "作図のあと左の列が消えた")
            XCTAssertTrue(app.otherElements["sidebar-rovers"].exists, "作図中も左の子機一覧が見える")
        }
        tapButton(app, "tower-sketch-delete")
    }

    private func rememberPoint(_ app: XCUIApplication, _ name: String) {
        let point = mark(app, "point-mark-\(name)")
        XCTAssertTrue(point.waitForExistence(timeout: 8), "\(name) の印が無い")
        // 印の座標で押すと、押すたびに印を探し直す。線を足したあとその問い合わせが止まる。
        let window = app.windows.firstMatch
        let frame = point.frame
        let offset = CGVector(dx: frame.midX - window.frame.minX, dy: frame.midY - window.frame.minY)
        pointSpots[name] = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(offset)
    }

    private func tapPoint(_ app: XCUIApplication, _ name: String) {
        if pointSpots[name] == nil {
            rememberPoint(app, name)
        }
        pointSpots[name]?.tap()
    }

    private func tapButton(_ app: XCUIApplication, _ identifier: String) {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(identifier) が無い")
        button.tap()
    }

    /// 地図の印は other。先に exists を呼ぶと、遅い読み上げの取得で試験が止まる。
    private func mark(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.otherElements[identifier]
    }

    private func setOrientation(_ orientation: UIDeviceOrientation, app: XCUIApplication) {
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

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIApplication().screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

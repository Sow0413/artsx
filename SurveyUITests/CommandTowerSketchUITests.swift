import UIKit
import XCTest

/// 司令塔の作図。縦と横で、線・面積・記号を操作して撮る。
/// 地図の印が多いので、画面全体の木ではなく識別子と要素の種類で探す。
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

    private func exercise(_ orientation: UIDeviceOrientation, name: String) throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-commandTowerDemo",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        XCTAssertTrue(identified(app, "advance-ready", timeout: 25).exists, "デモが開かない")
        setOrientation(orientation, app: app)
        let fit = identified(app, "map-fit-all", timeout: 8)
        XCTAssertTrue(fit.exists)
        fit.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(4))

        let pad = identified(app, "tower-sketch-pad", timeout: 8)
        XCTAssertTrue(pad.exists, "作図の操作が無い")
        let expand = identified(app, "tower-sketch-expand", timeout: 5)
        XCTAssertTrue(expand.exists, "作図の折りたたみが無い")
        expand.tap()
        let detail = identified(app, "advance-detail", timeout: 8)
        XCTAssertTrue(detail.exists, "右の欄が無い")
        XCTAssertTrue(pad.frame.intersects(detail.frame), "作図の操作が右の操作欄に無い")
        let window = app.windows.firstMatch
        XCTAssertGreaterThan(pad.frame.midX, window.frame.midX, "作図の操作が右に無い")
        let bar = identified(app, "tower-main-bar", timeout: 5)
        XCTAssertTrue(bar.exists, "中央下の主要ボタンが無い")
        XCTAssertLessThan(pad.frame.maxY, bar.frame.minY + 8, "作図の操作が中央下の列に入っている")
        XCTAssertGreaterThan(bar.frame.midX, window.frame.width * 0.25, "主要ボタンが中央下に無い")
        XCTAssertLessThan(bar.frame.midX, window.frame.width * 0.75, "主要ボタンが中央下に無い")

        if orientation == .landscapeLeft {
            XCTAssertTrue(identified(app, "advance-sidebar", timeout: 8).exists, "横向きで左の列が無い")
            XCTAssertTrue(identified(app, "rover-mark-R01", timeout: 8).exists, "横向きで子機の印が無い")
        }

        shot(name + "-open")

        let line = identified(app, "tower-sketch-line", timeout: 5)
        XCTAssertTrue(line.exists)
        line.tap()
        tapPoint(app, "P1")
        tapPoint(app, "P2")
        tapPoint(app, "P5")
        let draft = identified(app, "tower-sketch-draft-count", timeout: 5)
        XCTAssertTrue(draft.exists, "作図中の点の数が無い")
        XCTAssertTrue(draft.label.contains("3"), "3点が線に入っていない: \(draft.label)")
        identified(app, "tower-sketch-undo", timeout: 5).tap()
        XCTAssertTrue(draft.label.contains("2"), "1つ戻したあと2点になっていない: \(draft.label)")
        identified(app, "tower-sketch-color-red", timeout: 5).tap()
        identified(app, "tower-sketch-style-dashed", timeout: 5).tap()
        shot(name + "-line")
        identified(app, "tower-sketch-complete", timeout: 5).tap()
        XCTAssertTrue(identified(app, "tower-sketch-delete", timeout: 5).exists, "引いた線が残っていない")

        identified(app, "tower-sketch-area", timeout: 5).tap()
        tapPoint(app, "P1")
        tapPoint(app, "P2")
        tapPoint(app, "P5")
        XCTAssertTrue(identified(app, "tower-sketch-area-value", timeout: 5).exists, "面積が出ない")
        shot(name + "-area")
        identified(app, "tower-sketch-complete", timeout: 5).tap()

        identified(app, "tower-sketch-symbol", timeout: 5).tap()
        tapPoint(app, "P1")
        let triangle = identified(app, "tower-sketch-symbol-triangle", timeout: 5)
        XCTAssertTrue(triangle.exists)
        triangle.tap()
        shot(name + "-symbol")
        identified(app, "tower-sketch-symbol-reset", timeout: 5).tap()

        if orientation == .landscapeLeft {
            XCTAssertTrue(identified(app, "advance-sidebar", timeout: 2).exists, "作図のあと左の列が消えた")
            XCTAssertTrue(identified(app, "sidebar-rovers", timeout: 2).exists, "作図中も左の子機一覧が見える")
        }
        identified(app, "tower-sketch-delete", timeout: 5).tap()
    }

    private func tapPoint(_ app: XCUIApplication, _ name: String) {
        let mark = identified(app, "point-mark-\(name)", timeout: 8)
        XCTAssertTrue(mark.exists, "\(name) の印が無い")
        mark.tap()
    }

    /// 種類を絞って探す。`.any` は地図の印まで全部の木を読むので、iPad では問い合わせが止まる。
    private func identified(_ app: XCUIApplication, _ identifier: String, timeout: TimeInterval) -> XCUIElement {
        let candidates = [
            app.buttons[identifier],
            app.otherElements[identifier],
            app.scrollViews[identifier],
            app.staticTexts[identifier],
        ]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let hit = candidates.first(where: { $0.exists }) {
                return hit
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return candidates[1]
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
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

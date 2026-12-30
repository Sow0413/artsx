import UIKit
import XCTest

/// 司令塔の作図。縦と横で、線・面積・記号を操作して撮る。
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
        XCTAssertTrue(app.descendants(matching: .any)["advance-ready"].waitForExistence(timeout: 25), "デモが開かない")
        setOrientation(orientation, app: app)
        XCTAssertTrue(app.descendants(matching: .any)["map-fit-all"].waitForExistence(timeout: 8))
        app.descendants(matching: .any)["map-fit-all"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(4))

        let pad = app.descendants(matching: .any)["tower-sketch-pad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 8), "作図の操作が無い")
        let expand = app.descendants(matching: .any)["tower-sketch-expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5), "作図の折りたたみが無い")
        expand.tap()
        let detail = app.descendants(matching: .any)["advance-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8), "右の欄が無い")
        XCTAssertTrue(pad.frame.intersects(detail.frame), "作図の操作が右の操作欄に無い")
        let window = app.windows.firstMatch
        XCTAssertGreaterThan(pad.frame.midX, window.frame.midX, "作図の操作が右に無い")
        let bar = app.descendants(matching: .any)["tower-main-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "中央下の主要ボタンが無い")
        XCTAssertLessThan(pad.frame.maxY, bar.frame.minY + 8, "作図の操作が中央下の列に入っている")
        XCTAssertGreaterThan(bar.frame.midX, window.frame.width * 0.25, "主要ボタンが中央下に無い")
        XCTAssertLessThan(bar.frame.midX, window.frame.width * 0.75, "主要ボタンが中央下に無い")

        if orientation == .landscapeLeft {
            let sidebar = app.descendants(matching: .any)["advance-sidebar"]
            XCTAssertTrue(sidebar.waitForExistence(timeout: 8), "横向きで左の列が無い")
            XCTAssertTrue(app.descendants(matching: .any)["rover-mark-R01"].waitForExistence(timeout: 8), "横向きで子機の印が無い")
        }

        shot(name + "-open")

        XCTAssertTrue(app.descendants(matching: .any)["tower-sketch-line"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["tower-sketch-line"].tap()
        tapPoint(app, "P1")
        tapPoint(app, "P2")
        tapPoint(app, "P5")
        let draft = app.descendants(matching: .any)["tower-sketch-draft-count"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5), "作図中の点の数が無い")
        XCTAssertTrue(draft.label.contains("3"), "3点が線に入っていない: \(draft.label)")
        app.descendants(matching: .any)["tower-sketch-undo"].tap()
        XCTAssertTrue(draft.label.contains("2"), "1つ戻したあと2点になっていない: \(draft.label)")
        app.descendants(matching: .any)["tower-sketch-color-red"].tap()
        app.descendants(matching: .any)["tower-sketch-style-dashed"].tap()
        shot(name + "-line")
        app.descendants(matching: .any)["tower-sketch-complete"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["tower-sketch-delete"].waitForExistence(timeout: 5), "引いた線が残っていない")

        app.descendants(matching: .any)["tower-sketch-area"].tap()
        tapPoint(app, "P1")
        tapPoint(app, "P2")
        tapPoint(app, "P5")
        XCTAssertTrue(app.descendants(matching: .any)["tower-sketch-area-value"].waitForExistence(timeout: 5), "面積が出ない")
        shot(name + "-area")
        app.descendants(matching: .any)["tower-sketch-complete"].tap()

        app.descendants(matching: .any)["tower-sketch-symbol"].tap()
        tapPoint(app, "P1")
        XCTAssertTrue(app.descendants(matching: .any)["tower-sketch-symbol-triangle"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["tower-sketch-symbol-triangle"].tap()
        shot(name + "-symbol")
        app.descendants(matching: .any)["tower-sketch-symbol-reset"].tap()

        if orientation == .landscapeLeft {
            XCTAssertTrue(app.descendants(matching: .any)["advance-sidebar"].exists, "作図のあと左の列が消えた")
            XCTAssertTrue(app.descendants(matching: .any)["sidebar-rovers"].exists, "作図中も左の子機一覧が見える")
        }
        app.descendants(matching: .any)["tower-sketch-delete"].tap()
    }

    private func tapPoint(_ app: XCUIApplication, _ name: String) {
        let mark = app.descendants(matching: .any)["point-mark-\(name)"]
        XCTAssertTrue(mark.waitForExistence(timeout: 8), "\(name) の印が無い")
        mark.tap()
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

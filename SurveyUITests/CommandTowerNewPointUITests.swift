import UIKit
import XCTest

/// デモの司令塔で、右の列から新点観測を始め、地図に仮の点を置き、子機へ送る。
final class CommandTowerNewPointUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPlaceSendAndKeepName() throws {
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
        XCUIDevice.shared.orientation = .landscapeLeft
        let detail = app.descendants(matching: .any)["advance-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8), "右の操作欄が出ない")
        let start = app.descendants(matching: .any)["new-point-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8), "右に新点観測が無い")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any)["new-point-panel"].waitForExistence(timeout: 6), "右に新点の操作が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["rover-mark-R01"].waitForExistence(timeout: 8), "開始直後に子機の矢印が出ない")
        // 航空写真のタイルが揃うまで待ってから撮る。
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        shot("new-point-ready")

        let map = app.descendants(matching: .any)["command-tower-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 6), "地図が無い")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.48)).tap()
        let pending = app.descendants(matching: .any)["new-point-pending-name"]
        if !pending.waitForExistence(timeout: 4) {
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.55)).tap()
        }
        XCTAssertTrue(pending.waitForExistence(timeout: 6), "仮の点が右に出ない")
        shot("new-point-placed")

        let rover = app.descendants(matching: .any)["new-point-rover-R01"]
        XCTAssertTrue(rover.waitForExistence(timeout: 5), "右に子機の選択が無い")
        rover.tap()
        let send = app.descendants(matching: .any)["new-point-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 4), "ここを測ってが無い")
        send.tap()
        let message = app.descendants(matching: .any)["new-point-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 8), "送信の結果が出ない")
        shot("new-point-sent")

        let mark = app.descendants(matching: .any)["point-mark-NP1"]
        XCTAssertTrue(mark.waitForExistence(timeout: 8), "地図に NP1 が出ない")
        // 子機が歩き、仮の位置からずれて測っても、同じ名前のまま実測へ置き換わる。
        let measured = app.descendants(matching: .any)["point-row-NP1"]
        XCTAssertTrue(measured.waitForExistence(timeout: 20), "点の列に NP1 が無い")
        measured.tap()
        let phase = app.descendants(matching: .any)["point-detail-newpoint"]
        let deadline = Date().addingTimeInterval(150)
        var settled = false
        while Date() < deadline {
            if phase.exists, phase.label.contains("実測") { settled = true; break }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssertTrue(settled, "実測に置き換わらない（\(phase.exists ? phase.label : "表示なし")）")
        XCTAssertTrue(app.descendants(matching: .any)["point-detail-name"].label.contains("NP1"))
        shot("new-point-measured")
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

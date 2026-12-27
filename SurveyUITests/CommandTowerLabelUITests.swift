import XCTest

/// iPad 司令塔で、測った名前の補助表示と、ラベルの無い点の従来表示を見る。
final class CommandTowerLabelUITests: XCTestCase {
    func testMeasuredLabelAndLegacyPoint() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-commandTowerPreview",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["advance-ready"].waitForExistence(timeout: 25), "合成の現場が開かない")

        // 縦置きでは左の点の列が出ない。地図の印を押して詳しい所を開く。
        let labeled = app.descendants(matching: .any)["point-mark-P1"]
        XCTAssertTrue(labeled.waitForExistence(timeout: 8), "P1 が無い")
        labeled.tap()
        let note = app.descendants(matching: .any)["measured-label-detail"]
        XCTAssertTrue(note.waitForExistence(timeout: 8), "測った名前が出ない")
        XCTAssertTrue(note.label.contains("測った名前 K6（2号機）"), "補助表示が \(note.label)")
        shot(app, "tower-label-p1")

        let plain = app.descendants(matching: .any)["point-mark-P2"]
        XCTAssertTrue(plain.waitForExistence(timeout: 5), "P2 が無い")
        plain.tap()
        XCTAssertTrue(app.staticTexts["P2"].waitForExistence(timeout: 5), "ラベルの無い点の点名が出ない")
        XCTAssertFalse(app.descendants(matching: .any)["measured-label-detail"].waitForExistence(timeout: 2), "ラベルの無い点に補助表示が出た")
        shot(app, "tower-label-p2")

        XCUIDevice.shared.orientation = .landscapeLeft
        let sidebarNote = app.descendants(matching: .any)["measured-label-P1"]
        if app.descendants(matching: .any)["advance-sidebar"].waitForExistence(timeout: 5) {
            XCTAssertTrue(sidebarNote.waitForExistence(timeout: 5), "左の列に測った名前が出ない")
            XCTAssertTrue(sidebarNote.label.contains("測った名前 K6（2号機）"), "左の補助表示が \(sidebarNote.label)")
            XCTAssertFalse(app.descendants(matching: .any)["measured-label-P2"].exists, "ラベルの無い点の左の列に補助表示が出た")
            shot(app, "tower-label-sidebar")
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("survey-ui-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
    }
}

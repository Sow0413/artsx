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

        let labeled = app.descendants(matching: .any)["point-mark-P1"]
        XCTAssertTrue(labeled.waitForExistence(timeout: 8), "P1 が無い")
        labeled.tap()
        let note = app.descendants(matching: .any)["measured-label-detail"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), "測った名前が出ない")
        XCTAssertEqual(note.label, "測った名前 K6（2号機）")
        shot(app, "tower-label-p1")

        let plain = app.descendants(matching: .any)["point-mark-P2"]
        XCTAssertTrue(plain.waitForExistence(timeout: 5), "P2 が無い")
        plain.tap()
        XCTAssertTrue(app.staticTexts["P2"].waitForExistence(timeout: 5), "ラベルの無い点の点名が出ない")
        XCTAssertFalse(app.descendants(matching: .any)["measured-label-detail"].exists, "ラベルの無い点に補助表示が出た")
        shot(app, "tower-label-p2")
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

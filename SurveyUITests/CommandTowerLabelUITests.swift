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

        // 縦置きでは左の列が出ず、右の板が地図の印に重なることがある。横置きで点を選ぶ。
        XCUIDevice.shared.orientation = .landscapeLeft
        let sidebar = app.descendants(matching: .any)["advance-sidebar"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 8), "横置きで点の列が出ない")

        let labeled = app.descendants(matching: .any)["point-row-P1"]
        XCTAssertTrue(labeled.waitForExistence(timeout: 8), "P1 の行が無い")
        labeled.tap()
        let note = app.descendants(matching: .any)["measured-label-detail"]
        XCTAssertTrue(note.waitForExistence(timeout: 8), "測った名前が出ない")
        XCTAssertTrue(note.label.contains("測った名前 K6（2号機）"), "補助表示が \(note.label)")
        let sidebarNote = app.staticTexts["measured-label-P1"]
        XCTAssertTrue(sidebarNote.waitForExistence(timeout: 5), "左の列に測った名前が出ない")
        XCTAssertTrue(sidebarNote.label.contains("測った名前 K6（2号機）"), "左の補助表示が \(sidebarNote.label)")
        shot(app, "tower-label-p1")

        let plain = app.descendants(matching: .any)["point-row-P2"]
        XCTAssertTrue(plain.waitForExistence(timeout: 5), "P2 の行が無い")
        reveal(plain, in: sidebar)
        plain.tap()
        let detail = app.descendants(matching: .any)["advance-detail"]
        let detailName = detail.descendants(matching: .any)["point-detail-name"]
        XCTAssertTrue(detailName.waitForExistence(timeout: 5), "ラベルの無い点の点名が出ない")
        XCTAssertTrue(detailName.label.contains("P2"), "詳しい所の点名が \(detailName.label)")
        XCTAssertFalse(detail.descendants(matching: .any)["measured-label-detail"].waitForExistence(timeout: 2), "ラベルの無い点に補助表示が出た")
        XCTAssertFalse(app.staticTexts["measured-label-P2"].exists, "ラベルの無い点の左の列に補助表示が出た")
        shot(app, "tower-label-p2")
    }

    private func reveal(_ element: XCUIElement, in sidebar: XCUIElement) {
        for _ in 0..<4 {
            if element.exists && element.isHittable { return }
            sidebar.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "P2 の行が押せる位置に来ない")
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

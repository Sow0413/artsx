import UIKit
import XCTest

/// 13インチと 11インチの iPad で、司令塔の縦横を撮る。
final class CommandTowerLayoutTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 向きの戻しはシミュレーターの確認待ちで試験全体を落とすことがある。
    /// 次の試験は起動してから向きを合わせるので、ここでは触らない。

    func testPortrait() throws {
        try exercise(.portrait, name: "portrait")
    }

    func testLandscape() throws {
        try exercise(.landscapeLeft, name: "landscape")
    }

    private func exercise(_ orientation: UIDeviceOrientation, name: String) throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-surveyUITest",
            "-commandTowerPreview",
            "-skipStatureAsk",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
        ]
        // 向きは起動してから変える。アプリが前に無い時に向きを変えると、シミュレーターが確認を返さず止まる。
        // 起動直後は合成の現場の読み込みでメインが詰まり、回転の確認がタイムアウトすることがあるので、先に画面の用意を待つ。
        app.launch()
        let ready = app.descendants(matching: .any)["advance-ready"]
        XCTAssertTrue(ready.waitForExistence(timeout: 25), "合成の現場が開かない")
        setOrientation(orientation, app: app)
        let landscape = name == "landscape"
        add(uprightAttachment(name: "\(name)-opened", landscape: landscape))

        let map = app.descendants(matching: .any)["advance-map"]
        let rtk = app.descendants(matching: .any)["rtk-entry"]
        let gsi = app.descendants(matching: .any)["gsi-attribution"]
        let detail = app.descendants(matching: .any)["advance-detail"]
        XCTAssertTrue(rtk.waitForExistence(timeout: 15), "RTK ボタンが出ない")
        XCTAssertTrue(gsi.waitForExistence(timeout: 10), "出典が出ない")
        XCTAssertTrue(detail.waitForExistence(timeout: 8), "詳しい所が出ない")
        _ = map.waitForExistence(timeout: 2)

        let window = app.windows.firstMatch
        if landscape {
            XCTAssertGreaterThan(window.frame.width, window.frame.height, "横置きになっていない")
        } else {
            XCTAssertGreaterThan(window.frame.height, window.frame.width, "縦置きになっていない")
        }

        var measuredMap = rtk.frame.maxX
        if map.exists, map.frame.width > measuredMap { measuredMap = map.frame.width }
        if detail.exists, detail.frame.width > 40, detail.frame.width < window.frame.width * 0.55 {
            let beside = window.frame.width - detail.frame.width
            if beside > measuredMap { measuredMap = beside }
            XCTAssertGreaterThan(measuredMap, detail.frame.width, "地図が詳しい所より狭い")
        }
        XCTAssertGreaterThan(measuredMap, window.frame.width * 0.42, "地図が画面の主になっていない \(measuredMap) / \(window.frame.width)")

        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "iPad"
        let safe = device.replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        add(uprightAttachment(name: "\(safe)-\(name)", landscape: landscape))

        XCTAssertLessThan(gsi.frame.height, rtk.frame.height, "出典の文字が RTK ボタン以上に大きい")
        let legend = app.descendants(matching: .any)["map-legend"]
        XCTAssertTrue(legend.waitForExistence(timeout: 5))
        XCTAssertLessThan(legend.frame.height, rtk.frame.height, "凡例が RTK ボタンより大きい")
        let mode = app.descendants(matching: .any)["map-mode-map"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertEqual(mode.frame.height, rtk.frame.height, accuracy: 3, "地図の切替が RTK ボタンと違う高さ")
        XCTAssertGreaterThan(rtk.frame.width, 32, "RTK ボタンが潰れている")
        XCTAssertLessThan(rtk.frame.width, 96, "RTK ボタンが基準より大きい")
        XCTAssertLessThanOrEqual(rtk.frame.height, 46, "RTK ボタンが基準より高い")

        XCTAssertTrue(app.descendants(matching: .any)["point-mark-P1"].waitForExistence(timeout: 5))
        let r03 = app.descendants(matching: .any)["rover-mark-R03"]
        XCTAssertTrue(r03.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["rover-mark-R01"].waitForExistence(timeout: 5))
        if detail.frame.width > 40 {
            XCTAssertFalse(r03.frame.intersects(detail.frame), "R03 の印が詳しい所と重なっている")
            let verticallyOverlaps = r03.frame.maxY > detail.frame.minY && r03.frame.minY < detail.frame.maxY
            if verticallyOverlaps {
                XCTAssertLessThanOrEqual(r03.frame.maxX, detail.frame.minX + 1, "R03 の印が詳しい所の下に入っている")
            }
            XCTAssertLessThan(detail.frame.maxY, window.frame.maxY - 20, "詳しい所が画面の下まで伸びている")
            XCTAssertLessThan(detail.frame.height, window.frame.height * 0.72, "詳しい所が中身の高さで止まっていない")
        }

        let review = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "FLOAT"))
        XCTAssertTrue(review.firstMatch.waitForExistence(timeout: 5), "採否の列が出ていない")
        // 採否待ちの観測ごとに理由文が出るので、同じ印の要素は複数ある。全部が欄に収まるかを見る。
        let hints = app.descendants(matching: .any).matching(identifier: "review-reason-hint")
        if hints.firstMatch.waitForExistence(timeout: 3), detail.exists {
            for index in 0..<hints.count {
                let hint = hints.element(boundBy: index)
                XCTAssertGreaterThanOrEqual(hint.frame.minX, detail.frame.minX - 1, "理由文の左が切れている")
                XCTAssertLessThanOrEqual(hint.frame.maxX, detail.frame.maxX + 1, "理由文の右端が切れている")
            }
        }

        let join = app.buttons["参加 QR"]
        XCTAssertTrue(join.waitForExistence(timeout: 5), "参加 QR が無い")
        XCTAssertTrue(join.isHittable, "参加 QR に届かない")
        let bar = app.descendants(matching: .any)["tower-main-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "中央下の主要ボタンが無い")
        if landscape {
            let sidebar = app.descendants(matching: .any)["advance-sidebar"]
            XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "横置きで左の欄が出ていない")
            assertLandscapeRoversVisible(in: app, join: join, window: window)
        } else {
            XCTAssertFalse(app.descendants(matching: .any)["advance-sidebar"].exists, "縦置きで左が畳んでいない")
            let viewing = app.descendants(matching: .any)["tower-open-viewing"]
            XCTAssertTrue(viewing.waitForExistence(timeout: 5), "縦置きで見る入口が無い")
            viewing.tap()
            XCTAssertTrue(app.descendants(matching: .any)["advance-sidebar"].waitForExistence(timeout: 5), "縦置きで見る情報が開かない")
        }

        let leave = app.descendants(matching: .any)["command-leave-field"]
        let leaveByLabel = app.buttons["現場の画面へ戻る"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5) || leaveByLabel.waitForExistence(timeout: 2), "現場へ戻るボタンが無い")
    }

    /// 横置きでは、左欄の子機 R01〜R04 と R04 の「受信なし」が、スクロール前に画面内へ収まること。
    /// 地図上の R04 の印だけでは通さない。
    private func assertLandscapeRoversVisible(in app: XCUIApplication, join: XCUIElement, window: XCUIElement) {
        let sidebar = app.descendants(matching: .any).matching(identifier: "advance-sidebar").firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "左欄が出ていない")
        let buttonsTop = join.frame.minY
        for no in ["R01", "R02", "R03", "R04"] {
            let row = sidebar.descendants(matching: .any).matching(identifier: "rover-row-\(no)").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "左欄に \(no) が無い")
            XCTAssertTrue(row.frame.intersects(sidebar.frame), "\(no) が左欄の外")
            XCTAssertGreaterThanOrEqual(row.frame.minY, sidebar.frame.minY - 1, "\(no) が左欄より上")
            XCTAssertLessThanOrEqual(row.frame.maxY, buttonsTop + 1, "\(no) が下のボタンに隠れている")
            XCTAssertGreaterThanOrEqual(row.frame.minX, window.frame.minX - 1, "\(no) が画面の左外")
            XCTAssertLessThanOrEqual(row.frame.maxX, sidebar.frame.maxX + 1, "\(no) が左欄より右")
            XCTAssertGreaterThan(row.frame.height, 8, "\(no) の行が潰れている")
        }
        let silent = sidebar.descendants(matching: .any).matching(identifier: "rover-silent-R04").firstMatch
        XCTAssertTrue(silent.waitForExistence(timeout: 5), "左欄の R04 に受信なしが無い")
        XCTAssertTrue(silent.frame.intersects(sidebar.frame), "受信なしが左欄の外")
        XCTAssertLessThanOrEqual(silent.frame.maxY, buttonsTop + 1, "受信なしが下のボタンに隠れている")
        XCTAssertTrue(silent.frame.intersects(window.frame), "受信なしが画面外")
        let r04 = sidebar.descendants(matching: .any).matching(identifier: "rover-row-R04").firstMatch
        XCTAssertTrue(r04.frame.contains(CGPoint(x: silent.frame.midX, y: silent.frame.midY))
                      || r04.frame.intersects(silent.frame), "受信なしが R04 の行に付いていない")
        XCTAssertLessThan(sidebar.frame.height, window.frame.height - 70, "左欄が中身より下まで伸びている")
        for no in ["R01", "R02", "R03", "R04"] {
            let row = sidebar.descendants(matching: .any).matching(identifier: "rover-row-\(no)").firstMatch
            let clipped = row.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "…"))
            XCTAssertEqual(clipped.count, 0, "\(no) の行の文字が途中で切れている")
        }
    }

    /// 回転の確認が一度遅れても、画面の幅と高さで向きを確かめてから進む。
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

    private func uprightAttachment(name: String, landscape: Bool) -> XCTAttachment {
        let image = XCUIScreen.main.screenshot().image
        let upright = landscape ? image.turnedUprightLandscape() : image
        let shot = XCTAttachment(image: upright, quality: .original)
        shot.name = name
        shot.lifetime = .keepAlways
        return shot
    }
}

private extension UIImage {
    func turnedUprightLandscape() -> UIImage {
        let flat = flattened()
        guard flat.size.height > flat.size.width else { return flat }
        let out = CGSize(width: flat.size.height, height: flat.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = flat.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: out, format: format).image { ctx in
            ctx.cgContext.translateBy(x: out.width / 2, y: out.height / 2)
            ctx.cgContext.rotate(by: -.pi / 2)
            ctx.cgContext.translateBy(x: -flat.size.width / 2, y: -flat.size.height / 2)
            flat.draw(in: CGRect(origin: .zero, size: flat.size))
        }
    }

    func flattened() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

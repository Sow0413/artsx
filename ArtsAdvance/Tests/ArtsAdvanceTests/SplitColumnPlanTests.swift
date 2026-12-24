import XCTest
@testable import ArtsAdvance

/// 12.9/13 インチと 10 インチ級の論理ポイントで、地図が一番広いことと、縦置きで左が畳むこと。
final class SplitColumnPlanTests: XCTestCase {
    func testLargeLandscapeKeepsMapWidest() {
        for size in [(1366.0, 1024.0), (1376.0, 1032.0)] {
            let plan = SplitColumnPlan.make(width: size.0, height: size.1)
            XCTAssertTrue(plan.showsSidebar, "\(size) は3列")
            let map = plan.mapWidth(screenWidth: size.0)
            XCTAssertGreaterThan(map, plan.sidebarIdeal)
            XCTAssertGreaterThan(map, plan.detailIdeal)
            XCTAssertGreaterThan(map, size.0 * 0.55)
            XCTAssertLessThan(plan.sidebarMax + plan.detailMax, size.0)
            XCTAssertLessThan(plan.sidebarMin + plan.detailMin + plan.contentMin, size.0)
        }
    }

    func testTenAndElevenInchLandscapeStaysThreeColumns() {
        // 10.2" 横 1080、10.9" 横 1180、11" 横 1194、Air 11" 横 1180。
        for width in [1080.0, 1180.0, 1194.0] {
            let plan = SplitColumnPlan.make(width: width, height: 820)
            XCTAssertTrue(plan.showsSidebar, "\(width) は3列のまま")
            XCTAssertLessThanOrEqual(plan.sidebarMax, 224, "10インチ級の左は細く")
            XCTAssertGreaterThanOrEqual(plan.detailIdeal, 260, "採否の列は文が収まる")
            XCTAssertLessThanOrEqual(plan.detailMax, 292)
            let map = plan.mapWidth(screenWidth: width)
            XCTAssertGreaterThan(map, plan.sidebarIdeal)
            XCTAssertGreaterThan(map, plan.detailIdeal)
            XCTAssertGreaterThan(map, width * 0.58)
            XCTAssertLessThan(plan.sidebarMax + plan.detailMax, width)
        }
    }

    func testPortraitCollapsesSidebar() {
        // 12.9 縦 1024×1366、13" 縦 1032×1376、10.9 縦 820×1180、10.2 縦 810×1080、11" 縦 834×1194。
        let portraits = [
            (1024.0, 1366.0),
            (1032.0, 1376.0),
            (834.0, 1194.0),
            (820.0, 1180.0),
            (810.0, 1080.0),
        ]
        for size in portraits {
            let plan = SplitColumnPlan.make(width: size.0, height: size.1)
            XCTAssertFalse(plan.showsSidebar, "\(size) は左を畳む")
            let map = plan.mapWidth(screenWidth: size.0)
            XCTAssertGreaterThan(map, plan.detailIdeal)
            XCTAssertGreaterThan(map, size.0 * 0.68)
            XCTAssertLessThan(plan.detailMin + plan.contentMin, size.0)
            XCTAssertGreaterThanOrEqual(plan.plotTrailingInset, plan.detailIdeal)
            if size.0 < 1_000 {
                XCTAssertGreaterThanOrEqual(plan.detailIdeal, 248, "11インチ縦は理由文が収まる幅")
            }
        }
    }

    func testNarrowLandscapeDoesNotForceThreeColumns() {
        let plan = SplitColumnPlan.make(width: 900, height: 700)
        XCTAssertFalse(plan.showsSidebar)
    }

    func testLargePadUsesWiderSideColumnsThanTenInch() {
        let large = SplitColumnPlan.make(width: 1366, height: 1024)
        let ten = SplitColumnPlan.make(width: 1080, height: 810)
        XCTAssertGreaterThan(large.sidebarIdeal, ten.sidebarIdeal)
        XCTAssertGreaterThan(large.detailIdeal, ten.detailIdeal)
    }
}

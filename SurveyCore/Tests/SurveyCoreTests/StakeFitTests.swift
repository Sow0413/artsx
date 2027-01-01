import Foundation
import XCTest
@testable import SurveyCore

final class StakeFitTests: XCTestCase {
    func testThreeStakesLockScaleAndShowDistances() {
        let zone = 7
        let pairs = [
            stake("K1", drawing: PlanarPoint(x: 0, y: 0), north: 0, east: 0, zone: zone),
            stake("K2", drawing: PlanarPoint(x: 10, y: 0), north: 0, east: 10, zone: zone),
            stake("K3", drawing: PlanarPoint(x: 10, y: 8), north: 8, east: 10, zone: zone),
        ]
        let found = StakeFit.compare(pairs: pairs, zone: zone, basis: .ground)
        XCTAssertNotNil(found)
        XCTAssertEqual(found?.fit.transform.scale ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(found?.edges.count, 3)
        XCTAssertTrue(StakeFit.line(found!.edges[0]).contains("図面"))
        XCTAssertGreaterThanOrEqual(pairs.count, StakeFit.needed)
    }

    func testTwoStakesArePreviewOnly() {
        let zone = 7
        let pairs = [
            stake("K1", drawing: PlanarPoint(x: 0, y: 0), north: 0, east: 0, zone: zone),
            stake("K2", drawing: PlanarPoint(x: 10, y: 0), north: 0, east: 10, zone: zone),
        ]
        let found = StakeFit.compare(pairs: pairs, zone: zone, basis: .ground)
        XCTAssertEqual(found?.remarks.first?.contains("2点だけ"), true)
        XCTAssertLessThan(pairs.count, StakeFit.needed)
    }

    func testCSVNameEndingInA01IsNotSIMA() {
        let csv = Data("点名,北,東\n測点A01,1,2\nT2,3,4\n".utf8)
        XCTAssertFalse(CoordinateExchange.looksLikeSIMA(String(data: csv, encoding: .utf8)!, filename: "点.csv"))
        let parsed = CoordinateExchange.parse(data: csv, filename: "点.csv", zone: 7)
        XCTAssertEqual(parsed.map(\.name), ["測点A01", "T2"])
        let sima = Data("A01,1,T1,0,0,0\n".utf8)
        XCTAssertTrue(CoordinateExchange.looksLikeSIMA(String(data: sima, encoding: .utf8)!, filename: "点.csv"))
        XCTAssertEqual(CoordinateExchange.parse(data: sima, filename: "点.sima", zone: 7).map(\.name), ["T1"])
        let named = Data("点名,北,東\nA01,1,2\nT2,3,4\n".utf8)
        XCTAssertFalse(CoordinateExchange.looksLikeSIMA(String(data: named, encoding: .utf8)!, filename: "点.csv"))
        XCTAssertEqual(CoordinateExchange.parse(data: named, filename: "点.csv", zone: 7).map(\.name), ["A01", "T2"])
    }

    func testPointSheetOverlayDrawsEachStake() {
        let zone = 7
        let document = StakeFit.pointSheet([
            ("K1", 0, 0),
            ("K2", 0, 10),
            ("K3", 8, 10),
        ])
        let paths = StakeFit.overlayPaths(document: document, transform: .identity, zone: zone)
        XCTAssertEqual(paths.count, 6)
        XCTAssertTrue(paths.allSatisfy { $0.coordinates.count >= 2 })
    }

    func testChildStoreClearsOtherSites() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try ZumenChildStore.savePack(Data(#"{"katachi":1,"genba":"S-a","han":"1","zumen":[{"ichi":7,"zumen":1,"na":"平面.dxf","kei":7}]}"#.utf8), site: "S-aaaaaaaaaaaa", at: root)
        try ZumenChildStore.saveLines(Data(#"{"sen":[[136.9,35.1,136.91,35.1]],"en":[],"ten":[],"habuita":0}"#.utf8), site: "S-aaaaaaaaaaaa", ichi: 7, at: root)
        XCTAssertEqual(ZumenChildStore.overlayPaths(site: "S-aaaaaaaaaaaa", at: root).count, 1)
        ZumenChildStore.keepOnly(site: "S-bbbbbbbbbbbb", at: root)
        XCTAssertTrue(ZumenChildStore.overlayPaths(site: "S-aaaaaaaaaaaa", at: root).isEmpty)
    }

    private func stake(_ name: String, drawing: PlanarPoint, north: Double, east: Double, zone: Int) -> StakePair {
        let geo = PlaneRectangular.inverse(northingMeters: north, eastingMeters: east, zone: zone)!
        return StakePair(drawing: drawing, name: name, latitude: geo.latitudeDegrees, longitude: geo.longitudeDegrees, height: 40)
    }
}

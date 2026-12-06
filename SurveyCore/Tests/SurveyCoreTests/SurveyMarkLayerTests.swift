import XCTest
@testable import SurveyCore

final class SurveyMarkLayerTests: XCTestCase {
    func testBookMarksStayOnTheMapWhenFarFromTheCatalog() throws {
        let catalog = [
            ControlPoint(
                id: "near",
                name: "near",
                kind: "基準点",
                latitudeDegrees: 36.0,
                longitudeDegrees: 140.0
            )
        ]
        let book = SurveyMarkLayer.marks(from: [
            CoordinateBookEntry(
                name: "shot",
                latitudeDegrees: 38.0,
                longitudeDegrees: 141.0,
                ellipsoidalHeightMeters: 12,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                satelliteCount: 12,
                fixDurationSeconds: 8,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                kind: "下見",
                source: "観測"
            )
        ])
        let drawn = SurveyMarkLayer.forMap(catalog: catalog, book: book)
        XCTAssertEqual(drawn.map(\.name), ["near", "shot"])
        let shot = try XCTUnwrap(drawn.first { $0.name == "shot" })
        XCTAssertEqual(shot.latitudeDegrees, 38.0, accuracy: 1e-9)
        XCTAssertEqual(shot.longitudeDegrees, 141.0, accuracy: 1e-9)
        XCTAssertEqual(shot.kind, "下見")
        XCTAssertEqual(shot.ellipsoidalHeightMeters, 12)
    }

    func testBookReplacesACatalogPointWithTheSameName() {
        let catalog = [
            ControlPoint(
                id: "old",
                name: "P1",
                kind: "見本",
                latitudeDegrees: 36.0,
                longitudeDegrees: 140.0
            )
        ]
        let book = SurveyMarkLayer.marks(from: [
            CoordinateBookEntry(
                name: "P1",
                latitudeDegrees: 36.2,
                longitudeDegrees: 140.2,
                ellipsoidalHeightMeters: nil,
                horizontalAccuracyMeters: 0,
                verticalAccuracyMeters: nil,
                satelliteCount: nil,
                fixDurationSeconds: 0,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                kind: "基準点",
                source: "基準点"
            )
        ])
        let drawn = SurveyMarkLayer.forMap(catalog: catalog, book: book)
        XCTAssertEqual(drawn.count, 1)
        XCTAssertEqual(drawn[0].id, "book-P1")
        XCTAssertEqual(drawn[0].latitudeDegrees, 36.2, accuracy: 1e-9)
        XCTAssertEqual(drawn[0].longitudeDegrees, 140.2, accuracy: 1e-9)
    }

    func testOpenGroundKeepsOnlyPointsInside50km() {
        let near = ControlPoint(id: "near", name: "近点", kind: "基準点", latitudeDegrees: 43, longitudeDegrees: 141.02)
        let far = ControlPoint(id: "far", name: "遠点", kind: "基準点", latitudeDegrees: 43, longitudeDegrees: 142)
        let shown = SurveyMarkLayer.catalog([near, far], siteSelected: false, userLatitude: 43, userLongitude: 141)
        XCTAssertEqual(shown.map(\.name), ["近点"])
    }

    func testASelectedSiteKeepsAPointBeyond50km() {
        let near = ControlPoint(id: "near", name: "近点", kind: "基準点", latitudeDegrees: 43, longitudeDegrees: 141.02)
        let far = ControlPoint(id: "far", name: "遠点", kind: "基準点", latitudeDegrees: 43, longitudeDegrees: 142)
        let shown = SurveyMarkLayer.catalog([near, far], siteSelected: true, userLatitude: 43, userLongitude: 141)
        XCTAssertEqual(shown.map(\.name).sorted(), ["近点", "遠点"])
    }
}

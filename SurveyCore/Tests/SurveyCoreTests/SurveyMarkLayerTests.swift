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

    func testBookKeepsACatalogPointWithTheSameName() throws {
        let catalog = [
            ControlPoint(
                id: "old",
                name: "P1",
                kind: "見本",
                latitudeDegrees: 36.0,
                longitudeDegrees: 140.0,
                heightMeters: 10,
                heightKind: .orthometric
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
        XCTAssertEqual(drawn.count, 2)
        let control = try XCTUnwrap(drawn.first { $0.id == "old" })
        XCTAssertEqual(control.heightMeters, 10)
        XCTAssertEqual(control.latitudeDegrees, 36.0, accuracy: 1e-9)
        let observed = try XCTUnwrap(drawn.first { $0.name == "P1" && $0.id.hasPrefix("book-") })
        XCTAssertEqual(observed.latitudeDegrees, 36.2, accuracy: 1e-9)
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

    func testSameNameCatalogAndObservedBothRemain() throws {
        let catalog = [
            ControlPoint(
                id: "gsi-dk01",
                name: "dk01'",
                kind: "基準点",
                latitudeDegrees: 34.690,
                longitudeDegrees: 135.190,
                heightMeters: 42.5,
                heightKind: .orthometric
            )
        ]
        let book = SurveyMarkLayer.marks(from: [
            CoordinateBookEntry(
                name: "dk01'",
                latitudeDegrees: 34.691,
                longitudeDegrees: 135.191,
                ellipsoidalHeightMeters: 80,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                satelliteCount: 12,
                fixDurationSeconds: 8,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                kind: "観測",
                source: "観測"
            )
        ])
        let drawn = SurveyMarkLayer.forMap(catalog: catalog, book: book)
        XCTAssertEqual(drawn.count, 2)
        let control = try XCTUnwrap(drawn.first { $0.id == "gsi-dk01" })
        XCTAssertEqual(control.heightMeters, 42.5)
        XCTAssertEqual(control.latitudeDegrees, 34.690, accuracy: 1e-9)
        let observed = try XCTUnwrap(drawn.first { $0.name == "dk01'" && $0.id.hasPrefix("book-") })
        XCTAssertEqual(observed.latitudeDegrees, 34.691, accuracy: 1e-9)
        XCTAssertNotEqual(SurveyMarkLayer.markShape(control), SurveyMarkLayer.markShape(observed))
        let chosen = SurveyMarkLayer.defaultTarget(catalog: catalog, book: book, name: "dk01'", explicitBookID: nil)
        XCTAssertEqual(chosen?.id, "gsi-dk01")
        let explicit = SurveyMarkLayer.defaultTarget(catalog: catalog, book: book, name: "dk01'", explicitBookID: observed.id)
        XCTAssertEqual(explicit?.id, observed.id)
        let offset = try XCTUnwrap(SurveyMarkLayer.sameNameOffset(control: control, observed: observed, zone: 5))
        XCTAssertTrue(offset.line.contains("ΔN"))
        XCTAssertTrue(offset.line.contains("ΔE"))
        let withHeight = SurveyMarkLayer.marks(from: [
            CoordinateBookEntry(
                name: "dk01'",
                latitudeDegrees: 34.691,
                longitudeDegrees: 135.191,
                ellipsoidalHeightMeters: 80,
                orthometricHeightMeters: 43.2,
                horizontalAccuracyMeters: 0.02,
                verticalAccuracyMeters: 0.03,
                satelliteCount: 12,
                fixDurationSeconds: 8,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                kind: "観測",
                source: "観測"
            )
        ])
        let height = try XCTUnwrap(SurveyMarkLayer.sameNameOffset(control: control, observed: withHeight[0], zone: 5))
        XCTAssertEqual(height.deltaHeightMeters ?? 0, 0.7, accuracy: 0.0001)
        XCTAssertTrue(height.line.contains("ΔH"))
    }

    func testOffsetPartnerIsTheOtherKindNotAnotherControl() {
        let west = ControlPoint(id: "west", name: "1", kind: "基準点", latitudeDegrees: 34.69, longitudeDegrees: 135.19, heightMeters: 10, heightKind: .orthometric)
        let east = ControlPoint(id: "east", name: "1", kind: "基準点", latitudeDegrees: 43.0, longitudeDegrees: 141.0, heightMeters: 20, heightKind: .orthometric)
        let observed = ControlPoint(id: "book-1", name: "1", kind: "観測", latitudeDegrees: 34.6904, longitudeDegrees: 135.1904, heightMeters: 10.2, heightKind: .orthometric)
        let partner = SurveyMarkLayer.offsetPartner(of: west, among: [west, east, observed])
        XCTAssertEqual(partner?.id, "book-1")
    }

    func testACatalogPointWithAnEmptyIDStaysOnTheMap() {
        let blank = ControlPoint(id: "", name: "無名", kind: "基準点", latitudeDegrees: 34.69, longitudeDegrees: 135.19)
        let drawn = SurveyMarkLayer.forMap(catalog: [blank], book: [])
        XCTAssertEqual(drawn.count, 1)
        XCTAssertEqual(drawn[0].name, "無名")
    }

    func testDistantCatalogPointsWithTheSameNameBothRemainWhenASiteIsSelected() {
        let west = ControlPoint(id: "west-1", name: "1", kind: "基準点", latitudeDegrees: 34.69, longitudeDegrees: 135.19)
        let east = ControlPoint(id: "east-1", name: "1", kind: "基準点", latitudeDegrees: 43.0, longitudeDegrees: 141.0)
        let kept = SurveyMarkLayer.catalog([west, east], siteSelected: true, userLatitude: 34.69, userLongitude: 135.19)
        let drawn = SurveyMarkLayer.forMap(catalog: kept, book: [])
        XCTAssertEqual(Set(drawn.map(\.id)), Set(["west-1", "east-1"]))
    }
}

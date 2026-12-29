import XCTest
@testable import SurveyCore

final class PlanePolygonTests: XCTestCase {
    func testEdgeLengthIsHorizontalDistance() {
        let a = PlanePoint(northing: 0, easting: 0)
        let b = PlanePoint(northing: 3, easting: 4)
        XCTAssertEqual(PlanePolygon.edgeLengthMeters(from: a, to: b) ?? -1, 5, accuracy: 1e-9)
    }

    func testCoordinateMethodAreaOfRectangle() {
        let ring = [
            PlanePoint(northing: 0, easting: 0),
            PlanePoint(northing: 0, easting: 10),
            PlanePoint(northing: 4, easting: 10),
            PlanePoint(northing: 4, easting: 0),
        ]
        XCTAssertEqual(PlanePolygon.areaSquareMeters(ring) ?? -1, 40, accuracy: 1e-9)
        XCTAssertFalse(PlanePolygon.edgesCross(ring))
    }

    func testBowtieWarnsAndStillReturnsArea() {
        let bowtie = [
            PlanePoint(northing: 0, easting: 0),
            PlanePoint(northing: 10, easting: 10),
            PlanePoint(northing: 0, easting: 10),
            PlanePoint(northing: 10, easting: 0),
        ]
        XCTAssertTrue(PlanePolygon.edgesCross(bowtie))
        XCTAssertNotNil(PlanePolygon.areaSquareMeters(bowtie))
    }

    func testTooFewPointsHaveNoArea() {
        XCTAssertNil(PlanePolygon.areaSquareMeters([
            PlanePoint(northing: 0, easting: 0),
            PlanePoint(northing: 1, easting: 1),
        ]))
    }
}

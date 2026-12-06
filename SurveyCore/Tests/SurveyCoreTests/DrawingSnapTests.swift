import XCTest
@testable import SurveyCore

final class DrawingSnapTests: XCTestCase {
    func testOnLineUsesThePerpendicularFoot() throws {
        let document = makeDocument([.line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10, y: 0))])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 4, y: 0.01), tolerance: 0.05))
        XCTAssertEqual(hit.kind, .onLine)
        XCTAssertEqual(hit.point.x, 4, accuracy: 1e-9)
        XCTAssertEqual(hit.point.y, 0, accuracy: 1e-9)
    }

    func testClosedPolylineIncludesTheReturnEdge() throws {
        let square: [PlanarPoint] = [
            PlanarPoint(x: 0, y: 0),
            PlanarPoint(x: 10, y: 0),
            PlanarPoint(x: 10, y: 10),
            PlanarPoint(x: 0, y: 10)
        ]
        let open = makeDocument([.polyline(vertices: square, closed: false, display: square)])
        XCTAssertNil(DrawingSnap.nearest(in: open, to: PlanarPoint(x: -0.02, y: 5), tolerance: 0.05))
        let closed = makeDocument([.polyline(vertices: square, closed: true, display: square)])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: closed, to: PlanarPoint(x: -0.02, y: 5), tolerance: 0.05))
        XCTAssertEqual(hit.kind, .onLine)
        XCTAssertEqual(hit.point.x, 0, accuracy: 1e-6)
        XCTAssertEqual(hit.point.y, 5, accuracy: 1e-6)
    }

    func testCornerBeatsTheLineEvenWhenTheFootIsCloser() throws {
        let document = makeDocument([.line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10, y: 0))])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 0.01, y: 0.01), tolerance: 0.2))
        XCTAssertEqual(hit.kind, .endpoint)
        XCTAssertEqual(hit.point, PlanarPoint(x: 0, y: 0))
    }

    func testStraightCrossingAndLineCircleUseTheAnalyticPoint() throws {
        let cross = makeDocument([
            .line(PlanarPoint(x: -2, y: 0), PlanarPoint(x: 2, y: 0)),
            .line(PlanarPoint(x: 0, y: -2), PlanarPoint(x: 0, y: 2))
        ])
        let crossing = try XCTUnwrap(DrawingSnap.nearest(in: cross, to: PlanarPoint(x: 0.2, y: 0.15), tolerance: 1))
        XCTAssertEqual(crossing.kind, .intersection)
        XCTAssertEqual(crossing.point.x, 0, accuracy: 1e-6)
        XCTAssertEqual(crossing.point.y, 0, accuracy: 1e-6)

        let cut = makeDocument([
            .line(PlanarPoint(x: -10, y: 0), PlanarPoint(x: 10, y: 0)),
            .circle(center: PlanarPoint(x: 0, y: 0), radius: 5)
        ])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: cut, to: PlanarPoint(x: 5.2, y: 0.2), tolerance: 1))
        XCTAssertEqual(hit.kind, .intersection)
        XCTAssertEqual(hit.point.x, 5, accuracy: 1e-6)
        XCTAssertEqual(hit.point.y, 0, accuracy: 1e-6)
    }

    func testCircleCenterIsChosenOverTheRim() throws {
        let document = makeDocument([.circle(center: PlanarPoint(x: 0, y: 0), radius: 10)])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 0.01, y: 0), tolerance: 0.5))
        XCTAssertEqual(hit.kind, .center)
        XCTAssertEqual(hit.point, PlanarPoint(x: 0, y: 0))
    }

    func testLongLineCrossingIsNotDroppedByANearbyCrowd() throws {
        var primitives: [DrawingPrimitive] = [
            .line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10_000, y: 0)),
            .line(PlanarPoint(x: 0.2, y: -100), PlanarPoint(x: 0.2, y: 10_000))
        ]
        for index in 0..<60 {
            let x = 1.0 + Double(index) * 0.01
            primitives.append(.line(PlanarPoint(x: x, y: 1), PlanarPoint(x: x + 0.2, y: 1.2)))
        }
        let document = makeDocument(primitives)
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 0.2, y: 0.05), tolerance: 1))
        XCTAssertEqual(hit.kind, .intersection)
        XCTAssertEqual(hit.point.x, 0.2, accuracy: 1e-6)
        XCTAssertEqual(hit.point.y, 0, accuracy: 1e-6)
    }

    func testAlignedDrawingRoundTripsWithinOneMillimetre() throws {
        let transform = Similarity2D(scale: 1, rotationDegrees: 0, translationEasting: 100, translationNorthing: 200)
        let tapped = try XCTUnwrap(DrawingPlacement.toDrawing(
            easting: 100.0004,
            northing: 200.0003,
            axis: .cadEastNorth,
            transform: transform,
            composesAxis: false
        ))
        let document = makeDocument([.line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10, y: 0))])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: tapped, tolerance: 0.01))
        XCTAssertEqual(hit.kind, .endpoint)
        let plane = DrawingPlacement.toPlane(hit.point, axis: .cadEastNorth, transform: transform, composesAxis: false)
        XCTAssertEqual(plane.easting, 100, accuracy: 0.001)
        XCTAssertEqual(plane.northing, 200, accuracy: 0.001)
    }

    func testUnalignedMillimetreDrawingUsesGroundMetres() {
        XCTAssertEqual(SnapTolerance.drawingUnits(groundMeters: 0.02, metersPerFileUnit: 0.001), 20, accuracy: 1e-9)
        let document = makeDocument([.line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10_000, y: 0))], unitCode: 4)
        let inside = SnapTolerance.drawingUnits(groundMeters: 0.02, metersPerFileUnit: document.metersPerUnit)
        let hit = DrawingSnap.nearest(in: document, to: PlanarPoint(x: 5_000, y: 15), tolerance: inside)
        XCTAssertEqual(hit?.kind, .onLine)
        XCTAssertEqual(hit?.point.y ?? -1, 0, accuracy: 1e-6)
        let outside = SnapTolerance.drawingUnits(groundMeters: 0.01, metersPerFileUnit: document.metersPerUnit)
        XCTAssertNil(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 5_000, y: 15), tolerance: outside))
        XCTAssertEqual(SnapTolerance.groundMeters(longitudeDelta: 0.000001, latitudeDegrees: 34.6, screenWidthPoints: 800), 0.02, accuracy: 1e-9)
    }

    private func makeDocument(_ primitives: [DrawingPrimitive], unitCode: Int = 0) -> DrawingDocument {
        let entities = primitives.enumerated().map { index, primitive in
            DrawingEntity(
                id: index,
                layer: "0",
                color: DrawingColor(red: 0, green: 0, blue: 0),
                primitive: primitive,
                bounds: extent(primitive)
            )
        }
        let whole = entities.reduce(DrawingBounds.empty) { $0.union($1.bounds) }
        return DrawingDocument(
            layers: [DrawingLayer(name: "0", color: DrawingColor(red: 0, green: 0, blue: 0), isVisible: true)],
            entities: entities,
            bounds: whole,
            unsupportedCounts: [:],
            codePage: "test",
            unitWarning: nil,
            index: DrawingSpatialIndex(entities: entities),
            unitCode: unitCode
        )
    }

    private func extent(_ primitive: DrawingPrimitive) -> DrawingBounds {
        let points: [PlanarPoint]
        switch primitive {
        case let .line(start, end):
            points = [start, end]
        case let .polyline(vertices, _, _):
            points = vertices
        case let .circle(center, radius):
            points = [
                PlanarPoint(x: center.x - radius, y: center.y - radius),
                PlanarPoint(x: center.x + radius, y: center.y + radius)
            ]
        case let .arc(center, radius, _, _, _):
            points = [
                PlanarPoint(x: center.x - radius, y: center.y - radius),
                PlanarPoint(x: center.x + radius, y: center.y + radius)
            ]
        case let .point(point):
            points = [point]
        case let .text(origin, _, _, _):
            points = [origin]
        }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        return DrawingBounds(minX: xs.min() ?? 0, minY: ys.min() ?? 0, maxX: xs.max() ?? 0, maxY: ys.max() ?? 0)
    }
}

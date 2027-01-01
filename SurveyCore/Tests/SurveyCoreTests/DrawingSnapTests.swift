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

    /// 許容の内側に短い線が集まっていても、タップに近い長い線の交点は残る。
    func testLongLineCrossingSurvivesACrowdInsideTheTolerance() throws {
        var primitives: [DrawingPrimitive] = [
            .line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10_000, y: 0)),
            .line(PlanarPoint(x: 0.2, y: -100), PlanarPoint(x: 0.2, y: 10_000))
        ]
        for index in 0..<80 {
            let x = 0.15 + Double(index) * 0.01
            primitives.append(.line(PlanarPoint(x: x, y: 0.8), PlanarPoint(x: x + 0.25, y: 0.9)))
        }
        let document = makeDocument(primitives)
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 0.2, y: 0.05), tolerance: 1))
        XCTAssertEqual(hit.kind, .intersection)
        XCTAssertEqual(hit.point.x, 0.2, accuracy: 1e-6)
        XCTAssertEqual(hit.point.y, 0, accuracy: 1e-6)
    }

    /// 折線の大半が遠くても、タップの箱に入る辺だけが線上スナップになる。
    func testFarPolylineEdgesDoNotHideANearbyEdge() throws {
        var vertices = [PlanarPoint(x: 0, y: 0), PlanarPoint(x: 10, y: 0)]
        for step in 0..<400 {
            vertices.append(PlanarPoint(x: Double(step) * 3, y: 8_000))
        }
        let document = makeDocument([.polyline(vertices: vertices, closed: false, display: vertices)])
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: PlanarPoint(x: 4, y: 0.01), tolerance: 0.05))
        XCTAssertEqual(hit.kind, .onLine)
        XCTAssertEqual(hit.point.x, 4, accuracy: 1e-6)
        XCTAssertEqual(hit.point.y, 0, accuracy: 1e-6)
    }

    /// 交点の方が近くても、頂点検索は交点を計算せず端点を返す。
    func testNearestVertexIgnoresCrossings() throws {
        let document = makeDocument([
            .line(PlanarPoint(x: -100, y: 0), PlanarPoint(x: 100, y: 0)),
            .line(PlanarPoint(x: 0, y: -100), PlanarPoint(x: 0, y: 100)),
            .point(PlanarPoint(x: 3, y: 4))
        ])
        let tap = PlanarPoint(x: 0.2, y: 0.2)
        let crossing = try XCTUnwrap(DrawingSnap.nearest(in: document, to: tap, tolerance: 1))
        XCTAssertEqual(crossing.kind, .intersection)
        XCTAssertEqual(crossing.point.x, 0, accuracy: 1e-6)
        XCTAssertEqual(crossing.point.y, 0, accuracy: 1e-6)
        let vertex = try XCTUnwrap(DrawingSnap.nearestVertex(in: document, to: tap))
        XCTAssertEqual(vertex.kind, .point)
        XCTAssertEqual(vertex.point, PlanarPoint(x: 3, y: 4))
        XCTAssertNotEqual(vertex.kind, .intersection)
        XCTAssertNotEqual(vertex.kind, .onLine)
    }

    func testNearestVertexFindsAFarCorner() throws {
        let document = makeDocument([
            .line(PlanarPoint(x: 0, y: 0), PlanarPoint(x: 1, y: 0)),
            .line(PlanarPoint(x: 5_000, y: 5_000), PlanarPoint(x: 5_010, y: 5_000))
        ])
        let hit = try XCTUnwrap(DrawingSnap.nearestVertex(in: document, to: PlanarPoint(x: 5_009, y: 5_001)))
        XCTAssertEqual(hit.kind, .endpoint)
        XCTAssertEqual(hit.point, PlanarPoint(x: 5_010, y: 5_000))
    }

    func testNearestVertexSkipsHiddenLayers() throws {
        let hidden = DrawingEntity(
            id: 0,
            layer: "hide",
            color: DrawingColor(red: 0, green: 0, blue: 0),
            primitive: .point(PlanarPoint(x: 0, y: 0)),
            bounds: DrawingBounds(minX: 0, minY: 0, maxX: 0, maxY: 0)
        )
        let shown = DrawingEntity(
            id: 1,
            layer: "0",
            color: DrawingColor(red: 0, green: 0, blue: 0),
            primitive: .point(PlanarPoint(x: 10, y: 0)),
            bounds: DrawingBounds(minX: 10, minY: 0, maxX: 10, maxY: 0)
        )
        let entities = [hidden, shown]
        let document = DrawingDocument(
            layers: [
                DrawingLayer(name: "hide", color: DrawingColor(red: 0, green: 0, blue: 0), isVisible: false),
                DrawingLayer(name: "0", color: DrawingColor(red: 0, green: 0, blue: 0), isVisible: true)
            ],
            entities: entities,
            bounds: DrawingBounds(minX: 0, minY: 0, maxX: 10, maxY: 0),
            unsupportedCounts: [:],
            codePage: "test",
            unitWarning: nil,
            index: DrawingSpatialIndex(entities: entities)
        )
        let hit = try XCTUnwrap(DrawingSnap.nearestVertex(in: document, to: PlanarPoint(x: 0, y: 0)))
        XCTAssertEqual(hit.kind, .point)
        XCTAssertEqual(hit.point, PlanarPoint(x: 10, y: 0))
    }

    /// 頂点検索は、密な交点の総当たりに入らない。
    func testNearestVertexOnADenseDrawingStaysWithinAFrame() throws {
        let document = denseDrawing()
        let tap = PlanarPoint(x: 0.05, y: 0.05)
        let crossing = try XCTUnwrap(DrawingSnap.nearest(in: document, to: tap, tolerance: 30))
        _ = DrawingSnap.nearestVertex(in: document, to: tap)
        var samples: [Double] = []
        for index in 0..<3 {
            let milliseconds = SurveyBench.measure("密な図面の頂点 \(index)", budget: 16) {
                _ = DrawingSnap.nearestVertex(in: document, to: tap)
            }
            samples.append(milliseconds)
        }
        let median = samples.sorted()[samples.count / 2]
        print(String(format: "DENSE VERTEX median %.2fms samples %@", median, samples.map { String(format: "%.2f", $0) }.joined(separator: ",")))
        XCTAssertLessThan(median, 16, "中央値 \(median)ms")
        let vertex = try XCTUnwrap(DrawingSnap.nearestVertex(in: document, to: tap))
        XCTAssertNotEqual(vertex.kind, .intersection)
        XCTAssertNotEqual(vertex.kind, .onLine)
        if crossing.kind == .intersection {
            XCTAssertNotEqual(vertex.point, crossing.point)
        }
    }

    /// 密な範囲を引いて見たとき。交点の総当たりが画面の1フレームを超えない。
    func testDenseCadSnapFinishesWithinAFrame() throws {
        let document = denseDrawing()
        let tap = PlanarPoint(x: 0.05, y: 0.05)
        _ = DrawingSnap.nearest(in: document, to: tap, tolerance: 30)
        // 共有ランナーは同じ処理でも数ミリ秒ぶれる。回数を増やした中央値で見て、
        // CI だけ上限を 1.5 倍にする。手元の 16 ms はそのまま残し、倍近い退行は落とす。
        let budget = SurveyBench.ciBudget(16)
        var samples: [Double] = []
        for index in 0..<7 {
            let milliseconds = SurveyBench.measure("密な図面のスナップ \(index)", budget: budget) {
                _ = DrawingSnap.nearest(in: document, to: tap, tolerance: 30)
            }
            samples.append(milliseconds)
        }
        let median = samples.sorted()[samples.count / 2]
        print(String(format: "DENSE SNAP median %.2fms budget %.2f samples %@", median, budget, samples.map { String(format: "%.2f", $0) }.joined(separator: ",")))
        XCTAssertLessThan(median, budget, "中央値 \(median)ms")
        let hit = try XCTUnwrap(DrawingSnap.nearest(in: document, to: tap, tolerance: 30))
        XCTAssertLessThanOrEqual(hit.distance, 30)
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

    /// タップの近くに短い線が数千本、箱だけが重なる長い折線が何百本。
    private func denseDrawing() -> DrawingDocument {
        var primitives: [DrawingPrimitive] = [
            .line(PlanarPoint(x: -80, y: 0), PlanarPoint(x: 80, y: 0)),
            .line(PlanarPoint(x: 0, y: -80), PlanarPoint(x: 0, y: 80))
        ]
        for index in 0..<2_000 {
            let x = Double(index % 50) * 0.2
            let y = Double(index / 50) * 0.2
            primitives.append(.line(PlanarPoint(x: x, y: y), PlanarPoint(x: x + 0.15, y: y + 0.05)))
        }
        for row in 0..<300 {
            var vertices = [PlanarPoint(x: 0.1, y: 0.1)]
            let y = 2_000 + Double(row)
            for step in 0..<50 {
                vertices.append(PlanarPoint(x: Double(step) * 20, y: y))
            }
            primitives.append(.polyline(vertices: vertices, closed: false, display: vertices))
        }
        return makeDocument(primitives)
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

import XCTest
import Foundation
@testable import ArtsAdvance

@MainActor
final class TowerSketchTests: XCTestCase {
    func testLineKeepsPointIDsAndFollowsMeasuredCoordinates() {
        let plan = [
            PlannedPoint(name: "P1", northing: 0, easting: 0),
            PlannedPoint(name: "P2", northing: 0, easting: 10),
        ]
        var observations: [ObservedMark] = []
        var fixes = TowerSketchGeometry.fixes(plan: plan, observations: observations)
        let before = TowerSketchGeometry.resolve(
            id: UUID(), pointIDs: ["P1", "P2"], colorCode: "red", lineStyleCode: "dashed", closed: false, fixes: fixes
        )
        XCTAssertEqual(before.vertices.map(\.id), ["P1", "P2"])
        XCTAssertEqual(before.edges.first?.lengthMeters ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(TowerSketchGeometry.edgeLengthText(before.edges[0].lengthMeters), "10.00")

        observations = [ObservedMark(name: "P2", workID: "w", solution: .fix, northing: 0, easting: 13.456, recordedAt: Date())]
        fixes = TowerSketchGeometry.fixes(plan: plan, observations: observations)
        let after = TowerSketchGeometry.resolve(
            id: UUID(), pointIDs: ["p2", "P1"], colorCode: "red", lineStyleCode: "dashed", closed: false, fixes: fixes
        )
        XCTAssertEqual(after.vertices.map(\.id), ["P2", "P1"])
        XCTAssertEqual(after.vertices.first?.easting ?? -1, 13.456, accuracy: 1e-9)
        XCTAssertTrue(after.vertices.first?.measured ?? false)
        XCTAssertEqual(TowerSketchGeometry.edgeLengthText(after.edges[0].lengthMeters), "13.46")
    }

    func testMissingPointsDoNotCrashAndAreSkipped() {
        let fixes = TowerSketchGeometry.fixes(
            plan: [PlannedPoint(name: "P1", northing: 1, easting: 1)],
            observations: []
        )
        let path = TowerSketchGeometry.resolve(
            id: UUID(), pointIDs: ["P1", "GONE", "P9"], colorCode: "blue", lineStyleCode: "solid", closed: true, fixes: fixes
        )
        XCTAssertEqual(path.vertices.map(\.id), ["P1"])
        XCTAssertTrue(path.edges.isEmpty)
        XCTAssertNil(path.areaSquareMeters)
    }

    func testAreaUsesPlaneCoordinateMethodAndWarnsWhenEdgesCross() {
        let plan = [
            PlannedPoint(name: "A", northing: 0, easting: 0),
            PlannedPoint(name: "B", northing: 0, easting: 10),
            PlannedPoint(name: "C", northing: 4, easting: 10),
            PlannedPoint(name: "D", northing: 4, easting: 0),
        ]
        let fixes = TowerSketchGeometry.fixes(plan: plan, observations: [])
        let rect = TowerSketchGeometry.resolve(
            id: UUID(), pointIDs: ["A", "B", "C", "D"], colorCode: "green", lineStyleCode: "solid", closed: true, fixes: fixes
        )
        XCTAssertEqual(rect.areaSquareMeters ?? -1, 40, accuracy: 1e-9)
        XCTAssertFalse(rect.crosses)
        XCTAssertEqual(rect.edges.count, 4)

        let bow = TowerSketchGeometry.resolve(
            id: UUID(), pointIDs: ["A", "C", "B", "D"], colorCode: "green", lineStyleCode: "solid", closed: true, fixes: fixes
        )
        XCTAssertTrue(bow.crosses)
    }

    func testStoreRoundTripKeepsCodesUUIDTimeAndDeleteMark() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sketch-\(UUID().uuidString)", isDirectory: true)
        let store = TowerSketchStore(bucket: .live, root: root)
        let id = UUID()
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        var archive = TowerSketchArchive()
        archive.lines = [TowerSketchLine(id: id, pointIDs: ["P1", "P2"], colorCode: "orange", lineStyleCode: "dash_dot", updatedAt: when)]
        archive.areas = [TowerSketchArea(pointIDs: ["P1", "P2", "P3"], colorCode: "purple", lineStyleCode: "dotted", updatedAt: when)]
        archive.symbols = [TowerPointSymbol(pointID: "P1", symbolCode: "future_mark", updatedAt: when)]
        store.save(archive, siteID: "S-1")
        let loaded = store.load(siteID: "S-1")
        XCTAssertEqual(loaded.lines.first?.id, id)
        XCTAssertEqual(loaded.lines.first?.pointIDs, ["P1", "P2"])
        XCTAssertEqual(loaded.lines.first?.colorCode, "orange")
        XCTAssertEqual(loaded.lines.first?.lineStyleCode, "dash_dot")
        XCTAssertEqual(loaded.lines.first?.updatedAt, when)
        XCTAssertEqual(loaded.lines.first?.deleted, false)
        XCTAssertEqual(loaded.symbols.first?.symbolCode, "future_mark")
        XCTAssertNil(TowerSketchCodes.displaySymbol(loaded.symbols.first?.symbolCode))

        let demo = TowerSketchStore(bucket: .demo, root: root)
        XCTAssertTrue(demo.load(siteID: "S-1").lines.isEmpty)
        XCTAssertEqual(store.load(siteID: "S-2").lines.count, 0)
    }

    func testBookUndoCompleteDeleteAndUnknownSymbolStaysStored() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sketch-book-\(UUID().uuidString)", isDirectory: true)
        let book = TowerSketchBook(store: TowerSketchStore(bucket: .preview, root: root))
        book.load(siteID: "PREVIEW")
        book.startLine()
        book.addPoint("P1")
        book.addPoint("P2")
        book.addPoint("P3")
        book.undo()
        XCTAssertEqual(book.draftPointIDs, ["P1", "P2"])
        book.setDraftColor("black", now: Date(timeIntervalSince1970: 10))
        book.setDraftLineStyle("dash_dot_dot", now: Date(timeIntervalSince1970: 11))
        XCTAssertTrue(book.complete(now: Date(timeIntervalSince1970: 12)))
        XCTAssertEqual(book.archive.visibleLines.count, 1)
        XCTAssertEqual(book.archive.visibleLines.first?.colorCode, "black")
        book.selectLine(book.archive.visibleLines.first?.id)
        book.deleteSelected(now: Date(timeIntervalSince1970: 13))
        XCTAssertTrue(book.archive.visibleLines.isEmpty)
        XCTAssertEqual(book.archive.lines.first?.deleted, true)

        book.setSymbol(pointID: "P1", code: "not_a_symbol", now: Date(timeIntervalSince1970: 14))
        XCTAssertEqual(book.storedSymbolCode(for: "P1"), "not_a_symbol")
        XCTAssertNil(book.displaySymbol(for: "P1"))
        book.resetSymbol(pointID: "P1", now: Date(timeIntervalSince1970: 15))
        XCTAssertNil(book.displaySymbol(for: "P1"))
        XCTAssertEqual(book.archive.symbols.first?.deleted, true)
        XCTAssertEqual(book.archive.symbols.first?.symbolCode, "not_a_symbol")
    }

    func testCodesAreFixedAndMappingLivesInOnePlace() {
        XCTAssertEqual(TowerSketchCodes.symbolCodes, ["circle", "triangle", "square", "square_x", "double_circle", "diamond", "cross", "plus"])
        XCTAssertEqual(TowerSketchCodes.colorCodes, ["red", "blue", "green", "orange", "purple", "black"])
        XCTAssertEqual(TowerSketchCodes.lineStyleCodes, ["solid", "dashed", "dotted", "dash_dot", "dash_dot_dot"])
        XCTAssertEqual(TowerSketchCodes.displayColor("nope"), "orange")
        XCTAssertEqual(TowerSketchCodes.displayLineStyle("nope"), "solid")
    }
}

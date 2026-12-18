import XCTest
@testable import SurveyCore

final class PlacementArchiveTests: XCTestCase {
    func testSavedTransformRestoresBitForBitWithItsPairsAndGrade() throws {
        let transform = Similarity2D(
            scale: Double(bitPattern: 0x3ff0_0000_0000_0001),
            rotationDegrees: 3.5,
            translationEasting: 25.5,
            translationNorthing: -10.25
        )
        let pair = AlignmentPair(
            id: "pair-1",
            drawingX: 10,
            drawingY: 20,
            latitudeDegrees: 43.01,
            longitudeDegrees: 141.01,
            kind: .map,
            label: "仮"
        )
        let record = AlignmentRecord(
            name: "配置",
            version: 1,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            zone: 7,
            axis: .cadEastNorth,
            lockScale: true,
            transform: transform,
            pairs: [pair],
            residualsMeters: [0.125],
            rmsMeters: 0.125,
            accuracyTag: .mapGrade,
            stakeoutNotice: AlignmentAccuracy.stakeoutNotice,
            drawingFileName: "site.dxf"
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "架空", at: root)
        let stored = try ProjectStore.saveAlignment(record, projectName: project.name, at: root)
        let loaded = try XCTUnwrap(ProjectStore.alignments(projectName: project.name, at: root).first { $0.version == stored.version })
        let restored = loaded.restoredTransform
        XCTAssertEqual(restored.scale.bitPattern, transform.scale.bitPattern)
        XCTAssertEqual(restored.rotationDegrees.bitPattern, transform.rotationDegrees.bitPattern)
        XCTAssertEqual(restored.translationEasting.bitPattern, transform.translationEasting.bitPattern)
        XCTAssertEqual(restored.translationNorthing.bitPattern, transform.translationNorthing.bitPattern)
        XCTAssertEqual(loaded.pairs, [pair])
        XCTAssertEqual(loaded.residualsMeters, [0.125])
        XCTAssertEqual(loaded.accuracyTag, .mapGrade)
        XCTAssertEqual(AlignmentAccuracy.decide([]), .mapGrade)
        XCTAssertEqual(AlignmentAccuracy.decide([.map]), .mapGrade)
        XCTAssertEqual(AlignmentAccuracy.decide([.coordinateBook]), .mapGrade)
    }
}

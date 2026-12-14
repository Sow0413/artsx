import XCTest
@testable import SurveyCore

final class CommanderFixTests: XCTestCase {
    func testOneBookPairDoesNotUpgradeTheTag() {
        XCTAssertEqual(AlignmentAccuracy.decide([.coordinateBook]), .mapGrade)
        XCTAssertEqual(AlignmentAccuracy.decide([.coordinateBook, .coordinateBook]), .coordinateBook)
    }

    func testSaveRejectsResidualsThatDoNotMatchThePairs() {
        XCTAssertFalse(AlignmentSaveGate.allows(residualCount: 0, pairCount: 2))
        XCTAssertTrue(AlignmentSaveGate.allows(residualCount: 2, pairCount: 2))
    }

    func testFrozenFitMustBeRecomputedFromTheNewBookPairs() throws {
        let pairs = [
            AlignmentPair(id: "a", drawingX: 0, drawingY: 0, latitudeDegrees: 34.690, longitudeDegrees: 135.190, kind: .coordinateBook, label: "甲"),
            AlignmentPair(id: "b", drawingX: 10, drawingY: 0, latitudeDegrees: 34.691, longitudeDegrees: 135.190, kind: .coordinateBook, label: "乙")
        ]
        let stale = SimilarityFit(transform: .identity, residualsMeters: [], rmsMeters: 12)
        let fit = try XCTUnwrap(AlignmentRefit.fit(frozen: true, held: stale, pairs: pairs, zone: 5, lockScale: true))
        let fresh = try XCTUnwrap(AlignmentSolver.fit(pairs: pairs, zone: 5, lockScale: true))
        XCTAssertEqual(fit.residualsMeters.count, pairs.count)
        XCTAssertEqual(fit.transform, fresh.transform)
        XCTAssertEqual(AlignmentAccuracy.decide(pairs.map(\.kind)), .coordinateBook)
    }

    func testNewestAlignmentBeatsNameOrder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(name: "架空現場", at: root)
        _ = try ProjectStore.saveAlignment(record(name: "手合わせ", at: 1_700_000_000, zone: 5), projectName: project.name, at: root)
        _ = try ProjectStore.saveAlignment(record(name: "配置", at: 1_700_000_100, zone: 5), projectName: project.name, at: root)
        let newest = try ProjectStore.saveAlignment(record(name: "手合わせ", at: 1_700_000_200, zone: 5), projectName: project.name, at: root)
        let listed = try ProjectStore.alignments(projectName: project.name, at: root)
        let active = AlignmentChoice.current(listed, lastUsedID: nil)
        XCTAssertEqual(active?.id, newest.id)
        let pinned = AlignmentChoice.current(listed, lastUsedID: "手合わせ-v2")
        XCTAssertEqual(pinned?.id, "手合わせ-v2")
    }

    func testBackgroundComposeMatchesToPlaneWithinOneMillimeter() throws {
        let transform = Similarity2D(scale: 1, rotationDegrees: 0.2, translationEasting: 12.5, translationNorthing: -4)
        let vertex = PlanarPoint(x: 1_000, y: -250)
        let zone = 5
        let axis = DrawingAxis.surveyNorthEast
        let mapFlag = MapCompose.forMap(heldAlignmentIsSet: true, activeComposesAxis: true)
        let snap = DrawingPlacement.toPlane(vertex, axis: axis, transform: transform, composesAxis: true)
        let mapped = DrawingPlacement.toPlane(vertex, axis: axis, transform: transform, composesAxis: mapFlag)
        let gap = hypot(mapped.easting - snap.easting, mapped.northing - snap.northing)
        XCTAssertLessThan(gap, 0.001)
        let snapGeo = try XCTUnwrap(PlaneRectangular.inverse(northingMeters: snap.northing, eastingMeters: snap.easting, zone: zone))
        let mapGeo = try XCTUnwrap(DrawingPlacement.geographic(vertex, zone: zone, axis: axis, transform: transform, composesAxis: mapFlag))
        let ground = try XCTUnwrap(GRS80Geodesic.inverse(
            latitude1: snapGeo.latitudeDegrees,
            longitude1: snapGeo.longitudeDegrees,
            latitude2: mapGeo.latitudeDegrees,
            longitude2: mapGeo.longitudeDegrees
        ))
        XCTAssertLessThan(ground.distanceMeters, 0.001)
    }

    func testHyogoControlCSVDoesNotConfirmAZone() {
        let latitudes = [34.690, 34.691, 34.689]
        let longitudes = [135.190, 135.191, 135.189]
        let decision = ControlCSVZone.decide(latitudes: latitudes, longitudes: longitudes, epsg: nil, zoneColumn: nil)
        XCTAssertNil(decision.zone)
        XCTAssertTrue(decision.candidates.contains(5))
        XCTAssertEqual(decision.candidates.first, PlaneZoneCatalog.centroidZone(latitudes: latitudes, longitudes: longitudes))
        XCTAssertEqual(decision.note, "系を選んでください。")
        XCTAssertEqual(PlaneZoneCatalog.zones(forPrefecture: "兵庫県"), [5])
    }

    func testEPSGOrZoneColumnIsUsed() {
        let tokyoLatitudes = [35.68, 35.681, 35.679]
        let tokyoLongitudes = [139.76, 139.761, 139.759]
        let fromEPSG = ControlCSVZone.decide(latitudes: tokyoLatitudes, longitudes: tokyoLongitudes, epsg: 6673, zoneColumn: nil)
        XCTAssertEqual(fromEPSG.zone, 5)
        XCTAssertEqual(fromEPSG.source, .epsg)
        let fromColumn = ControlCSVZone.decide(latitudes: tokyoLatitudes, longitudes: tokyoLongitudes, epsg: nil, zoneColumn: 5)
        XCTAssertEqual(fromColumn.zone, 5)
        XCTAssertEqual(fromColumn.source, .epsg)
    }

    func testZoneMismatchIsAnnouncedInsteadOfChosenSilently() {
        let selection = ZoneConflict.onSelect(projectZone: 6, alignmentZone: 5)
        XCTAssertEqual(selection.notice, "合わせは5系で作りました。現場は6系になっています。")
        XCTAssertFalse(selection.usesAlignment)
        XCTAssertNil(ZoneConflict.onSelect(projectZone: 5, alignmentZone: 5).notice)
        XCTAssertTrue(ZoneConflict.onSelect(projectZone: nil, alignmentZone: 5).usesAlignment)
    }

    func testAutomaticZoneYieldsToPrefectureButAChosenZoneDoesNot() {
        XCTAssertTrue(ZoneLock.allows(.prefecture, over: .automatic))
        XCTAssertTrue(ZoneLock.allows(.epsg, over: .automatic))
        XCTAssertFalse(ZoneLock.allows(.prefecture, over: .chosen))
        XCTAssertFalse(ZoneLock.allows(.automatic, over: .epsg))
        XCTAssertTrue(ZoneLock.allows(.chosen, over: .epsg))
    }

    private func record(name: String, at time: TimeInterval, zone: Int) -> AlignmentRecord {
        AlignmentRecord(
            name: name,
            version: 0,
            createdAt: Date(timeIntervalSince1970: time),
            zone: zone,
            axis: .cadEastNorth,
            lockScale: true,
            transform: .identity,
            pairs: [],
            residualsMeters: [],
            rmsMeters: 0,
            accuracyTag: .mapGrade,
            stakeoutNotice: AlignmentAccuracy.stakeoutNotice,
            drawingFileName: "site.dxf"
        )
    }
}

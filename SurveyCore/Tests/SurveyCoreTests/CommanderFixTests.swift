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

    func testPlacingASheetKeepsAnAutomaticZoneAutomatic() {
        let step = SiteZoneFlow.placeSheet(siteZone: 5, siteSource: .chosen, trustedZone: 6, trustedSource: .automatic)
        XCTAssertEqual(step.zone, 5)
        XCTAssertEqual(step.source, .chosen)
        XCTAssertEqual(step.trustedZone, 5)
        let open = SiteZoneFlow.placeSheet(siteZone: 9, siteSource: .automatic, trustedZone: 6, trustedSource: .automatic)
        XCTAssertEqual(open.zone, 6)
        XCTAssertEqual(open.source, .automatic)
    }

    func testRejectedZoneDoesNotMoveTheTrustedZone() {
        let step = SiteZoneFlow.applyExplicit(
            siteZone: 5,
            siteSource: .chosen,
            trustedZone: 5,
            requested: 6,
            source: .automatic
        )
        XCTAssertEqual(step.zone, 5)
        XCTAssertEqual(step.source, .chosen)
        XCTAssertEqual(step.trustedZone, 5)
    }

    func testChangingZoneWhileAnAlignmentIsFrozenIsNotApplied() {
        let step = SiteZoneFlow.changeZone(
            zone: 6,
            source: .chosen,
            alignmentZone: 6,
            alignmentApplied: true,
            requested: 5,
            requestedSource: .chosen
        )
        XCTAssertEqual(step.notice, "合わせは6系で作りました。現場は5系になっています。")
        XCTAssertEqual(step.zone, 6)
        XCTAssertTrue(step.alignmentApplied)
        let prefecture = SiteZoneFlow.refreshZone(
            override: false,
            zone: 6,
            source: nil,
            alignmentZone: 6,
            alignmentApplied: true,
            decidedZone: 5,
            decidedSource: .prefecture
        )
        XCTAssertEqual(prefecture.zone, 6)
        XCTAssertNil(prefecture.notice)
        let asked = SiteZoneFlow.changeZone(
            zone: 6,
            source: nil,
            alignmentZone: 6,
            alignmentApplied: true,
            requested: 5,
            requestedSource: .prefecture
        )
        XCTAssertEqual(asked.notice, "合わせは6系で作りました。現場は5系になっています。")
        XCTAssertEqual(asked.zone, 6)
        XCTAssertFalse(AlignmentSaveGate.allows(residualCount: 2, pairCount: 2, fitZone: 6, siteZone: 5))
    }

    func testAPersonBookZoneIsChosenAndAnOldSiteStaysProvisional() {
        XCTAssertEqual(SiteZoneFlow.planeBookSource(personChose: true, current: nil), .chosen)
        XCTAssertEqual(SiteZoneFlow.planeBookSource(personChose: false, current: nil), .automatic)
        XCTAssertFalse(SiteZoneFlow.looksConfirmed(nil))
        XCTAssertFalse(SiteZoneFlow.looksConfirmed(.automatic))
        XCTAssertTrue(SiteZoneFlow.looksConfirmed(.chosen))
        XCTAssertEqual(SiteZoneFlow.resolved(nil), .automatic)
    }

    func testHeldMetaDoesNotRewriteAChosenZoneAndARejectedEPSGSheetIsNotPlaced() {
        let held = SheetZoneGate.hold(trustedZone: 5, trustedSource: .chosen, sidecarZone: 6)
        XCTAssertEqual(held.trustedZone, 5)
        XCTAssertEqual(held.trustedSource, .chosen)
        XCTAssertEqual(held.candidateZone, 6)
        XCTAssertEqual(held.candidateSource, .epsg)
        let afterHold = SheetZoneGate.place(
            siteZone: 5,
            siteSource: .chosen,
            trustedZone: held.trustedZone,
            trustedSource: held.trustedSource,
            declaredZone: held.candidateZone,
            declaredSource: held.candidateSource
        )
        XCTAssertFalse(afterHold.placed)
        XCTAssertEqual(afterHold.trustedZone, 5)
        XCTAssertEqual(afterHold.notice, "合わせは6系で作りました。現場は5系になっています。")
        let direct = SheetZoneGate.place(
            siteZone: 5,
            siteSource: .chosen,
            trustedZone: 5,
            trustedSource: .chosen,
            declaredZone: 6,
            declaredSource: .epsg
        )
        XCTAssertFalse(direct.placed)
        XCTAssertNotEqual(direct.zone, 5)
        XCTAssertEqual(direct.notice, "合わせは6系で作りました。現場は5系になっています。")
    }

    func testAxisIsAppliedWhenTheZoneStaysAndTheMapIsRedrawn() {
        let step = SheetZoneGate.applyAxis(current: .cadEastNorth, decided: .surveyNorthEast, zoneWillChange: false)
        XCTAssertEqual(step.axis, .surveyNorthEast)
        XCTAssertTrue(step.shouldRefresh)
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

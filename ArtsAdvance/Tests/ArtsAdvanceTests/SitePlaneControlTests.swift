import XCTest
import Foundation
import SurveyCore
@testable import ArtsAdvance

/// 機能1：平面直角への投影、基準点、補正、地図の重ね。
@MainActor
final class SitePlaneControlTests: XCTestCase {

    // MARK: crs

    func testCRSParsesJapanZonesAndEPSG() {
        XCTAssertEqual(SiteCRS.planeZone("JGD2011/6"), 6)
        XCTAssertEqual(SiteCRS.planeZone("JGD2011 / 9"), 9)
        XCTAssertEqual(SiteCRS.planeZone("EPSG:6674"), 6)
        XCTAssertEqual(SiteCRS.planeZone("6677"), 9)
        XCTAssertEqual(SiteCRS.planeZone("6系"), 6)
        XCTAssertEqual(SiteCRS.planeZone("第VI系"), 6)
        XCTAssertEqual(SiteCRS.planeZone("第15系"), 15)
        XCTAssertEqual(SiteCRS.epsg(forZone: 1), 6669)
        XCTAssertEqual(SiteCRS.epsg(forZone: 16), 6684)
        XCTAssertEqual(SiteCRS.zoneLabel("JGD2011/6"), "6系")
    }

    func testUnknownCRSDoesNotProject() {
        XCTAssertNil(SiteCRS.planeZone(nil))
        XCTAssertNil(SiteCRS.planeZone(""))
        XCTAssertNil(SiteCRS.planeZone("LOCAL-GRID"))
        XCTAssertNil(SiteCRS.planeZone("JGD2011"))
        XCTAssertNil(SiteCRS.planeZone("EPSG:4326"))
        XCTAssertNil(SiteCRS.planeZone("20"))
        XCTAssertNil(SitePlane.project(latitude: 35.68, longitude: 139.76, crs: "LOCAL-GRID"))
        XCTAssertNil(SitePlane.project(latitude: 35.68, longitude: 139.76, crs: nil))
    }

    // MARK: 投影

    func testProjectionMatchesPlaneRectangularAcrossJapanZones() {
        for zone in 1...19 {
            let origin = PlaneRectangular.zone(zone)!
            let lat = origin.originLatitudeDegrees + 0.02
            let lon = origin.originLongitudeDegrees + 0.03
            let expected = PlaneRectangular.forward(latitudeDegrees: lat, longitudeDegrees: lon, zone: zone)!
            let got = SitePlane.project(latitude: lat, longitude: lon, crs: "JGD2011/\(zone)")
            XCTAssertEqual(got?.northing ?? .nan, expected.northingMeters, accuracy: 1e-9, "\(zone)系 X")
            XCTAssertEqual(got?.easting ?? .nan, expected.eastingMeters, accuracy: 1e-9, "\(zone)系 Y")
            let fromEPSG = SitePlane.project(latitude: lat, longitude: lon, crs: "EPSG:\(6668 + zone)")
            XCTAssertEqual(fromEPSG?.northing ?? .nan, expected.northingMeters, accuracy: 1e-9)
        }
    }

    func testPublishedZoneNineExampleIsMeterAccurate() {
        let tokyo = SitePlane.project(latitude: 35.681236, longitude: 139.767125, crs: "JGD2011/9")
        XCTAssertEqual(tokyo?.northing ?? 0, -35_363.237745, accuracy: 0.001)
        XCTAssertEqual(tokyo?.easting ?? 0, -5_992.919570, accuracy: 0.001)
    }

    func testPlannedPointAndRoverFromInverseShareTheSamePlane() {
        let northing = 70.0, easting = 50.0
        let geo = SitePlane.inverse(northing: northing, easting: easting, crs: "JGD2011/9")!
        let plane = SitePlane.project(latitude: geo.latitude, longitude: geo.longitude, crs: "JGD2011/9")!
        XCTAssertEqual(plane.northing, northing, accuracy: 0.001)
        XCTAssertEqual(plane.easting, easting, accuracy: 0.001)
        let planned = PlannedPoint(name: "P3", northing: northing, easting: easting)
        let dn = (planned.northing ?? 0) - plane.northing
        let de = (planned.easting ?? 0) - plane.easting
        XCTAssertEqual((dn * dn + de * de).squareRoot(), 0, accuracy: 0.001)
    }

    // MARK: 基準点

    func testCatalogLoadsJSONAndCSVAndRejectsBrokenFiles() throws {
        let store = ControlPointStore()
        let json = """
        {"source":"test","points":[{"id":"t1","name":"試験点","kind":"三角点","grade":"四等","latitudeDegrees":36.0,"longitudeDegrees":139.8333333333,"heightMeters":10,"ellipsoidalHeightMeters":46,"heightKind":"ellipsoidal","sourceNote":""}]}
        """.data(using: .utf8)!
        XCTAssertTrue(store.loadJSON(json))
        XCTAssertEqual(store.points.map(\.name), ["試験点"])

        let csv = """
        id,name,kind,grade,latitude_deg,longitude_deg,height_m,height_kind,source_note
        c1,CSV点,水準点,二等,36.001,139.834,12.0,orthometric,試験
        """
        XCTAssertTrue(store.loadCSV(csv))
        XCTAssertEqual(store.points.map(\.id), ["c1"])

        XCTAssertFalse(store.loadJSON(Data("{".utf8)))
        XCTAssertEqual(store.notice, "基準点の JSON を読めませんでした")
        XCTAssertFalse(store.loadCSV("name,kind\nonly,two"))
        XCTAssertEqual(store.notice, "基準点の CSV を読めませんでした")
    }

    func testBenchmarkStatisticsAndCorrectionStayOnSurveyCore() {
        let point = ControlPoint(id: "desk", name: "机上", kind: "見本",
                                 latitudeDegrees: 36.0, longitudeDegrees: 139.8333333333,
                                 heightMeters: 10, ellipsoidalHeightMeters: 10, heightKind: .ellipsoidal)
        let moved = GRS80Geodesic.direct(latitude: point.latitudeDegrees, longitude: point.longitudeDegrees,
                                         azimuthDegrees: 90, distanceMeters: 0.04)!
        let position = GeodeticPosition(
            latitudeDegrees: moved.latitude, longitudeDegrees: moved.longitude,
            ellipsoidalHeightMeters: 10.02, horizontalAccuracyMeters: 0.02, verticalAccuracyMeters: 0.03,
            timestamp: Date(timeIntervalSince1970: 1_800_000_000), stage: .rtk, fixQuality: .rtkFix, receiver: .rtk)
        let stats = BenchmarkStatistics.make(point: point, samples: [BenchmarkSample(loggedAt: position.timestamp, position: position)])
        XCTAssertEqual(stats?.sampleCount, 1)
        XCTAssertEqual(stats?.horizontalDifferenceMeters ?? -1, 0.04, accuracy: 0.002)

        let store = ControlPointStore()
        store.replace(points: [point])
        store.setSamples([BenchmarkSample(loggedAt: position.timestamp, position: position)], for: point.id)
        XCTAssertEqual(store.statistics(for: point.id)?.horizontalDifferenceMeters ?? -1, 0.04, accuracy: 0.002)
        let row = store.row(for: point, crs: "JGD2011/9", now: position.timestamp)
        XCTAssertTrue(row.hasVerification)
        XCTAssertTrue(row.verificationText.contains("水平"))

        let correction = ControlCorrection(
            pointID: point.id, pointName: point.name,
            instrument: InstrumentState(receiver: .rtk, stage: .rtk, fixQuality: .rtkFix),
            acquiredAt: position.timestamp, eastMeters: 0.04, northMeters: 0, verticalMeters: 0.02,
            horizontalScatterMeters: 0.01, verticalScatterMeters: 0.01, roundCount: 3, active: true)
        store.setCorrectionStore(CorrectionStore(corrections: [correction]))
        XCTAssertEqual(store.activeCorrection?.eastMeters, 0.04)
        let shifted = correction.subtracting(from: position)!
        XCTAssertEqual(shifted.latitudeDegrees, point.latitudeDegrees, accuracy: 1e-7)
        XCTAssertNotEqual(shifted.longitudeDegrees, position.longitudeDegrees)
        XCTAssertEqual(position.longitudeDegrees, moved.longitude, "元の位置は変えない")
    }

    // MARK: 子機の見せ方と地図

    func testRoverDisplayKeepsRawCoordinatesAndShowsAccuracy() {
        var tracker = BoardTracker()
        let board = tracker.ingest(Synth.board([Synth.rover("R01")]), now: Date(timeIntervalSince1970: 1_800_000_000))
        let tile = board.rovers[0]
        let display = RoverDisplayBuilder.make(tile: tile, crs: board.crs, correction: nil, applyCorrection: false,
                                               now: Date(timeIntervalSince1970: 1_800_000_000))!
        XCTAssertEqual(display.rawLatitude, 30.0)
        XCTAssertEqual(display.rawLongitude, 135.0)
        let expected = PlaneRectangular.forward(latitudeDegrees: 30, longitudeDegrees: 135, zone: 6)!
        XCTAssertEqual(display.rawNorthing ?? .nan, expected.northingMeters, accuracy: 1e-6)
        XCTAssertEqual(display.rawEasting ?? .nan, expected.eastingMeters, accuracy: 1e-6)
        XCTAssertEqual(display.accuracyText, "1cm")
        XCTAssertEqual(display.solutionText, "FIX")
        XCTAssertNil(display.staleText)
        XCTAssertFalse(display.correctionApplied)
        XCTAssertEqual(display.displayNorthing, display.rawNorthing)
    }

    func testUnknownCRSLeavesRoverOffThePlane() {
        var tracker = BoardTracker()
        var json = Synth.board([Synth.rover("R01")])
        json["crs"] = "LOCAL-GRID"
        let board = tracker.ingest(json, now: Date())
        let marks = MapMarks.rovers(board)
        XCTAssertEqual(marks.count, 1)
        XCTAssertNil(marks[0].northing)
        XCTAssertNil(marks[0].easting)
        XCTAssertTrue(MapOverlay.samples(plan: [], rovers: marks, controls: []).isEmpty)
    }

    func testGrayFixLossAndCommLossAreMarkedStale() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var tracker = BoardTracker()
        _ = tracker.ingest(Synth.board([Synth.rover("R01", at: "t0")]), now: t0)
        let gray = tracker.view(now: t0.addingTimeInterval(30))!.rovers[0]
        XCTAssertEqual(RoverDisplayBuilder.staleText(gray), "古い位置")
        XCTAssertTrue(gray.isGray)

        var tracker2 = BoardTracker()
        _ = tracker2.ingest(Synth.board([Synth.rover("R02", fix: "FLOAT", at: "t0")]), now: t0)
        let lost = tracker2.view(now: t0.addingTimeInterval(60))!.rovers[0]
        XCTAssertEqual(lost.health, .fixLost)
        XCTAssertEqual(RoverDisplayBuilder.healthText(lost), "FIX 喪失")
        XCTAssertEqual(RoverDisplayBuilder.staleText(lost), "古い位置")

        var tracker3 = BoardTracker()
        _ = tracker3.ingest(Synth.board([Synth.rover("R03", at: "t0")]), now: t0)
        let comm = tracker3.view(now: t0.addingTimeInterval(180))!.rovers[0]
        XCTAssertEqual(comm.health, .commLost)
        XCTAssertEqual(RoverDisplayBuilder.healthText(comm), "通信断")
    }

    func testCorrectionToggleDoesNotMutateRawRoverCoordinates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var tracker = BoardTracker()
        let geo = PlaneRectangular.inverse(northingMeters: 10, eastingMeters: 20, zone: 9)!
        var rover = Synth.rover("R01")
        var status = rover["status"] as! [String: Any]
        status["lat"] = geo.latitudeDegrees
        status["lon"] = geo.longitudeDegrees
        rover["status"] = status
        var json = Synth.board([rover])
        json["crs"] = "JGD2011/9"
        let board = tracker.ingest(json, now: now)
        let correction = ControlCorrection(
            pointID: "CP1", pointName: "基準点A",
            instrument: InstrumentState(receiver: .rtk, stage: .rtk, fixQuality: .rtkFix),
            acquiredAt: now, eastMeters: 1.0, northMeters: 0, verticalMeters: nil,
            horizontalScatterMeters: 0.01, verticalScatterMeters: nil, roundCount: 2, active: true)

        let raw = RoverDisplayBuilder.make(tile: board.rovers[0], crs: board.crs, correction: correction,
                                           applyCorrection: false, now: now)!
        XCTAssertFalse(raw.correctionApplied)
        XCTAssertEqual(raw.rawLatitude, geo.latitudeDegrees, accuracy: 1e-12)
        XCTAssertEqual(raw.displayLatitude, raw.rawLatitude)
        XCTAssertEqual(raw.correctionOffsetText, "補正 東 +1.000 m 北 0.000 m")

        let applied = RoverDisplayBuilder.make(tile: board.rovers[0], crs: board.crs, correction: correction,
                                               applyCorrection: true, now: now)!
        XCTAssertTrue(applied.correctionApplied)
        XCTAssertEqual(applied.rawLatitude, raw.rawLatitude)
        XCTAssertEqual(applied.rawLongitude, raw.rawLongitude)
        XCTAssertNotEqual(applied.displayEasting ?? 0, applied.rawEasting ?? 0, accuracy: 0)
        XCTAssertEqual((applied.displayEasting ?? 0) - (applied.rawEasting ?? 0), -1.0, accuracy: 0.02)
    }

    func testMapOverlayPutsPlanRoverAndControlOnTheSamePlane() async {
        let geoP = PlaneRectangular.inverse(northingMeters: 70, eastingMeters: 50, zone: 9)!
        let geoC = PlaneRectangular.inverse(northingMeters: 40, eastingMeters: 60, zone: 9)!
        var rover = Synth.rover("R01")
        var status = rover["status"] as! [String: Any]
        status["lat"] = geoP.latitudeDegrees
        status["lon"] = geoP.longitudeDegrees
        rover["status"] = status
        StubServer.set { m, p, _ in
            if m == "GET" && p == "/v1/sites/S-1/board" {
                var b = Synth.board([rover]); b["crs"] = "JGD2011/9"; return (200, b)
            }
            return (404, ["error": "no_route"])
        }
        let control = ControlPoint(id: "CP1", name: "基準点A", kind: "三角点",
                                   latitudeDegrees: geoC.latitudeDegrees, longitudeDegrees: geoC.longitudeDegrees)
        let s = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(Date(timeIntervalSince1970: 1_800_000_000)),
                             plan: [PlannedPoint(name: "P3", northing: 70, easting: 50)],
                             controlPoints: [control])
        await s.open(siteID: "S-1")
        let overlay = s.mapOverlay
        let plan = overlay.first { $0.kind == .plan("P3") }
        let rv = overlay.first { $0.kind == .rover("R01") }
        let cp = overlay.first { $0.kind == .control("基準点A") }
        XCTAssertEqual(plan?.northing ?? .nan, 70, accuracy: 0.001)
        XCTAssertEqual(rv?.northing ?? .nan, 70, accuracy: 0.002)
        XCTAssertEqual(rv?.easting ?? .nan, 50, accuracy: 0.002)
        XCTAssertEqual(cp?.northing ?? .nan, 40, accuracy: 0.002)
        XCTAssertEqual(cp?.easting ?? .nan, 60, accuracy: 0.002)
        XCTAssertEqual(s.roverMarks.first?.accuracyText, "1cm")
        s.show(.controlPoints)
        XCTAssertEqual(s.detail, .controlPoints)
        s.selectControlPoint("CP1")
        XCTAssertEqual(s.detail, .controlPoint("CP1"))
        XCTAssertEqual(s.controlRows.first?.name, "基準点A")
    }

    func testPackFilesLoadControlPointsAndCorrections() {
        let store = ControlPointStore()
        let json = """
        {"source":"pack","points":[{"id":"p","name":"パック点","kind":"三角点","latitudeDegrees":36,"longitudeDegrees":139.8,"heightKind":"unspecified","sourceNote":""}]}
        """.data(using: .utf8)!
        store.loadPackFiles(["control-points.json": json])
        XCTAssertEqual(store.points.first?.name, "パック点")
    }
}

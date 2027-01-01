import Foundation
import XCTest
@testable import SurveyCore

/// サーバー・Android と同じ問題集。正解値は PROJ が計算したもの。
final class WorldCrsTests: XCTestCase {
    private struct Entry: Decodable { var epsg: Int; var m: String; var p: [String: Double]; var datum: Int; var unit: Double }
    private struct Shift: Decodable { var op: Int; var p: [Double] }
    private struct Datum: Decodable { var ell: Name; var toWgs84: [Shift] }
    /// 楕円体の番号。数でも文字でも読む。
    private struct Name: Decodable {
        var text: String
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Int.self) { text = String(n) } else { text = try c.decode(String.self) }
        }
    }

    private struct Ellipsoid: Decodable {
        var a: Double, rf: Double
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            a = try c.decode(Double.self)
            rf = try c.decode(Double.self)
        }
    }

    private struct Catalog: Decodable { var ellipsoids: [String: Ellipsoid]; var datums: [String: Datum]; var crs: [Entry] }
    private struct Vectors: Decodable { var projection: [[Double]]; var datum: [[Double]] }
    private struct Hit: Decodable {
        var iso: String, km: Double, inside: Bool
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            iso = try c.decode(String.self)
            km = try c.decode(Double.self)
            inside = try c.decode(Bool.self)
        }
    }

    private struct Locate: Decodable { var lat: Double; var lon: Double; var countries: [Hit]; var candidates: [Int] }
    private struct Calibrate: Decodable { var pairs: [CrsCalibPair]; var fixScale: Bool; var tilt: Bool; var result: CrsCalib }
    private struct Point: Decodable {
        var lat: Double, lon: Double, h: Double, north: Double, east: Double, height: Double, kind: String
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            lat = try c.decode(Double.self)
            lon = try c.decode(Double.self)
            h = try c.decode(Double.self)
            north = try c.decode(Double.self)
            east = try c.decode(Double.self)
            height = try c.decode(Double.self)
            kind = try c.decode(String.self)
        }
    }

    private struct Site: Decodable { var site: SiteCrsDefinition; var geoid: CrsGeoidGrid?; var points: [Point] }
    private struct Cases: Decodable { var locate: [Locate]; var calibrate: [Calibrate]; var site: [Site] }

    private func data(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("crs_cases/\(name)"))
    }

    private func load<T: Decodable>(_ type: T.Type, _ name: String) throws -> T { try JSONDecoder().decode(type, from: data(name)) }

    private func ellipsoid(_ catalog: Catalog, _ datum: Datum) throws -> CrsEllipsoid {
        let e = try XCTUnwrap(catalog.ellipsoids[datum.ell.text])
        return CrsEllipsoid(a: e.a, inverseFlattening: e.rf)
    }

    func testProjectionsMatchProj() throws {
        let catalog = try load(Catalog.self, "crs_catalog.json")
        var made: [Int: (any CrsProjection, Double)] = [:]
        for x in catalog.crs {
            let datum = try XCTUnwrap(catalog.datums[String(x.datum)])
            made[x.epsg] = (try CrsProjections.make(method: x.m, parameters: x.p, ellipsoid: ellipsoid(catalog, datum)), x.unit)
        }
        let rows = try load(Vectors.self, "crs_vectors.json").projection
        XCTAssertEqual(rows.count, 20304)
        var worst = 0.0, back = 0.0
        for r in rows {
            let (p, unit) = try XCTUnwrap(made[Int(r[0])])
            let q = try XCTUnwrap(p.forward(latitude: r[1], longitude: r[2]))
            worst = max(worst, abs(q.north - r[3] * unit), abs(q.east - r[4] * unit))
            let g = try XCTUnwrap(p.inverse(north: q.north, east: q.east))
            back = max(back, abs(g.latitude - r[1]), abs(crsWrapDegrees(g.longitude - r[2])) * cos(crsRad(r[1])))
        }
        XCTAssertLessThan(worst, 5e-4)
        XCTAssertLessThan(back, 1e-9)
    }

    func testDatumShiftsMatchProj() throws {
        let catalog = try load(Catalog.self, "crs_catalog.json")
        func gap(_ a: [Double], _ b: [Double]) -> Double { (0..<3).reduce(0) { $0 + (a[$1] - b[$1]) * (a[$1] - b[$1]) }.squareRoot() }
        let rows = try load(Vectors.self, "crs_vectors.json").datum
        XCTAssertGreaterThan(rows.count, 400)
        for r in rows {
            let d = try XCTUnwrap(catalog.datums[String(Int(r[0]))])
            let p = try XCTUnwrap(d.toWgs84.first { $0.op == Int(r[1]) }).p
            let x = CrsDatum.toEcef(latitude: r[2], longitude: r[3], height: r[4], try ellipsoid(catalog, d))
            let w = CrsDatum.localToWgs84(x, p)
            XCTAssertLessThan(gap(w, CrsDatum.toEcef(latitude: r[5], longitude: r[6], height: r[7], .wgs84)), 1e-4)
            XCTAssertLessThan(gap(CrsDatum.wgs84ToLocal(w, p), x), 1e-6)
        }
    }

    func testCountriesAndCandidatesMatchServer() throws {
        for c in try load(Cases.self, "cases.json").locate {
            let hits = CrsLibrary.borders.locate(latitude: c.lat, longitude: c.lon)
            XCTAssertEqual(hits, c.countries.map { CrsCountryHit(iso: $0.iso, km: $0.km, inside: $0.inside) }, "\(c.lat),\(c.lon)")
            let pack = try hits.first.map { try CrsPack.parse(data("packs/\($0.iso).json")) }
            XCTAssertEqual(CrsChooser.candidates(pack, latitude: c.lat, longitude: c.lon).map(\.epsg), c.candidates, "\(c.lat),\(c.lon)")
        }
    }

    func testCalibrationMatchesServer() throws {
        for c in try load(Cases.self, "cases.json").calibrate {
            let got = try CrsCalib.solve(c.pairs, fixScale: c.fixScale, tilt: c.tilt)
            XCTAssertEqual(got.warnings, c.result.warnings)
            XCTAssertEqual(got.residuals.count, c.result.residuals.count)
            for (a, b) in zip(c.result.residuals, got.residuals) {
                XCTAssertEqual(a.dN, b.dN, accuracy: 1e-6)
                XCTAssertEqual(a.dE, b.dE, accuracy: 1e-6)
                XCTAssertEqual(try XCTUnwrap(a.dH), try XCTUnwrap(b.dH), accuracy: 1e-6)
                XCTAssertEqual(a.useH, b.useH)
                XCTAssertEqual(a.useV, b.useV)
            }
        }
    }

    func testSitesMatchServerThroughPlaneRectangular() throws {
        for c in try load(Cases.self, "cases.json").site {
            XCTAssertEqual(c.site, try JSONDecoder().decode(SiteCrsDefinition.self, from: JSONEncoder().encode(c.site)))
            let site = try SiteCrs(c.site, geoid: c.geoid)
            try WorldCrsRegistry.register(site)
            for r in c.points {
                let q = try XCTUnwrap(site.forward(latitude: r.lat, longitude: r.lon, height: r.h))
                XCTAssertEqual(q.north, r.north, accuracy: 1e-5)
                XCTAssertEqual(q.east, r.east, accuracy: 1e-5)
                XCTAssertEqual(try XCTUnwrap(q.height), r.height, accuracy: 1e-5)
                XCTAssertEqual(q.heightKind?.rawValue, r.kind)
                let g = try XCTUnwrap(site.inverse(north: q.north, east: q.east, height: r.h))
                XCTAssertEqual(g.latitude, r.lat, accuracy: 1e-11)
                XCTAssertEqual(g.longitude, r.lon, accuracy: 1e-11)
                let plane = try XCTUnwrap(PlaneRectangular.forward(latitudeDegrees: r.lat, longitudeDegrees: r.lon, zone: c.site.id))
                let back = try XCTUnwrap(PlaneRectangular.inverse(northingMeters: plane.northingMeters, eastingMeters: plane.eastingMeters, zone: c.site.id))
                XCTAssertEqual(back.latitudeDegrees, r.lat, accuracy: 1e-11)
                XCTAssertEqual(back.longitudeDegrees, r.lon, accuracy: 1e-11)
            }
        }
    }

    func testMissingGeoidGivesNoHeight() throws {
        let c = try XCTUnwrap(load(Cases.self, "cases.json").site.first)
        let q = try XCTUnwrap(SiteCrs(c.site).forward(latitude: 14.6, longitude: 121, height: 50))
        XCTAssertNil(q.height)
        XCTAssertEqual(q.heightKind, .geoidMissing)
    }

    func testJapaneseZonesUseTheOldFormulaAndAgreeWithEpsg() throws {
        let pack = try CrsPack.parse(Data(WorldCrsBundled.japan.utf8))
        let ell = try XCTUnwrap(pack.datums["1128"]).ell
        for zone in 1...19 {
            let o = try XCTUnwrap(PlaneRectangular.zone(zone))
            let e = try XCTUnwrap(pack.crs.first { $0.epsg == 6668 + zone })
            let la = o.originLatitudeDegrees + 0.7, lo = o.originLongitudeDegrees + 0.9
            let old = GaussKruger.forward(latitudeDegrees: la, longitudeDegrees: lo, originLatitude: o.originLatitudeDegrees, originLongitude: o.originLongitudeDegrees)
            let now = try XCTUnwrap(PlaneRectangular.forward(latitudeDegrees: la, longitudeDegrees: lo, zone: zone))
            XCTAssertEqual(old.northing, now.northingMeters)
            XCTAssertEqual(old.easting, now.eastingMeters)
            let world = try XCTUnwrap(CrsProjections.make(method: e.m, parameters: e.p, ellipsoid: CrsEllipsoid(a: ell[0], inverseFlattening: ell[1])).forward(latitude: la, longitude: lo))
            XCTAssertEqual(now.northingMeters, world.north, accuracy: 1e-4)
            XCTAssertEqual(now.eastingMeters, world.east, accuracy: 1e-4)
        }
    }

    func testUnknownNumbersAndBadValuesAreRefused() {
        for id in [0, 20, 3123, 32651, -1, 12_345_678] {
            XCTAssertNil(PlaneRectangular.forward(latitudeDegrees: 14.6, longitudeDegrees: 121, zone: id))
        }
        let e = CrsEllipsoid(a: 6_378_137, inverseFlattening: 298.257222101)
        XCTAssertThrowsError(try CrsProjections.make(method: "x", parameters: [:], ellipsoid: e))
        XCTAssertThrowsError(try CrsProjections.make(method: "tm", parameters: ["lat0": 0, "lon0": .nan, "k0": 1, "fe": 0, "fn": 0], ellipsoid: e))
        XCTAssertThrowsError(try CrsProjections.make(method: "lcc2", parameters: ["lat0": 0, "lon0": 0, "sp1": 30, "sp2": -30, "fe": 0, "fn": 0], ellipsoid: e))
    }
}

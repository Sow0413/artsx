import Foundation
import XCTest
@testable import SurveyCore

final class WorldCrsStoreTests: XCTestCase {
    /// 試験用のサーバー。
    private actor Server {
        var online = true
        var body: Data
        let good: Data
        var calls: [String] = []
        private var left = 0

        init(_ pack: Data) {
            good = pack
            body = pack
        }

        func set(online: Bool) { self.online = online }
        func busy(_ count: Int) { left = count }
        func damage() { body[body.count / 2] ^= 1 }
        func get(_ path: String, _ etag: String?) -> (Int, Data) {
            calls.append(path)
            guard online else { return (0, Data()) }
            if path == "crs/countries" {
                if etag == "v1" { return (304, Data()) }
                return (200, Data("""
                {"schema":"artsx-crs-index/1","version":"v1","countries":{
                "PH":{"ja":"フィリピン","en":"Philippines","sha256":"\(SHA256.hex(good))","status":{"crs":{"status":"yes"},"geoid":{"status":"pending"}}},
                "XX":{"ja":"データの無い国","en":"No data","status":{"crs":{"status":"no"}}}}}
                """.utf8))
            }
            if path == "crs/countries/PH" { return (200, body) }
            if path == "crs/geoids" {
                return (200, Data(#"{"schema":"artsx-geoid-index/1","geoids":[{"id":"jp_point","name":"試験ジオイド","country":"JP","area":[120,20,150,50],"radiusKm":0.5},{"id":"test","name":"試験","country":"world","area":[-180,-90,180,90]}]}"#.utf8))
            }
            if path.hasPrefix("crs/geoids/"), left > 0 {
                left -= 1
                return (503, Data())
            }
            if path.hasPrefix("crs/geoids/") {
                return (200, Data(#"{"schema":"artsx-geoid/1","name":"試験","lat0":14.0,"lon0":120.0,"dlat":1.0,"dlon":1.0,"nlat":2,"nlon":2,"unit":0.0001,"values":[440000,440000,440000,440000]}"#.utf8))
            }
            return (404, Data())
        }
    }

    private var folder: URL!
    private var server: Server!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("crs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pack = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("crs_cases/packs/PH.json")
        server = Server(try Data(contentsOf: pack))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func library() -> CrsLibrary {
        let server = server!
        return CrsLibrary(folder: folder.appendingPathComponent("crs"), retryNanoseconds: 0) { await server.get($0, $1) }
    }

    func testTakesOnlyTheChosenCountryAndKeepsItOffline() async throws {
        let first = library()
        let ready = await first.refresh()
        XCTAssertTrue(ready)
        XCTAssertEqual(first.search("フィリ").map(\.iso), ["PH"])
        XCTAssertEqual(first.index?.countries["PH"]?.status?["geoid"]?.label, "許諾待ち")
        XCTAssertEqual(first.index?.countries["XX"]?.onlyUtm, true)
        let taken = try await first.country("PH")
        XCTAssertEqual(taken?.origin, .server)
        XCTAssertEqual(first.savedCountries(), ["JP", "PH"])
        let before = await server.calls.count
        let again = try await first.country("PH")
        XCTAssertEqual(again?.origin, .saved)
        let after = await server.calls.count
        XCTAssertEqual(before, after, "変わっていなければ取り直さない")

        await server.set(online: false)
        let offline = library()
        let stillReady = await offline.refresh()
        XCTAssertTrue(stillReady)
        XCTAssertEqual(offline.locate(latitude: 14.6, longitude: 121).first?.iso, "PH")
        let ph = try await offline.country("PH"), jp = try await offline.country("JP"), none = try await offline.country("XX")
        XCTAssertEqual(ph?.origin, .saved)
        XCTAssertEqual(jp?.origin, .bundled)
        XCTAssertNil(none)
        XCTAssertEqual(CrsChooser.candidates(nil, latitude: 14.6, longitude: 121).map(\.epsg), [32651])
    }

    func testRejectsBrokenDataAndBadCodes() async throws {
        let library = library()
        await library.refresh()
        await server.damage()
        let broken = try await library.country("PH")
        XCTAssertNil(broken)
        XCTAssertEqual(library.savedCountries(), ["JP"])
        do {
            _ = try await library.country("../../a")
            XCTFail("国の記号でない文字を通した")
        } catch {}
    }

    func testWorksWithoutTheIndex() {
        let library = library()
        XCTAssertNil(library.index)
        XCTAssertGreaterThan(library.search("").count, 200)
        XCTAssertEqual(library.search("philippines").map(\.iso), ["PH"])
    }

    func testConfirmedSiteSurvivesReopenWithoutNetwork() async throws {
        let library = library()
        await library.refresh()
        let taken = try await library.country("PH")
        let pack = try XCTUnwrap(taken).pack
        let entry = try XCTUnwrap(CrsChooser.candidates(pack, latitude: 14.6, longitude: 121).first { $0.epsg == 3123 })
        let shift = try XCTUnwrap(pack.shifts(for: entry).first).op
        let info = CrsGeoidInfo(id: "test", name: "試験", country: "world", area: [-180, -90, 180, 90])
        let clip = await library.geoid(info, latitude: 14.6123, longitude: 120.9876)
        let grid = try XCTUnwrap(clip)
        let last = await server.calls.last
        XCTAssertEqual(last, "crs/geoids/test/clip?w=120.5&s=14.1&e=121.5&n=15.1")
        var narrow = info
        narrow.radiusKm = 1.5
        let small = await library.geoid(narrow, latitude: 14.6123, longitude: 120.9876)
        XCTAssertNotNil(small)
        let asked = await server.calls.last
        XCTAssertEqual(asked, "crs/geoids/test/clip?w=120.973&s=14.598&e=121.002&n=14.626")
        // 配布元が集め終わるまでの「準備中」は、聞き直して受け取る。普通の国では聞き直さない。
        await server.busy(2)
        let waited = await library.geoid(narrow, latitude: 14.6123, longitude: 120.9876)
        XCTAssertNotNil(waited)
        await server.busy(2)
        let refused = await library.geoid(info, latitude: 14.6123, longitude: 120.9876)
        XCTAssertNil(refused)
        await server.busy(0)

        // 一覧の広さの限りを使う。id と名前だけで聞くと、1点ずつの配布元では広い範囲になり取れない。
        await library.refresh()
        let listed = try XCTUnwrap(library.listedGeoid("jp_point"))
        XCTAssertEqual(listed.radiusKm, 0.5)
        let fromRef = await library.geoid(for: CrsGeoidRef(id: "jp_point", name: "試験ジオイド"), latitude: 14.6123, longitude: 120.9876)
        XCTAssertNotNil(fromRef)
        let narrowAsk = await server.calls.last
        XCTAssertEqual(narrowAsk, "crs/geoids/jp_point/clip?w=120.982&s=14.607&e=120.993&n=14.617")
        let bare = await library.geoid(CrsGeoidInfo(id: "jp_point", name: "試験ジオイド"), latitude: 14.6123, longitude: 120.9876)
        XCTAssertNotNil(bare)
        let wideAsk = await server.calls.last
        XCTAssertEqual(wideAsk, "crs/geoids/jp_point/clip?w=120.5&s=14.1&e=121.5&n=15.1")

        let root = folder.appendingPathComponent("projects", isDirectory: true)
        let project = try ProjectStore.create(name: "Manila", at: root)
        let directory = try ProjectStore.projectDirectory("Manila", at: root)
        var definition = try SiteCrsDefinition.make(entry: entry, pack: pack, id: WorldCrsRegistry.newID(), shift: shift, referenceHeight: 60)
        definition.geoid = CrsGeoidRef(id: info.id, name: info.name)
        XCTAssertThrowsError(try SiteCrsStore.confirm(project, definition: definition, geoid: nil, directory: directory))
        try ProjectStore.save(SiteCrsStore.confirm(project, definition: definition, geoid: grid, directory: directory), at: root)
        let expected = try XCTUnwrap(PlaneRectangular.forward(latitudeDegrees: 14.6, longitudeDegrees: 121, zone: definition.id))

        WorldCrsRegistry.clear()
        XCTAssertNil(PlaneRectangular.forward(latitudeDegrees: 14.6, longitudeDegrees: 121, zone: definition.id), "知らない番号では座標を出さない")
        let opened = try XCTUnwrap(ProjectStore.list(at: root).first)
        let zone = try XCTUnwrap(opened.zone)
        XCTAssertEqual(opened.crs, definition)
        XCTAssertEqual(PlaneRectangular.forward(latitudeDegrees: 14.6, longitudeDegrees: 121, zone: zone), expected)
        XCTAssertEqual(PlaneZoneLabel.button(zone), entry.name)

        let book = CoordinateBookEntry(name: "1", latitudeDegrees: 14.6, longitudeDegrees: 121, ellipsoidalHeightMeters: 60, horizontalAccuracyMeters: 0.01, verticalAccuracyMeters: 0.02, satelliteCount: 20, fixDurationSeconds: 10, recordedAt: Date(timeIntervalSince1970: 0))
        let csv = CoordinateDelivery.csv([book], zone: zone)
        XCTAssertTrue(csv.contains(",16.000,楕円体高・標高"), csv)

        let here = GeodeticPosition(
            latitudeDegrees: 14.6, longitudeDegrees: 121, ellipsoidalHeightMeters: 60, horizontalAccuracyMeters: 0.01, verticalAccuracyMeters: 0.02,
            timestamp: Date(timeIntervalSince1970: 0), stage: .rtk, fixQuality: .rtkFix, receiver: .rtk
        )
        XCTAssertEqual(CoordinateText.siteHeight(here, zone: zone), "標高 16.000 m")
        XCTAssertEqual(CoordinateText.siteHeight(here, zone: 9), "標高 未計算")
        // 日本の系は番号を変えずに、国のジオイドだけを足す。切り出しは増やせて、範囲の外は出さない。
        func moved(_ latitude: Double) -> CrsGeoidGrid {
            var next = grid
            next.lat0 = latitude
            next.lon0 = 136
            return next
        }
        let held = SiteHeights(geoid: CrsGeoidRef(id: "jp", name: "試験"), grids: [moved(35), moved(36)])
        try SiteCrsStore.saveHeights(held, directory: directory)
        XCTAssertEqual(SiteCrsStore.heights(directory), held)
        WorldCrsRegistry.heights = held
        defer { WorldCrsRegistry.heights = nil }
        var japan = here
        japan.latitudeDegrees = 36.5
        japan.longitudeDegrees = 136.5
        XCTAssertEqual(CoordinateText.siteHeight(japan, zone: 7), "標高 16.000 m")
        japan.latitudeDegrees = 40
        XCTAssertEqual(CoordinateText.siteHeight(japan, zone: 7), "標高 未計算")
        try SiteCrsStore.saveHeights(nil, directory: directory)
        XCTAssertNil(SiteCrsStore.heights(directory))
    }

    func testOlderDefinitionsStayReadableAndJapanDropsTheSetting() throws {
        let root = folder.appendingPathComponent("two", isDirectory: true)
        let project = try ProjectStore.create(name: "Cebu", at: root)
        let directory = try ProjectStore.projectDirectory("Cebu", at: root)
        let entry = try XCTUnwrap(CrsChooser.utm(latitude: 10.3, longitude: 123.9))
        let first = try SiteCrsDefinition.make(entry: entry, pack: nil, id: WorldCrsRegistry.newID())
        var second = first
        second.id = WorldCrsRegistry.newID()
        second.calib = try CrsCalib.solve([CrsCalibPair(name: "1", n: 0, e: 0, designN: 10, designE: 20)])
        var held = try SiteCrsStore.confirm(project, definition: first, geoid: nil, directory: directory)
        held = try SiteCrsStore.confirm(held, definition: second, geoid: nil, directory: directory)
        try ProjectStore.save(held, at: root)
        WorldCrsRegistry.clear()
        var opened = try XCTUnwrap(ProjectStore.list(at: root).first)
        XCTAssertEqual(opened.crs, second)
        let a = try XCTUnwrap(PlaneRectangular.forward(latitudeDegrees: 10.3, longitudeDegrees: 123.9, zone: first.id))
        let b = try XCTUnwrap(PlaneRectangular.forward(latitudeDegrees: 10.3, longitudeDegrees: 123.9, zone: second.id))
        XCTAssertEqual(b.northingMeters - a.northingMeters, 10, accuracy: 1e-6)
        XCTAssertEqual(b.eastingMeters - a.eastingMeters, 20, accuracy: 1e-6)

        opened.zone = first.id
        try ProjectStore.save(opened, at: root)
        XCTAssertEqual(try ProjectStore.list(at: root).first?.crs, first, "番号と中身がそろう")
        opened.zone = 7
        try ProjectStore.save(opened, at: root)
        XCTAssertNil(try ProjectStore.list(at: root).first?.crs)
        XCTAssertEqual(PlaneZoneLabel.pickerZones(site: first.id), [first.id])
        XCTAssertEqual(PlaneZoneLabel.pickerZones(site: 7).count, 19)
    }

    func testJapaneseProjectFileStaysTheSame() throws {
        let root = folder.appendingPathComponent("japan", isDirectory: true)
        var project = try ProjectStore.create(name: "Nagoya", at: root)
        project.zone = 7
        try ProjectStore.save(project, at: root)
        let file = try ProjectStore.projectDirectory("Nagoya", at: root).appendingPathComponent("project.json")
        let before = try Data(contentsOf: file)
        try ProjectStore.save(XCTUnwrap(ProjectStore.list(at: root).first), at: root)
        XCTAssertEqual(before, try Data(contentsOf: file))
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("\"crs\""))
    }

    func testAlignmentOfAnotherWorldSystemIsNotUsed() {
        func record(_ zone: Int) -> AlignmentRecord {
            AlignmentRecord(
                name: "合わせ\(zone)", version: 1, createdAt: Date(timeIntervalSince1970: 1_700_000_000), zone: zone, axis: .cadEastNorth, lockScale: true,
                transform: Similarity2D(scale: 1, rotationDegrees: 0, translationEasting: 0, translationNorthing: 0), pairs: [], residualsMeters: [], rmsMeters: 0,
                accuracyTag: .mapGrade, stakeoutNotice: AlignmentAccuracy.stakeoutNotice, drawingFileName: "site.dxf")
        }
        let all = [record(7), record(9), record(10_000_001), record(10_000_002)]
        XCTAssertEqual(AlignmentChoice.usable(all, zone: 7).map(\.zone), [7, 9])
        XCTAssertEqual(AlignmentChoice.usable(all, zone: 10_000_002).map(\.zone), [10_000_002])
        XCTAssertEqual(AlignmentChoice.usable(all, zone: nil).count, 4)
    }
}

import XCTest
@testable import SurveyCore

final class ReceiverDriverTests: XCTestCase {
    private func driver(_ json: String, platform: String = "ios") throws -> ReceiverDriver? {
        try ReceiverDriverTable(serverJSON: Data(json.utf8), platform: platform).drivers["vidoc"]
    }

    private func json(version: Int = 1, edits: [(String, String)] = []) -> String {
        var text = ReceiverDriverTable.bundledJSON.replacingOccurrences(of: "\"version\":0", with: "\"version\":\(version)")
        for (old, new) in edits {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        return text
    }

    // MARK: 今の専用コードと同じ動き

    func testBundledViDocEqualsTheConstantsInCode() throws {
        for platform in ["ios", "android"] {
            let driver = try XCTUnwrap(self.driver(json(), platform: platform))
            XCTAssertEqual(driver.gatt, ReceiverProfile.viDoc.gatt)
            XCTAssertEqual(driver.boot, .viDoc)
            XCTAssertEqual(driver.chunkIntervalMs, ViDocLink.rtcmChunkIntervalMs)
            for room in [8, 20, 23, 182, 244, 512] {
                XCTAssertEqual(driver.chunkSize(maximumWriteLength: room), ViDocLink.chunkSize(maximumWriteLength: room))
            }
            XCTAssertTrue(driver.allowsRawCapture)
        }
    }

    /// 許す命令の集合が、専用コードで作れる命令の集合とちょうど同じ。
    func testPermittedFramesAreExactlyTheOnesTheCodeCanMake() throws {
        let driver = try XCTUnwrap(self.driver(json()))
        for command in UInt8.min...UInt8.max {
            for payload in UInt8.min...UInt8.max {
                for trailed in [true, false] {
                    var frame = Data([0x55, command, payload, UInt8(0x55) &+ command &+ payload])
                    if trailed { frame.append(ViDocProtocol.trailer) }
                    let made = ViDocProtocol.frame(command: command, payload: payload, trailed: trailed)
                    if made != nil { XCTAssertTrue(driver.permits(frame), "\(command) \(payload)") }
                    if made == nil, command != 0x0B { XCTAssertFalse(driver.permits(frame), "\(command) \(payload)") }
                }
            }
        }
        XCTAssertFalse(driver.permits(ViDocLink.startCommand))
        XCTAssertFalse(driver.permits(Data()))
    }

    private enum Event {
        case connect, text(String), reply(ViDocReply), tick, lightDown, lightFront, measureDown, measureFront
    }

    /// 接続から書き出しまでを、時刻つきの1本の並びにする。`driver` が nil なら専用コードの値。
    private func transcript(_ events: [(TimeInterval, Event)], driver: ReceiverDriver?) -> [String] {
        var boot = driver.map { ViDocBoot(script: $0.boot) } ?? ViDocBoot()
        var plan = ViDocCommandPlan()
        var outbound = ViDocOutbound()
        var log: [String] = []
        func enqueue(_ frames: [Data]) {
            for frame in frames where driver?.permits(frame) ?? true { outbound.enqueueCommand(frame) }
        }
        func enqueueBoot(_ command: Data?, _ now: TimeInterval) {
            guard let command else { return }
            if command == boot.script.start, plan.hasProbed { plan.noteRestart() }
            outbound.enqueueCommand(command)
            if command == boot.script.nmea { enqueue(plan.nmeaWasSent(at: now)) }
        }
        for (now, event) in events {
            switch event {
            case .connect: enqueueBoot(boot.onConnect(at: now), now)
            case .text(let line): enqueueBoot(boot.onNotify(line, at: now), now)
            case .reply(let reply): enqueue(plan.receive(reply, at: now))
            case .tick:
                enqueueBoot(boot.onTick(at: now), now)
                enqueue(plan.tick(at: now))
            case .lightDown: enqueue(plan.lightDown(at: now))
            case .lightFront: enqueue(plan.lightFront(at: now))
            case .measureDown: enqueue(plan.measureDown(seconds: 5, at: now))
            case .measureFront: enqueue(plan.measureFront(seconds: 5, at: now))
            }
            while let bytes = outbound.nextWrite(maximumChunkBytes: 180) {
                log.append("\(now) " + bytes.map { String(format: "%02X", $0) }.joined(separator: " "))
            }
        }
        return log
    }

    private func ticks(_ from: TimeInterval, _ to: TimeInterval) -> [(TimeInterval, Event)] {
        stride(from: from, through: to, by: 0.5).map { (time: TimeInterval) in (time, Event.tick) }
    }

    func testEveryWriteMatchesTheDedicatedCode() throws {
        let driver = try XCTUnwrap(self.driver(json()))
        let wait = "\u{02}df Ver_0.0.4\u{03}"
        let range = ViDocReply.range(startMillimetres: 0, endMillimetres: 0, distanceMillimetres: 1_200, quality: 10)
        var modern: [(TimeInterval, Event)] = [
            (0, .connect), (0.2, .text("ready")), (0.4, .reply(.switched)),
            (0.6, .reply(.version(label: "3.0.0 build 0 hw 1.5"))), (0.8, .text("$GNGGA,1")),
            (1, .reply(.angle(pitchDegrees: 1, rollDegrees: 0))), (1.1, .reply(.accel(x: 0, y: 0, z: 1))),
            (1.2, .reply(.mag(x: 0, y: 0, z: 1))), (1.3, .reply(.temperature(celsius: 20))),
            (2, .lightDown), (3, .measureDown)
        ]
        for step in 1...7 { modern.append((3 + Double(step) / 10, .reply(range))) }
        modern.append((5, .lightFront))
        modern.append((6, .measureFront))
        modern.append(contentsOf: ticks(6.5, 50))
        var legacy: [(TimeInterval, Event)] = [(0, .connect)]
        legacy.append(contentsOf: ticks(0.5, 4))
        legacy.append((4.2, .lightFront))
        legacy.append((4.3, .measureFront))
        legacy.append(contentsOf: ticks(4.5, 60))
        var retry: [(TimeInterval, Event)] = [
            (0, .connect), (0.5, .text("ready")), (1, .text(wait)), (4, .text(wait)), (4.5, .text("ready")),
            (8, .text(wait)), (8.5, .text("ready")), (9, .text("$GNGGA,1")), (20, .text("87% wait")), (20.5, .text("ready"))
        ]
        retry.append(contentsOf: ticks(21, 30))
        let scenes: [(String, [(TimeInterval, Event)])] = [("modern", modern), ("legacy", legacy), ("retry", retry)]
        for (name, scene) in scenes {
            let expected = transcript(scene, driver: nil)
            XCTAssertEqual(transcript(scene, driver: driver), expected, name)
            XCTAssertEqual(expected.first, "0.0 73 74 61 72 74 0D 0A", name)
            XCTAssertGreaterThan(expected.count, 5, name)
        }
    }

    /// viDoc はアプリが切れている間も NMEA を流し続けることがある（12/22 実機）。
    func testAlreadyStreamingViDocIsStillAskedForVersionAndTilt() {
        var boot = ViDocBoot()
        var plan = ViDocCommandPlan()
        XCTAssertEqual(boot.onConnect(at: 0), ViDocLink.startCommand)
        XCTAssertNil(boot.onNotify("$GNGGA,1", at: 0.1))
        XCTAssertEqual(plan.nmeaIsFlowing(at: 0.1), [])
        XCTAssertEqual(plan.nmeaIsFlowing(at: 1), [])
        XCTAssertEqual(plan.nmeaIsFlowing(at: 1.1), [ViDocProtocol.switchFrame()!])
        XCTAssertEqual(plan.nmeaIsFlowing(at: 1.2), [])
        XCTAssertEqual(plan.receive(.switched, at: 1.3), [ViDocProtocol.versionFrame()!])
        XCTAssertEqual(plan.receive(.version(label: "3.0.0"), at: 1.4), [ViDocProtocol.imu(.angle)!])
        XCTAssertEqual(plan.nmeaIsFlowing(at: 9), [])

        var again = ViDocCommandPlan()
        XCTAssertEqual(again.nmeaIsFlowing(at: 0), [])
        again.startWasSent()
        XCTAssertEqual(again.nmeaIsFlowing(at: 5), [])
        XCTAssertEqual(again.nmeaIsFlowing(at: 6).count, 1)

        // いつもの順で始まったときは、二重に出さない。
        var usual = ViDocCommandPlan()
        XCTAssertEqual(usual.nmeaIsFlowing(at: 0), [])
        XCTAssertEqual(usual.nmeaWasSent(at: 0.5).count, 1)
        XCTAssertEqual(usual.nmeaIsFlowing(at: 1.4), [])
    }

    // MARK: 確認できていないものは動かさない

    func testUnconfirmedLinkCorrectionOrStartMakesNoDriver() throws {
        let link = "\"platform\":\"ios\",\"transport\":\"ble\",\"service\":\"FFF0\",\"notify\":\"FFF1\",\"write\":\"FFF2\",\"check\":"
        let correction = "\"platform\":\"ios\",\"via\":\"same_link\",\"format\":\"rtcm3\",\"max_chunk\":180,\"interval_ms\":12,\"check\":"
        let start = "\"until\":\"ready\",\"wait_ms\":1000,\"check\":"
        for bad in ["guess", "unknown", "おそらく"] {
            XCTAssertNil(try driver(json(edits: [(link + "\"field\"", link + "\"\(bad)\"")])))
            XCTAssertNil(try driver(json(edits: [(correction + "\"code\"", correction + "\"\(bad)\"")])))
            XCTAssertNil(try driver(json(edits: [(start + "\"code\"", start + "\"\(bad)\"")])))
        }
        XCTAssertNil(try driver(json(edits: [("\"wait_ms\":1000,\"check\":\"code\"", "\"wait_ms\":1000")])))
        XCTAssertNotNil(try driver(json(edits: [(start + "\"code\"", start + "\"document\"")])))
    }

    func testUnconfirmedFramesAreNotPermitted() throws {
        let tilt = try XCTUnwrap(driver(json(edits: [("\"action\":\"tilt\",\"commands\":[11],\"payload\":[0,6],\"check\":\"field\"",
                                               "\"action\":\"tilt\",\"commands\":[11],\"payload\":[0,6],\"check\":\"guess\"")])))
        XCTAssertFalse(tilt.permits(try XCTUnwrap(ViDocProtocol.imu(.angle))))
        XCTAssertTrue(tilt.permits(try XCTUnwrap(ViDocProtocol.versionFrame())))
        let noOff = try XCTUnwrap(driver(json(edits: [("\"commands\":[5,21],\"payload\":[0,0],\"check\":\"code\"",
                                                "\"commands\":[5,21],\"payload\":[0,0],\"check\":\"unknown\"")])))
        XCTAssertFalse(noOff.permits(try XCTUnwrap(ViDocProtocol.lightOn(down: true, trailed: true))))
        XCTAssertFalse(noOff.permits(try XCTUnwrap(ViDocProtocol.range(down: true, speed: .auto, seconds: 5, trailed: true))))
        let raw = try XCTUnwrap(driver(json(edits: [("\"ubx_valset_ram\",\"check\":\"code\"", "\"ubx_valset_ram\",\"check\":\"guess\"")])))
        XCTAssertFalse(raw.allowsRawCapture)
    }

    func testStartRefusesAnythingButPlainText() throws {
        let start = "73 74 61 72 74 0D 0A"
        for bad in ["", "7", "ZZ", "55 08 00 5D", "B5 62 06 04 00 00 0A 2A", "24 3C 53 53 49 44 3E", "+7 74",
                    Array(repeating: "41", count: 65).joined(separator: " ")] {
            XCTAssertNil(try driver(json(edits: [(start, bad)])), bad)
        }
    }

    func testOneBrokenProfileDoesNotDropTheOthers() throws {
        let text = json(edits: [("\"profiles\":[{", "\"profiles\":[{\"id\":\"x\",\"links\":3},{")])
        XCTAssertNotNil(try driver(text))
        XCTAssertThrowsError(try driver(json(edits: [("\"schema\":1", "\"schema\":2")])))
        XCTAssertThrowsError(try driver("[]"))
    }

    /// Android だけの機種と、知らない欄（mode、nmea）が混ざっても、ViDoc は同じまま。ほかの機種は動かさない。
    func testAndroidOnlyAndReadOnlyRowsChangeNothingOnIPhone() throws {
        let tail = #""start":{"max_retries":0,"steps":[]},"frames":[],"raw_capture":null}"#
        let spp = #""links":[{"platform":"android","transport":"spp","check":"document"}],"#
        let correction = #""corrections":[{"platform":"android","via":"same_link","format":"rtcm3","max_chunk":180,"interval_ms":12,"check":"document"}],"#
        let rows = [
            #"{"id":"a-spp","# + spp + #""corrections":[],"# + tail,
            #"{"id":"drogger-rws","# + spp + correction + tail,
            #"{"id":"b-read","mode":"read_only","nmea":{"check":"document"},"links":[{"platform":"android","transport":"spp","check":"guess"}],"corrections":[],"# + tail
        ].joined(separator: ",")
        let text = json(version: 4, edits: [("\"profiles\":[{", "\"profiles\":[" + rows + ",{")])
        let library = ReceiverDriverLibrary(file: nil)
        XCTAssertTrue(try library.accept(Data(text.utf8)))
        XCTAssertEqual(library.driver(for: "vidoc"), ReceiverDriverTable.bundled.drivers["vidoc"])
        XCTAssertEqual(try Set(ReceiverDriverTable(serverJSON: Data(text.utf8)).drivers.keys), ["vidoc"])
    }

    // MARK: 端末に残す版

    func testLibraryKeepsNewerVersionAndFallsBackForViDoc() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/p.json")
        let library = ReceiverDriverLibrary(file: url)
        XCTAssertEqual(library.version, 0)
        XCTAssertTrue(try library.accept(Data(json(version: 3, edits: [("\"wait_ms\":1000", "\"wait_ms\":1500")]).utf8)))
        XCTAssertFalse(try library.accept(Data(json(version: 2).utf8)))
        let saved = ReceiverDriverLibrary(file: url)
        XCTAssertEqual(saved.version, 3)
        XCTAssertEqual(saved.driver(for: "vidoc")?.boot.readyWait, 1.5)
        XCTAssertTrue(try library.accept(Data(json(version: 4, edits: [("\"id\":\"vidoc\"", "\"id\":\"other\"")]).utf8)))
        XCTAssertEqual(library.driver(for: "vidoc"), ReceiverDriverTable.bundled.drivers["vidoc"])
        XCTAssertNil(library.driver(for: "drogger"))
    }

    func testRefreshAsksWithItsVersionAndSurvivesRefusal() async throws {
        let http = FakeServerHTTP()
        let store = MemoryAccountStore()
        store.put(ArtsAccount.Keys.device, "d-1")
        store.put(ArtsAccount.Keys.token, "t-1")
        let account = ArtsAccount(store: store, kind: "iphone", base: "https://srv.test", http: http)
        let library = ReceiverDriverLibrary(file: nil)
        let path = "GET /field/v1/receiver-profiles"
        http.routes[path] = (404, ["error": "no"])
        let missing = await account.refreshReceiverDrivers(into: library)
        XCTAssertEqual(missing, .kept)
        XCTAssertEqual(library.driver(for: "vidoc")?.boot, .viDoc)
        let body = try JSONSerialization.jsonObject(with: Data(json(version: 7).utf8)) as? [String: Any]
        http.routes[path] = (200, try XCTUnwrap(body))
        let first = await account.refreshReceiverDrivers(into: library)
        XCTAssertEqual(first, .updated)
        http.routes[path] = (304, [:])
        let second = await account.refreshReceiverDrivers(into: library)
        XCTAssertEqual(second, .unchanged)
        XCTAssertEqual(http.sent.last?.headers["If-None-Match"], "\"7\"")
    }
}

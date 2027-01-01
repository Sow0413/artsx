import XCTest
@testable import SurveyCore

final class GenericReceiverTests: XCTestCase {
    private func sentence(_ body: String) -> String {
        let sum = body.utf8.reduce(UInt8(0), ^)
        return "$\(body)*" + String(format: "%02X", Int(sum))
    }

    private let gga = "GNGGA,092750.000,3541.0000,N,13945.0000,E,4,12,0.9,40.5,M,36.7,M,2.0,1234"
    private let gst = "GNGST,092750.000,0.02,0.01,0.01,0,0.006,0.008,0.015"

    func testChecksum() {
        XCTAssertTrue(NMEAChecksum.isValid("$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,*47\r\n"))
        for bad in ["", "$", "$GPGGA,1", "$GPGGA,123519*00", "$GPGGA*", "GPGGA*47", "$A*GG"] {
            XCTAssertFalse(NMEAChecksum.isValid(bad), bad)
        }
    }

    func testPortIsChosenByRealSentencesAcrossSplitPackets() {
        var finder = NMEAPortFinder()
        let text = Data((sentence(gst) + "\r\n" + sentence(gga) + "\r\n").utf8)
        XCTAssertFalse(finder.feed(Data(repeating: 0xB5, count: 5_000), port: "binary"))
        XCTAssertFalse(finder.feed(Data("$GNGGA,broken*00\r\n$GNGGA,broken*00\r\n".utf8), port: "broken"))
        XCTAssertFalse(finder.feed(text.prefix(40), port: "nmea"))
        XCTAssertTrue(finder.feed(text.dropFirst(40), port: "nmea"))
        XCTAssertEqual(finder.found, "nmea")
        XCTAssertFalse(finder.feed(text, port: "other"))
    }

    func testSentencesWithoutPositionDoNotChooseAPort() {
        var finder = NMEAPortFinder()
        let line = Data((sentence(gst) + "\r\n").utf8)
        for _ in 0..<5 { XCTAssertFalse(finder.feed(line, port: "a")) }
    }

    func testCorrectionsGoOnlyToKnownSerialPorts() {
        XCTAssertEqual(NMEAPortFinder.correctionCharacteristic(service: "ffe0"), "FFE1")
        XCTAssertEqual(
            NMEAPortFinder.correctionCharacteristic(service: "6e400001-b5a3-f393-e0a9-e50e24dcca9e"),
            "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
        )
        XCTAssertNil(NMEAPortFinder.correctionCharacteristic(service: "FFF0"))
        XCTAssertTrue(NMEAPortFinder.isStandardService("180a"))
    }

    func testStrictParserLeavesUnknownsUnknown() throws {
        var parser = NMEAParser(strict: true)
        XCTAssertNil(parser.consume("$" + gga + "*00"))
        let alone = try XCTUnwrap(parser.consume(sentence(gga)))
        XCTAssertEqual(alone.fixQuality, .rtkFix)
        XCTAssertLessThan(alone.horizontalAccuracyMeters, 0)
        XCTAssertLessThan(alone.verticalAccuracyMeters, 0)
        XCTAssertNil(parser.consume(sentence(gst)))
        XCTAssertEqual(try XCTUnwrap(parser.consume(sentence(gga))).horizontalAccuracyMeters, 0.01, accuracy: 1e-6)
        let later = gga.replacingOccurrences(of: "092750", with: "092800")
        XCTAssertLessThan(try XCTUnwrap(parser.consume(sentence(later))).horizontalAccuracyMeters, 0)
        let noGeoid = gga.replacingOccurrences(of: "36.7", with: "")
        XCTAssertNil(try XCTUnwrap(parser.consume(sentence(noGeoid))).ellipsoidalHeightMeters)
    }

    func testAccuracySurvivesMidnight() throws {
        var parser = NMEAParser(strict: true)
        _ = parser.consume(sentence(gst.replacingOccurrences(of: "092750", with: "235959")))
        let next = gga.replacingOccurrences(of: "092750", with: "000000")
        XCTAssertGreaterThan(try XCTUnwrap(parser.consume(sentence(next))).horizontalAccuracyMeters, 0)
    }

    func testGenericIsAlwaysOfferedAndSelectable() throws {
        let row = #"{"schema":1,"version":2,"profiles":[],"models":[{"id":"generic-nmea","maker":"X","name":"偽","profiles":[]},{"id":"y","maker":"Y","name":"Y","profiles":[]}]}"#
        let database = try ReceiverDatabase(serverJSON: Data(row.utf8))
        XCTAssertEqual(database.models.filter { $0.id == "generic-nmea" }, [ReceiverCatalog.generic])
        XCTAssertTrue(ReceiverCatalog.generic.profile.connectable)
        XCTAssertFalse(ReceiverProfile.genericNMEA.matches(localName: "ViDoc 12"))
    }

    func testAbilitiesAreStatedPerModel() {
        XCTAssertEqual(ReceiverProfile.viDoc.correctionLine(), "送れる")
        XCTAssertTrue(ReceiverProfile.viDoc.sendsCorrections)
        XCTAssertFalse(ReceiverProfile.droggerBLE.sendsCorrections)
        XCTAssertEqual(ReceiverProfile.droggerBLE.correctionLine(), "このアプリからは送れない（送り方が未確認）")
        XCTAssertTrue(ReceiverProfile.allyNavR10.sendsCorrections)
        XCTAssertEqual(ReceiverProfile.allyNavR10.correctionLine(), "送れる")
        XCTAssertTrue(ReceiverProfile.viDoc.rawLine.hasPrefix("残せる"))
        XCTAssertNil(ReceiverProfile.viDoc.antennaLine)
        XCTAssertEqual(ReceiverProfile.genericNMEA.correctionLine(), "つなぐと分かる")
        XCTAssertEqual(ReceiverProfile.genericNMEA.correctionLine(port: false), "このアプリからは送れない")
        XCTAssertNotNil(ReceiverProfile.genericNMEA.antennaLine)
        XCTAssertEqual(ReceiverProfile.pending.rawLine, "不明")
    }
}

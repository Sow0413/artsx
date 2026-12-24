import XCTest
@testable import SurveyCore

final class CommLogTests: XCTestCase {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("commlog-\(UUID().uuidString)", isDirectory: true)
    }

    private func sentence(_ body: String) -> String {
        "$\(body)*\(NTRIPExchange.checksum(body))"
    }

    private func read(_ log: CommLog) -> String {
        log.fileURLs().compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
    }

    func testNMEASequenceIsLoggedInOrderWithBadChecksumAndFixDrops() {
        let log = CommLog(directory: tempDir())
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        let fix = sentence("GNGGA,000000.00,3500.0000,N,13500.0000,E,4,12,0.8,10.0,M,0.0,M,,")
        let bad = "$GNGGA,000001.00,3500.0000,N,13500.0000,E,4,12,0.8,10.0,M,0.0,M,,*00"
        let flt = sentence("GNGGA,000002.00,3500.0000,N,13500.0000,E,5,10,1.0,10.0,M,0.0,M,,")
        let single = sentence("GNGGA,000003.00,3500.0000,N,13500.0000,E,1,6,2.0,10.0,M,0.0,M,,")
        for s in [fix, bad, flt, single] { log.logNMEA(s, gnssUTC: t, at: t) }
        let text = read(log)
        let order = ["FIX 衛星数=12", "NMEA-BAD", "FLOAT 衛星数=10", "単独 衛星数=6"]
        var from = text.startIndex
        for key in order {
            guard let range = text.range(of: key, range: from..<text.endIndex) else {
                return XCTFail("\(key) が順に無い:\n\(text)")
            }
            from = range.upperBound
        }
        XCTAssertTrue(text.contains("gnss=2023-11-14T22:13:20.000Z"), text)
        XCTAssertFalse(text.contains("NMEA-BAD $GNGGA,000000"))
    }

    func testDisconnectReconnectIsRecorded() {
        let log = CommLog(directory: tempDir())
        log.log(.link, "切断 理由=BLE")
        log.log(.link, "つなぎ直し 1回目")
        let text = read(log)
        XCTAssertTrue(text.contains("LINK 切断"))
        XCTAssertTrue(text.contains("LINK つなぎ直し"))
        XCTAssertLessThan(text.range(of: "切断")!.lowerBound, text.range(of: "つなぎ直し")!.lowerBound)
    }

    func testOldestFilesAreDeletedAndNewestSurvives() {
        let log = CommLog(directory: tempDir(), maxFileBytes: 300, maxTotalBytes: 900)
        for i in 0..<60 {
            log.log(.link, "行\(i) " + String(repeating: "x", count: 40))
            log.flush()
        }
        let urls = log.fileURLs()
        let total = urls.reduce(0) { $0 + ((try? Data(contentsOf: $1).count) ?? 0) }
        XCTAssertLessThanOrEqual(total, 900 + 300)
        XCTAssertTrue(read(log).contains("行59"))
        XCTAssertFalse(read(log).contains("行0 "))
        XCTAssertGreaterThan(urls.count, 1)
    }

    func testCredentialsAreNeverWritten() {
        let log = CommLog(directory: tempDir())
        log.log(.ntrip, "GET /M HTTP/1.1 Authorization: Basic dXNlcjpwYXNz password=hunter2")
        let text = read(log)
        XCTAssertFalse(text.contains("dXNlcjpwYXNz"))
        XCTAssertFalse(text.contains("hunter2"))
    }

    func testDisabledWritesNothing() {
        let log = CommLog(directory: tempDir(), enabled: false)
        log.log(.link, "x")
        XCTAssertEqual(log.summary().files, 0)
    }
}

import XCTest
@testable import SurveyCore

final class CSVTextTests: XCTestCase {
    func testFieldsWithCommaQuoteAndNewlineRoundTrip() {
        let values = ["T1", "杭,北側", "\"仮\"", "1行目\n2行目", "", " 空白 "]
        let text = CSVText.row(["a", "b", "c", "d", "e", "f"]) + "\r\n" + CSVText.row(values) + "\n"
        let rows = CSVText.rows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1], values)
    }

    func testPlainFieldsStayUnquoted() {
        XCTAssertEqual(CSVText.row(["T1", "35.1", "FIX"]), "T1,35.1,FIX")
    }

    func testBOMBlankLinesAndDuplicateHeadersDoNotBreakReading() {
        let rows = CSVText.rows("\u{FEFF}点名,北,北\n\nT1,1,2\n")
        XCTAssertEqual(rows.first?.first, "点名")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(CSVText.headerIndex(rows[0])["北"], 1)
    }

    func testBookCSVWithACommaInTheSourceReadsBack() {
        let entry = CoordinateBookEntry(
            name: "T,1",
            latitudeDegrees: 35.1,
            longitudeDegrees: 136.9,
            ellipsoidalHeightMeters: 10,
            horizontalAccuracyMeters: 0.02,
            verticalAccuracyMeters: nil,
            satelliteCount: nil,
            fixDurationSeconds: 0,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            kind: "下見",
            source: "現場\"A\""
        )
        let csv = "\u{FEFF}" + CoordinateDelivery.csv([entry], zone: 7)
        let back = CoordinateExchange.parseCSV(csv, zone: 7)
        XCTAssertEqual(back.map(\.name), ["T,1"])
        XCTAssertEqual(back.first?.source, "現場\"A\"")
        XCTAssertEqual(back.first?.latitudeDegrees ?? 0, 35.1, accuracy: 1e-8)
    }
}

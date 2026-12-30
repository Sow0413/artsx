import Foundation
import XCTest
@testable import SurveyCore

final class HelpCatalogTests: XCTestCase {
    func testBundledHelpLoadsEveryTopic() throws {
        let book = try HelpCatalog.bundled()
        XCTAssertEqual(book.topics.map(\.id), HelpCatalog.requiredTopicIDs)
        for topic in book.topics {
            XCTAssertFalse(topic.title.isEmpty, topic.id)
            XCTAssertFalse(topic.steps.isEmpty, topic.id)
            XCTAssertFalse(topic.notes.isEmpty, topic.id)
        }
        XCTAssertEqual(book.topic(id: "r10")?.title, "AllyNav R10 をつなぐ")
        XCTAssertTrue(book.topic(id: "r10")?.steps.joined().contains("「R10」") == true)
        XCTAssertTrue(book.topic(id: "r10")?.notes.joined().contains("iPhoneでは未確認") == true)
        XCTAssertTrue(book.topic(id: "same_name")?.steps.joined().contains("日時") == true)
        XCTAssertTrue(book.topic(id: "same_name")?.notes.joined().contains("「図面」") == true)
        XCTAssertTrue(book.topic(id: "server_send")?.steps.joined().contains("「送る」") == true)
        XCTAssertTrue(book.topic(id: "align")?.steps.joined().contains("「この位置で使う」") == true)
    }

    func testEveryQuestionMarkPointsAtARealTopic() throws {
        let book = try HelpCatalog.bundled()
        XCTAssertFalse(HelpAnchor.allCases.isEmpty)
        for anchor in HelpAnchor.allCases {
            let topic = book.topic(id: anchor.topicID)
            XCTAssertNotNil(topic, "「？」\(anchor.rawValue) が無い項目 \(anchor.topicID) を指している")
            XCTAssertEqual(topic?.id, anchor.topicID)
        }
        XCTAssertEqual(HelpAnchor.rtk.topicID, "receiver")
        XCTAssertEqual(HelpAnchor.r10.topicID, "r10")
        XCTAssertEqual(HelpAnchor.sameName.topicID, "same_name")
    }

    func testRejectsBrokenHelp() {
        XCTAssertThrowsError(try HelpCatalog.load(from: Data("{}".utf8)))
        let empty = Data(#"{"topics":[]}"#.utf8)
        XCTAssertThrowsError(try HelpCatalog.load(from: empty))
        let missing = Data(#"{"topics":[{"id":"start","title":"準備","steps":["開く"],"notes":[]}]}"#.utf8)
        XCTAssertThrowsError(try HelpCatalog.load(from: missing))
    }
}

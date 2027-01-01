import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

final class LabelTests: XCTestCase {
    func testResultJSONCarriesLabelAndOmitsEmptyFields() {
        var observation = CommonObservation(
            obsID: "o1", siteID: "S-1", pointID: "P1", packVersion: 1, workClass: "stakeout",
            observedAt: Date(timeIntervalSince1970: 1_700_000_000), durationS: 10, solution: "fix"
        )
        XCTAssertNil(observation.toJSON()["label"])
        observation.measuredName = "K6"
        observation.name2 = "2号機"
        let label = observation.toJSON()["label"] as? [String: Any]
        XCTAssertEqual(label?["schema"] as? String, "artsx-label/1")
        XCTAssertEqual(label?["name"] as? String, "K6")
        XCTAssertEqual(label?["name2"] as? String, "2号機")

        observation.measuredName = "  "
        observation.name2 = String(repeating: "あ", count: 65)
        XCTAssertNil(observation.toJSON()["label"])

        observation.measuredName = "K6"
        observation.name2 = ""
        let onlyName = observation.toJSON()["label"] as? [String: Any]
        XCTAssertEqual(onlyName?["name"] as? String, "K6")
        XCTAssertNil(onlyName?["name2"])
    }

    func testPointStatesDecodeLastLabelAndLegacyRows() async throws {
        StubServer.set { method, path, _ in
            if method == "GET", path == "/v1/sites/S-1/board" {
                return (200, ["assign_version": 1, "crs": "JGD2011/9", "rovers": []] as [String: Any])
            }
            guard method == "GET", path == "/v1/sites/S-1/points" else {
                return (404, ["error": "no_route"] as [String: Any])
            }
            return (200, [
                "points": [
                    ["pid": "P1", "name": "杭1", "state": "done", "last_label": ["name": "K6", "name2": "2号機"]],
                    ["pid": "P2", "state": "open", "last_label": NSNull()],
                    ["pid": "P3", "state": "open"],
                ],
                "rovers": [],
            ] as [String: Any])
        }
        let commander = StubServer.commander()
        try await commander.adoptSite("S-1")
        let states = try await commander.pointStates()
        XCTAssertEqual(states.points[0].lastLabel, MeasuredLabel(name: "K6", name2: "2号機"))
        XCTAssertEqual(states.points[0].lastLabel?.note, "測った名前 K6（2号機）")
        XCTAssertNil(states.points[1].lastLabel)
        XCTAssertNil(states.points[2].lastLabel)
        XCTAssertEqual(states.points[0].pid, "P1")
    }

    func testChangesetKeepsTheMeasuredLabel() async throws {
        StubServer.set { method, path, _ in
            if method == "GET", path == "/v1/sites/S-1/assignment" {
                return (200, ["rover_no": "R01", "points": ["P1"], "crs": "JGD2011/9"] as [String: Any])
            }
            return (200, ["ok": true] as [String: Any])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let client = GatewayClient(
            config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "phone", token: { "t" }),
            session: URLSession(configuration: configuration)
        )
        let child = Child(client: client)
        _ = try await child.assignment(site: "S-1")
        let queued = await child.recordObservation(site: "S-1", pointUUID: "u1", name: "K6", obsID: "o-label", fix: "FIX", n: 1, e: 2, name2: "2号機")
        XCTAssertTrue(queued)
        _ = await child.queue.flush(child.client)
        let body = StubServer.hits.last { $0.path == "/v1/sites/S-1/changesets" }?.body
        let points = body?["points"] as? [[String: Any]]
        let observations = points?.first?["observations"] as? [[String: Any]]
        let label = observations?.first?["label"] as? [String: Any]
        XCTAssertEqual(label?["schema"] as? String, "artsx-label/1")
        XCTAssertEqual(label?["name"] as? String, "K6")
        XCTAssertEqual(label?["name2"] as? String, "2号機")
    }
}

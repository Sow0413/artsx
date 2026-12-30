import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

final class CommandTowerDemoTests: XCTestCase {
    func testSiteIsFictionalAndOnOpenLawn() {
        XCTAssertEqual(CommandTowerDemoSite.siteName, "みどり野公園")
        XCTAssertEqual(CommandTowerDemoSite.spots.count, 12)
        XCTAssertFalse(CommandTowerDemoSite.siteName.contains("000000"))
        for spot in CommandTowerDemoSite.spots {
            XCTAssertEqual(spot.latitude, CommandTowerDemoSite.originLatitude, accuracy: 0.01)
            XCTAssertEqual(spot.longitude, CommandTowerDemoSite.originLongitude, accuracy: 0.01)
        }
        let host = CommandTowerDemoGateway.canInit(with: URLRequest(url: URL(string: "https://example.com/v1")!))
        XCTAssertFalse(host)
        XCTAssertTrue(CommandTowerDemoGateway.canInit(with: URLRequest(url: URL(string: "https://demo.invalid/v1/sites/DEMO/board")!)))
    }

    func testRoversWalkAndProgressGrows() {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let server = CommandTowerDemoServer(now: now, clock: { now })
        let before = server.roverSnapshot()
        now = now.addingTimeInterval(6)
        let after = server.roverSnapshot()
        XCTAssertEqual(before.count, 4)
        let moved = zip(before, after).contains { hypot($0.lat - $1.lat, $0.lon - $1.lon) > 0.000001 }
        XCTAssertTrue(moved, "子機が歩いていない")
        XCTAssertNotEqual(before[0].heading, after[0].heading)

        now = now.addingTimeInterval(180)
        let later = server.reply(method: "GET", path: "/v1/sites/DEMO/board", body: nil)
        let rovers = (later.json as? [String: Any])?["rovers"] as? [[String: Any]] ?? []
        let done = rovers.reduce(0) { $0 + (($1["done"] as? Int) ?? 0) }
        XCTAssertGreaterThan(done, 2, "測り終えても進捗が増えない")
        XCTAssertFalse(server.pendingObservations().isEmpty)
    }

    @MainActor
    func testApproveDenyRemoveAssignReviewAndClose() async {
        let session = CommandTowerDemoSession(now: Date(timeIntervalSince1970: 1_800_000_000))
        await session.bootstrap()
        let store = session.store
        XCTAssertEqual(store.board?.siteName, "みどり野公園")
        XCTAssertEqual(store.header.titleText, "みどり野公園")
        XCTAssertEqual(store.requests.requests.count, 2)
        XCTAssertGreaterThanOrEqual(store.review.pendingCount, 2)

        await store.approve("req-a")
        await store.tick()
        XCTAssertTrue(store.board?.rovers.contains { $0.roverNo == "R05" } ?? false, store.requests.message ?? "")

        await store.requests.deny("req-b")
        XCTAssertTrue(store.requests.requests.isEmpty)

        store.selectRover("R04")
        await store.removeSelectedRover()
        await store.tick()
        XCTAssertFalse(store.board?.rovers.contains { $0.roverNo == "R04" } ?? true)

        await store.assignment.load()
        store.assignment.unassign(["P9", "P10", "P11"])
        try? store.assignment.assign(["P11"], to: "R01")
        let saved = await store.assignment.save()
        XCTAssertTrue(saved, store.assignment.message ?? "")
        XCTAssertEqual(store.assignment.saved[PointName.key("P11")], "R01")

        store.review.setReason("デモの確認", for: "obs-demo-seed-2")
        let held = await store.review.decide("obs-demo-seed-2", .hold)
        XCTAssertTrue(held)
        let adopted = await store.review.decide("obs-demo-seed-1", .adopt)
        XCTAssertTrue(adopted, store.review.message ?? "")
        XCTAssertTrue(store.review.unsent.isEmpty, store.review.message ?? "")

        await store.joinQR.issue()
        XCTAssertNotNil(store.joinQR.payload)
        await store.joinQR.revoke()

        store.selectPoint("P1")
        XCTAssertEqual(store.points.selectedRow?.point.name, "P1")
        store.selectControlPoint("CP1")
        XCTAssertEqual(store.controls.selectedID, "CP1")
        store.setApplyControlCorrection(true)
        XCTAssertTrue(store.controls.applyCorrectionToDisplay)

        let snap = store.createSnapshot()
        XCTAssertNotNil(snap)

        let closed = await store.closeSite(confirmed: true)
        XCTAssertTrue(closed)
    }

    func testUnknownPostIsNotSilentSuccess() {
        let server = CommandTowerDemoServer()
        let reply = server.reply(method: "POST", path: "/v1/sites/DEMO/unknown", body: [:])
        XCTAssertEqual(reply.status, 404)
    }
}

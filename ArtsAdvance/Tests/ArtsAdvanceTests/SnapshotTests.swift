import XCTest
import Foundation
import SurveyCore
@testable import ArtsAdvance

@MainActor
final class SnapshotTests: XCTestCase {
    func testRoundTripKeepsTheSameContents() throws {
        let snap = try sample()
        let data = try SurveySnapshotCodec.encode(snap)
        let opened = SurveySnapshotCodec.open(data, expecting: SnapshotExpectation(siteID: "S-1", crs: "JGD2011/6"))
        let back = try XCTUnwrap(opened.snapshot)
        XCTAssertEqual(back.plan, snap.plan)
        XCTAssertEqual(back.observations, snap.observations)
        XCTAssertEqual(back.reviews, snap.reviews)
        XCTAssertEqual(back.assignment, snap.assignment)
        XCTAssertEqual(back.controlPoints, snap.controlPoints)
        XCTAssertEqual(back.corrections, snap.corrections)
        XCTAssertEqual(back.siteID, "S-1")
        XCTAssertEqual(back.crs, "JGD2011/6")
        XCTAssertEqual(back.version, 1)
        XCTAssertEqual(back.format, SurveySnapshotFormat.name)
        XCTAssertEqual(Set(back.parts.keys), Set(SurveySnapshotCodec.partNames))
        for name in SurveySnapshotCodec.partNames {
            XCTAssertEqual(back.parts[name]?.sha256.count, 64, name)
        }
    }

    func testOneChangedByteIsRejectedBySHA256() throws {
        var data = try SurveySnapshotCodec.encode(try sample())
        let needle = Data("\"northing\":3".utf8)
        let range = try XCTUnwrap(data.range(of: needle), "計画点 P2 の北座標がファイルに無い")
        data[range.upperBound - 1] = UInt8(ascii: "9")
        let opened = SurveySnapshotCodec.open(data, expecting: SnapshotExpectation(siteID: "S-1", crs: "JGD2011/6"))
        guard case .rejected(let reject) = opened else {
            return XCTFail("1バイト変えたファイルを受けてしまった")
        }
        XCTAssertEqual(reject, .hashMismatch("plan"))
        XCTAssertTrue(reject.reason.contains("SHA256"))
    }

    func testVersionSiteAndCRSMismatchAreRejectedWithReasons() throws {
        let data = try SurveySnapshotCodec.encode(try sample())

        var badVersion = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        badVersion["version"] = 9
        let versionData = try JSONSerialization.data(withJSONObject: badVersion)
        let versionOpen = SurveySnapshotCodec.open(versionData, expecting: SnapshotExpectation(siteID: "S-1", crs: "JGD2011/6"))
        XCTAssertEqual(versionOpen.reason, SnapshotReject.badVersion(found: 9, expected: 1).reason)

        let siteOpen = SurveySnapshotCodec.open(data, expecting: SnapshotExpectation(siteID: "OTHER", crs: "JGD2011/6"))
        XCTAssertEqual(siteOpen.reason, SnapshotReject.siteMismatch(found: "S-1", expected: "OTHER").reason)

        let crsOpen = SurveySnapshotCodec.open(data, expecting: SnapshotExpectation(siteID: "S-1", crs: "JGD2011/9"))
        XCTAssertEqual(crsOpen.reason, SnapshotReject.crsMismatch(found: "JGD2011/6", expected: "JGD2011/9").reason)
    }

    func testReceivingTheSameSnapshotTwiceDoesNotDuplicate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-dup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = SnapshotArchive(directory: dir)
        let data = try SurveySnapshotCodec.encode(try sample())
        let first = try archive.receive(data, expecting: SnapshotExpectation(siteID: "S-1", crs: "JGD2011/6"), at: Date(timeIntervalSince1970: 1_800_000_100))
        let second = try archive.receive(data, expecting: SnapshotExpectation(siteID: "S-1", crs: "JGD2011/6"), at: Date(timeIntervalSince1970: 1_800_000_200))
        guard case .stored(let stored) = first else { return XCTFail("最初の受け取りが残っていない") }
        guard case .duplicate(let again) = second else { return XCTFail("同じファイルが二重に残った") }
        XCTAssertEqual(again.id, stored.id)
        XCTAssertEqual(archive.loadIndex().count, 1)
        XCTAssertEqual(archive.loadIndex().first?.receivedAt, stored.receivedAt)
    }

    func testImportDoesNotOverwriteAPointWithTheSameName() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-book-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let existing = CoordinateBookEntry(
            name: "P1", latitudeDegrees: 36.1, longitudeDegrees: 136.1,
            ellipsoidalHeightMeters: 10, horizontalAccuracyMeters: 0.02, verticalAccuracyMeters: 0.03,
            satelliteCount: 12, fixDurationSeconds: 10, recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            kind: "基準点", source: "手入力"
        )
        try CoordinateBookStore.upsert([existing], projectDirectory: dir)
        let snap = try sample()
        let result = try SnapshotBookImport.importPlan(
            from: snap, projectDirectory: dir, existingNames: ["P1"],
            recordedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        XCTAssertTrue(result.added.contains(where: { $0.name == "P1" }))
        let rows = CoordinateBookStore.entries(projectDirectory: dir).filter { $0.name == "P1" }
        XCTAssertEqual(rows.count, 2)
        let kept = try XCTUnwrap(rows.first { $0.source == "手入力" })
        XCTAssertEqual(kept.latitudeDegrees, 36.1, accuracy: 0.0000001)
        XCTAssertEqual(kept.source, "手入力")
        XCTAssertTrue(CoordinateBookStore.entries(projectDirectory: dir).contains(where: { $0.name == "P2" }))
        let again = try SnapshotBookImport.importPlan(
            from: snap, projectDirectory: dir, existingNames: ["P1"],
            recordedAt: Date(timeIntervalSince1970: 1_800_000_100)
        )
        XCTAssertTrue(again.added.isEmpty)
        XCTAssertEqual(CoordinateBookStore.entries(projectDirectory: dir).filter { $0.name == "P1" }.count, 2)
    }

    func testSnapshotKeepsSavedAssignmentAndLeavesTheDraftOut() async throws {
        StubServer.set { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/sites/S-1/board"):
                return (200, Synth.board([Synth.rover("R01"), Synth.rover("R02")]))
            case ("GET", "/v1/sites/S-1/points"):
                return (200, ["assign_version": 1, "points": [["pid": "P1", "name": "P1", "rover_no": "R01"]]])
            default:
                return (404, ["error": "no_route"])
            }
        }
        let store = AdvanceStore(commander: StubServer.commander(), surveyor: "sv", clock: ManualClock(), plan: Synth.plan(3))
        await store.open(siteID: "S-1")
        try store.assignment.assign(["P2"], to: "R02")
        XCTAssertEqual(store.assignment.saved["P1"], "R01")
        XCTAssertEqual(store.assignment.draft["P2"], "R02")
        let snap = try XCTUnwrap(store.createSnapshot())
        XCTAssertEqual(snap.assignment.map(\.point), ["P1"])
        XCTAssertEqual(snap.assignment.first?.rover, "R01")
        XCTAssertFalse(snap.assignment.contains(where: { $0.point == "P2" }))
        XCTAssertNotNil(store.lastSnapshotURL)
        let data = try XCTUnwrap(store.lastSnapshotData)
        let back = try XCTUnwrap(SurveySnapshotCodec.open(data).snapshot)
        XCTAssertEqual(back.assignment, snap.assignment)
    }

    func testRejectedReceiveIsNotStored() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-reject-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = SnapshotArchive(directory: dir)
        let data = try SurveySnapshotCodec.encode(try sample())
        let outcome = try archive.receive(data, expecting: SnapshotExpectation(siteID: "OTHER", crs: "JGD2011/6"), at: Date())
        guard case .rejected(let reject) = outcome else { return XCTFail("現場違いを残してしまった") }
        XCTAssertTrue(reject.reason.contains("現場が違います"))
        XCTAssertTrue(archive.loadIndex().isEmpty)
    }

    private func sample() throws -> SurveySnapshot {
        let recorded = Date(timeIntervalSince1970: 1_800_000_000)
        var ledger = ReviewLedger()
        let candidate = ReviewCandidate(obsID: "obs-1", pointUUID: "pt-p1", pointName: "P1", roverNo: "R01",
                                        solution: .fix, northing: 1.01, easting: 0.02)
        _ = try ledger.decide(candidate, .adopt, reason: nil, by: "sv", at: recorded)
        var inbox = ObservationInbox()
        _ = inbox.receive(candidate)
        let correction = ControlCorrection(
            pointID: "CP1", pointName: "基準点A",
            instrument: InstrumentState(receiver: .rtk, stage: .rtk, fixQuality: .rtkFix),
            acquiredAt: recorded, eastMeters: 0.04, northMeters: -0.02, verticalMeters: 0.01,
            horizontalScatterMeters: 0.01, verticalScatterMeters: 0.01, roundCount: 3, active: true)
        return try SurveySnapshotCodec.make(
            siteID: "S-1", siteNo: "123456", crs: "JGD2011/6", createdAt: recorded, createdBy: "iA",
            assignVersion: 1, pack: PackRef(version: 2, sha256: "abc"),
            plan: [PlannedPoint(name: "P1", northing: 1, easting: 2), PlannedPoint(name: "P2", northing: 3, easting: 4)],
            observations: [ObservedMark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "P1", workID: "w", solution: .fix, northing: 1.01, easting: 2.02, recordedAt: recorded)],
            reviews: SnapshotReviews(ledger: ledger, inbox: inbox),
            savedAssignment: ["P1": "R01"],
            pointNames: ["P1": "P1", "P2": "P2"],
            controlPoints: [ControlPoint(id: "CP1", name: "基準点A", kind: "三角点", latitudeDegrees: 36, longitudeDegrees: 136)],
            corrections: CorrectionStore(corrections: [correction])
        )
    }
}

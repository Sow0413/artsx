import XCTest
@testable import SurveyCore

final class ReceiverProfileTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "receiver-profile-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return store
    }

    func testRegistryHasEveryRegisteredReceiver() {
        let registered = ReceiverCatalog.registered(ReceiverRegistry.table)
        XCTAssertEqual(registered.filter { $0.registrations[0].hasPrefix("1級") }.count, 179)
        XCTAssertEqual(registered.filter { $0.registrations[0].hasPrefix("2級") }.count, 13)
        XCTAssertEqual(Set(ReceiverCatalog.models.map(\.id)).count, ReceiverCatalog.models.count)
    }

    func testFixedStationsAreNotOffered() {
        let registered = ReceiverCatalog.registered(ReceiverRegistry.table)
        let offered = Set(ReceiverCatalog.bundledModels.map(\.id))
        XCTAssertTrue(ReceiverRegistry.fixedStations.isSubset(of: Set(registered.map(\.id))))
        XCTAssertTrue(offered.isDisjoint(with: ReceiverRegistry.fixedStations))
        XCTAssertEqual(registered.filter { offered.contains($0.id) }.count, 171)
        XCTAssertTrue(offered.isSuperset(of: ["vidoc", "allynav-r10", "gsi-1-247", "drogger-rws-dc03"]))
        let dc03 = ReceiverCatalog.bundledModels.first { $0.id == "drogger-rws-dc03" }
        XCTAssertEqual(dc03?.name, "RWS.DC03")
        XCTAssertEqual(dc03?.profile.id, "drogger-ble")
        XCTAssertTrue(dc03?.profile.connectable == true)
        XCTAssertTrue(dc03?.profile.matches(localName: "RWS.DC03") == true)
    }

    func testOnlyKnownPortsAreConnectable() {
        XCTAssertEqual(
            Set(ReceiverCatalog.connectable.map(\.name)),
            ["ViDoc", "その他（標準NMEA）", "RWS", "RWS.DC03", "DG-PRO1RWS", "RZS.D", "R10"]
        )
    }

    func testViDocKeepsItsPortAndDiscovery() {
        let profile = ReceiverProfile.viDoc
        XCTAssertEqual(profile.gatt, ReceiverGATT(service: "FFF0", notify: "FFF1", write: "FFF2"))
        XCTAssertTrue(profile.matches(localName: "", serviceDataUUIDs: ["FFE1"]))
        XCTAssertFalse(profile.matches(localName: "RZS.1234"))
    }

    func testDroggerIsFoundByNameAndGetsNoViDocCommands() {
        let profile = ReceiverProfile.droggerBLE
        XCTAssertTrue(profile.matches(localName: "RZS.1234"))
        XCTAssertTrue(profile.matches(localName: "RWS.abcd"))
        XCTAssertTrue(profile.matches(localName: "", serviceUUIDs: ["0baba001-0000-1000-8000-00805f9b34fb"]))
        XCTAssertFalse(profile.matches(localName: "ViDoc 12"))
        XCTAssertFalse(profile.matches(localName: "", serviceDataUUIDs: ["FFE1"]))
        XCTAssertEqual(profile.handshake, .streaming)
        XCTAssertTrue(profile.capabilities.isEmpty)
    }

    func testSelectionDefaultsToViDocAndPersists() throws {
        let store = defaults()
        XCTAssertEqual(ReceiverSelection(defaults: store).current.id, "vidoc")
        let rzs = try XCTUnwrap(ReceiverCatalog.search("RZS.D").first)
        XCTAssertTrue(ReceiverSelection(defaults: store).select(rzs))
        XCTAssertEqual(ReceiverSelection(defaults: store).current, rzs)
    }

    func testR10IsConnectableOverBLEAndGetsNoCommands() {
        let profile = ReceiverProfile.allyNavR10
        XCTAssertEqual(ReceiverCatalog.r10.profile, profile)
        XCTAssertTrue(profile.connectable)
        XCTAssertTrue(profile.sendsCorrections)
        XCTAssertEqual(profile.handshake, .streaming)
        XCTAssertTrue(profile.capabilities.isEmpty)
        XCTAssertEqual(profile.gatt, ReceiverGATT(service: "FFF0", notify: "FFF1", write: "FFF2"))
        XCTAssertTrue(profile.matches(
            localName: "1443007651",
            serviceUUIDs: ["FFF0"],
            manufacturerData: Data([0xB9, 0x05, 0x01])
        ))
        XCTAssertFalse(profile.matches(localName: "R10", serviceUUIDs: ["FFF0"]))
        XCTAssertFalse(ReceiverProfile.viDoc.matches(
            localName: "",
            serviceUUIDs: ["FFF0"],
            manufacturerData: Data([0xB9, 0x05, 0x01])
        ))
        XCTAssertEqual(profile.correctionLine(), "送れる")
        XCTAssertFalse(ReceiverProfile.droggerBLE.sendsCorrections)
        XCTAssertEqual(ReceiverCatalog.bundledModels.first { $0.id == "drogger-rws-dc03" }?.name, "RWS.DC03")
    }

    func testRecommendedPicksAreConnectableOnThisDevice() {
        let picks = ReceiverMakers.picks(models: ReceiverCatalog.bundledModels)
        XCTAssertEqual(picks.map(\.title), ["ViDoc", "Drogger", "R10"])
        XCTAssertTrue(picks.allSatisfy { pick in
            switch pick {
            case .one(let model): return model.profile.connectable
            case .maker(let maker): return !maker.ready.isEmpty && maker.ready.allSatisfy(\.profile.connectable)
            }
        })
    }

    func testPendingModelCannotBeSelected() throws {
        let store = defaults()
        let leica = try XCTUnwrap(ReceiverCatalog.search("ライカ GS18").first)
        XCTAssertFalse(ReceiverSelection(defaults: store).select(leica))
        store.set(leica.id, forKey: ReceiverSelection.key)
        XCTAssertEqual(ReceiverSelection(defaults: store).current.id, "vidoc")
    }

    func testSearchMatchesEveryWord() {
        XCTAssertEqual(ReceiverCatalog.search("トリンブル r12i").map(\.name), ["Trimble R12i"])
        XCTAssertEqual(ReceiverCatalog.search(" ").count, ReceiverCatalog.models.count)
        XCTAssertTrue(ReceiverCatalog.search("存在しない機種").isEmpty)
    }

    func testReceiverModelSurvivesInTheObservationRecord() throws {
        var condition = ObservationCondition(
            solution: .rtkFix, solutionLabel: "FIX", satellites: [], satelliteCount: 20, pdop: 1,
            horizontalAccuracyMeters: 0.01, verticalAccuracyMeters: 0.02, correctionAgeSeconds: 1,
            correctionSource: nil, observedAt: Date(timeIntervalSince1970: 0), durationSeconds: nil,
            epochCount: nil, receiver: .rtk, stage: .rtk
        )
        condition.receiverModel = "RZS.D"
        let data = try JSONEncoder().encode(condition)
        XCTAssertEqual(try JSONDecoder().decode(ObservationCondition.self, from: data).receiverModel, "RZS.D")
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["receiverModel"] = nil
        let oldData = try JSONSerialization.data(withJSONObject: old)
        XCTAssertNil(try JSONDecoder().decode(ObservationCondition.self, from: oldData).receiverModel)
    }

    func testReconnectTextNamesTheChosenReceiver() {
        var recovery = ViDocRecovery()
        recovery.health.receiverName = "RZS.D"
        _ = recovery.recover(reason: "切断", at: 0, retrieved: false)
        XCTAssertTrue(recovery.health.reconnectingText(time: "").contains("RZS.D"))
    }
}

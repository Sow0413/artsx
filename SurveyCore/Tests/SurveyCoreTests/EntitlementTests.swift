import Foundation
import XCTest
@testable import SurveyCore

final class EntitlementTests: XCTestCase {
    func testCatalogMatchesTheSharedPlans() {
        XCTAssertEqual(SubscriptionPlan.standard.productID, "artsx_standard")
        XCTAssertEqual(SubscriptionPlan.advance.productID, "artsx_advance")
        XCTAssertNil(SubscriptionPlan.free.productID)
        XCTAssertEqual(SubscriptionPlan(productID: "artsx_standard"), .standard)
        XCTAssertEqual(SubscriptionPlan(productID: "artsx_advance"), .advance)
        XCTAssertNil(SubscriptionPlan(productID: "artsx_free"))
        XCTAssertEqual(SubscriptionCatalog.productIDs, ["artsx_standard", "artsx_advance"])
        XCTAssertEqual(SubscriptionCatalog.groupID, "artsx_plans")
        XCTAssertEqual(SubscriptionPlan.standard.priceYen, 2_980)
        XCTAssertEqual(SubscriptionPlan.advance.priceYen, 7_980)
        XCTAssertEqual(SubscriptionPlan.standard.priceLabel, "¥2,980")
        XCTAssertEqual(SubscriptionPlan.advance.priceLabel, "¥7,980")
        XCTAssertEqual(SubscriptionCatalog.trialDays, 14)
        XCTAssertEqual(SubscriptionCatalog.trialPeriod, "P2W")
        XCTAssertEqual(SubscriptionCatalog.billingPeriod, "P1M")
        XCTAssertEqual(SubscriptionPlan.advance.storeKitLevel, 1)
        XCTAssertEqual(SubscriptionPlan.standard.storeKitLevel, 2)
        XCTAssertEqual(SubscriptionCatalog.concurrentDevicesPerPurchase, 1)
        XCTAssertEqual(SubscriptionCatalog.transfersPerWindow, 3)
        XCTAssertEqual(SubscriptionCatalog.transferWindowDays, 30)
        XCTAssertEqual(SubscriptionCatalog.appleManageSubscriptionsURL.host, "apps.apple.com")
        XCTAssertEqual(SubscriptionCatalog.appleManageSubscriptionsURL.path, "/account/subscriptions")
    }

    func testTiersMatchTheAndroidFeatureSplit() {
        XCTAssertEqual(PaidFeature.freeFeatures.count, 4)
        XCTAssertEqual(PaidFeature.standardFeatures.count, 7)
        XCTAssertEqual(PaidFeature.advanceFeatures, [.commander])
        XCTAssertEqual(
            PaidFeature.standardFeatures,
            [.externalReceiver, .ntripRTK, .drawingsOverlay, .localization, .cadStakeout, .sima, .server]
        )
        for feature in PaidFeature.standardFeatures {
            XCTAssertTrue(SubscriptionPlan.standard.includes(feature))
            XCTAssertTrue(SubscriptionPlan.advance.includes(feature))
            XCTAssertFalse(SubscriptionPlan.free.includes(feature))
        }
        XCTAssertTrue(SubscriptionPlan.advance.includes(.commander))
        XCTAssertFalse(SubscriptionPlan.standard.includes(.commander))
        XCTAssertFalse(SubscriptionPlan.free.includes(.commander))
        for feature in PaidFeature.freeFeatures {
            XCTAssertTrue(SubscriptionPlan.free.includes(feature))
            XCTAssertTrue(SubscriptionPlan.standard.includes(feature))
            XCTAssertTrue(SubscriptionPlan.advance.includes(feature))
        }
    }

    func testReleaseLockIsOn() {
        let gate = EntitlementController()
        XCTAssertTrue(gate.enforced)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for feature in PaidFeature.freeFeatures {
            XCTAssertTrue(gate.allows(feature, at: now), feature.rawValue)
        }
        for feature in PaidFeature.standardFeatures + PaidFeature.advanceFeatures {
            XCTAssertFalse(gate.allows(feature, at: now), feature.rawValue)
        }
        let open = EntitlementController(enforced: false)
        XCTAssertTrue(open.allows(.cadStakeout, at: now))
    }

    func testEnforcedGateKeepsFreeTierAfterPaidStatusDrops() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let blocked: [TicketStatus] = [.expired, .onHold, .refunded, .revoked]
        for status in blocked {
            let gate = EntitlementController(enforced: true)
            XCTAssertTrue(gate.applyVerifiedTicket(sample(status: status, plan: .advance)))
            for feature in PaidFeature.freeFeatures {
                XCTAssertTrue(gate.allows(feature, at: now), "\(status) \(feature)")
            }
            XCTAssertFalse(gate.allows(.externalReceiver, at: now))
            XCTAssertFalse(gate.allows(.sima, at: now))
            XCTAssertFalse(gate.allows(.commander, at: now))
        }
    }

    func testEnforcedPlansAndFeatureLists() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let standard = EntitlementController(enforced: true)
        XCTAssertTrue(standard.applyVerifiedTicket(sample(plan: .standard, features: [])))
        XCTAssertTrue(standard.allows(.cadStakeout, at: now))
        XCTAssertTrue(standard.allows(.server, at: now))
        XCTAssertFalse(standard.allows(.commander, at: now))

        let listed = EntitlementController(enforced: true)
        XCTAssertTrue(listed.applyVerifiedTicket(sample(plan: .standard, features: [.commander, .sima])))
        XCTAssertTrue(listed.allows(.sima, at: now))
        XCTAssertFalse(listed.allows(.commander, at: now))
        XCTAssertFalse(listed.allows(.externalReceiver, at: now))

        let advance = EntitlementController(enforced: true)
        XCTAssertTrue(advance.applyVerifiedTicket(sample(plan: .advance, features: [.sima])))
        XCTAssertTrue(advance.allows(.sima, at: now))
        XCTAssertFalse(advance.allows(.commander, at: now))
        XCTAssertFalse(advance.allows(.ntripRTK, at: now))

        let open = EntitlementController(enforced: true)
        XCTAssertTrue(open.applyVerifiedTicket(sample(plan: .advance, features: [])))
        XCTAssertTrue(open.allows(.commander, at: now))
        XCTAssertTrue(open.allows(.drawingsOverlay, at: now))
        XCTAssertFalse(open.applyVerifiedTicket(sample(ver: 2)))
        XCTAssertEqual(open.ticket?.ver, 1)
    }

    func testGraceAndExpiry() {
        let exp = Date(timeIntervalSince1970: 1_700_000_000)
        let grace = Date(timeIntervalSince1970: 1_700_086_400)
        var ticket = sample(plan: .standard, features: [], exp: exp, graceUntil: nil)
        XCTAssertTrue(ticket.grantsPaidAccess(at: exp))
        XCTAssertFalse(ticket.grantsPaidAccess(at: exp.addingTimeInterval(1)))
        ticket.graceUntil = grace
        XCTAssertTrue(ticket.grantsPaidAccess(at: exp.addingTimeInterval(10)))
        XCTAssertFalse(ticket.grantsPaidAccess(at: grace.addingTimeInterval(1)))
        ticket.status = .grace
        XCTAssertTrue(ticket.grantsPaidAccess(at: grace))
        XCTAssertFalse(ticket.grantsPaidAccess(at: grace.addingTimeInterval(1)))
    }

    func testTicketJSONUsesTheServerKeys() throws {
        let ticket = sample(plan: .advance, features: [.commander, .sima])
        let data = try ticket.encodedPayload()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["ver"] as? Int, 1)
        XCTAssertEqual(object["kid"] as? String, "test-kid")
        XCTAssertEqual(object["seat_id"] as? String, "seat-1")
        XCTAssertEqual(object["device_id"] as? String, "device-1")
        XCTAssertEqual(object["tenant_id"] as? String, "tenant-1")
        XCTAssertEqual(object["plan"] as? String, "advance")
        XCTAssertEqual(object["status"] as? String, "active")
        XCTAssertEqual(object["store"] as? String, "app_store")
        XCTAssertEqual(object["iat"] as? Int, 1_700_000_000)
        XCTAssertEqual(object["exp"] as? Int, 1_702_592_000)
        XCTAssertEqual(object["grace_until"] as? Int, 1_703_196_800)
        XCTAssertEqual(object["server_time"] as? Int, 1_700_000_100)
        XCTAssertNil(object["seatId"])
        let features = try XCTUnwrap(object["features"] as? [String])
        XCTAssertEqual(features, ["commander", "sima"])

        let decoded = try EntitlementTicket.decode(data)
        XCTAssertEqual(decoded, ticket)

        let withUnknown = """
        {"ver":1,"kid":"test-kid","seat_id":"seat-1","device_id":"device-1","tenant_id":"tenant-1","plan":"advance","features":["sima","not_a_feature","commander"],"status":"on_hold","store":"play","iat":1700000000,"exp":1702592000,"grace_until":null,"server_time":1700000100}
        """
        let dropped = try EntitlementTicket.decode(Data(withUnknown.utf8))
        XCTAssertEqual(dropped.features, [.sima, .commander])
        XCTAssertEqual(dropped.status, .onHold)
        XCTAssertEqual(dropped.store, .play)
        XCTAssertNil(dropped.graceUntil)

        let badStatus = Data("{\"ver\":1,\"kid\":\"k\",\"seat_id\":\"s\",\"device_id\":\"d\",\"tenant_id\":\"t\",\"plan\":\"standard\",\"features\":[],\"status\":\"paused\",\"store\":\"none\",\"iat\":1,\"exp\":2,\"server_time\":1}".utf8)
        XCTAssertThrowsError(try EntitlementTicket.decode(badStatus))
    }

    func testEnvelopeRoundTripAndUnconfiguredSync() async throws {
        let ticket = sample()
        let envelope = SignedTicketEnvelope(payload: try ticket.encodedPayload(), signature: Data([1, 2, 3]))
        let data = try JSONEncoder().encode(envelope)
        let decoded = try JSONDecoder().decode(SignedTicketEnvelope.self, from: data)
        XCTAssertEqual(decoded, envelope)
        let sync = UnconfiguredSeatSync()
        do {
            _ = try await sync.fetchTicket(SeatSyncRequest(appAccountToken: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!, deviceId: "device-1"))
            XCTFail("sync should not be configured")
        } catch let error as SeatSyncError {
            XCTAssertEqual(error, .notConfigured)
        }
    }

    func testUnconfiguredVerifierDoesNotInstallATicket() {
        let gate = EntitlementController(enforced: true)
        let store = MemoryServerClockStore()
        let payload = try! sample().encodedPayload()
        let result = gate.ingest(
            signedPayload: payload,
            signature: Data("nope".utf8),
            now: Date(timeIntervalSince1970: 1_700_000_100),
            uptime: 10,
            clock: store
        )
        XCTAssertEqual(result, .rejected(.verifierNotConfigured))
        XCTAssertNil(gate.ticket)
        XCTAssertNil(store.checkpoint)
        XCTAssertFalse(gate.allows(.sima, at: Date(timeIntervalSince1970: 1_700_000_100)))
        XCTAssertTrue(gate.allows(.csvBackup, at: Date(timeIntervalSince1970: 1_700_000_100)))
    }

    func testIngestAcceptsOnlyTheTestVerifierSignature() throws {
        let gate = EntitlementController(enforced: true, verifier: AcceptingVerifier())
        let store = MemoryServerClockStore()
        let payload = try sample().encodedPayload()
        let now = Date(timeIntervalSince1970: 1_700_000_100)
        let rejected = gate.ingest(signedPayload: payload, signature: Data("no".utf8), now: now, uptime: 20, clock: store)
        XCTAssertEqual(rejected, .rejected(.invalidSignature))
        XCTAssertNil(gate.ticket)

        let accepted = gate.ingest(signedPayload: payload, signature: Data("test-ok".utf8), now: now, uptime: 20, clock: store)
        guard case .verified(let ticket) = accepted else {
            return XCTFail("expected a verified ticket")
        }
        XCTAssertEqual(ticket.plan, .advance)
        XCTAssertEqual(gate.ticket?.seatId, "seat-1")
        XCTAssertFalse(gate.refreshRequired)
        XCTAssertEqual(store.checkpoint?.monotonicUptime, 20)
        XCTAssertTrue(gate.allows(.commander, at: now))
    }

    func testClockRollbackMarksRefreshWithoutLocking() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let gate = EntitlementController(enforced: true)
        XCTAssertTrue(gate.applyVerifiedTicket(sample(plan: .advance, features: [])))
        let store = MemoryServerClockStore()
        gate.recordServerTime(now, now: now, uptime: 100, clock: store)
        XCTAssertFalse(gate.refreshRequired)

        let rolled = now.addingTimeInterval(-31)
        gate.restoreClock(now: rolled, uptime: 130, clock: store)
        XCTAssertTrue(gate.refreshRequired)
        XCTAssertEqual(store.checkpoint?.lastServerTime, now)
        XCTAssertTrue(gate.allows(.commander, at: rolled))
        XCTAssertTrue(gate.allows(.csvBackup, at: rolled))
        XCTAssertTrue(gate.allows(.siteCoordinateBook, at: rolled))

        gate.recordServerTime(rolled, now: rolled, uptime: 140, clock: store)
        XCTAssertTrue(gate.refreshRequired)
        XCTAssertEqual(store.checkpoint?.lastServerTime, now)
        XCTAssertTrue(gate.allows(.commander, at: rolled))
    }

    func testMonotonicSkewAndReboot() {
        let wall = Date(timeIntervalSince1970: 1_800_000_000)
        let previous = ServerClockCheckpoint(lastServerTime: wall, wallClock: wall, monotonicUptime: 500)
        XCTAssertEqual(
            ServerClockGuard.assess(previous: previous, now: wall.addingTimeInterval(10), uptime: 510),
            .consistent
        )
        XCTAssertEqual(
            ServerClockGuard.assess(previous: previous, now: wall, uptime: 530),
            .consistent
        )
        XCTAssertEqual(
            ServerClockGuard.assess(previous: previous, now: wall, uptime: 531),
            .refreshRequired
        )
        XCTAssertEqual(
            ServerClockGuard.assess(previous: previous, now: wall.addingTimeInterval(-30), uptime: 3),
            .consistent
        )
        XCTAssertEqual(
            ServerClockGuard.assess(previous: previous, now: wall.addingTimeInterval(-31), uptime: 3),
            .refreshRequired
        )
        XCTAssertEqual(
            ServerClockGuard.assess(previous: previous, now: wall.addingTimeInterval(5), uptime: 3),
            .consistent
        )
        XCTAssertEqual(ServerClockGuard.assess(previous: nil, now: wall, uptime: 1), .consistent)
    }

    func testCheckpointCodecAndCopyRules() throws {
        let checkpoint = ServerClockCheckpoint(
            lastServerTime: Date(timeIntervalSince1970: 1_700_000_000),
            wallClock: Date(timeIntervalSince1970: 1_700_000_050),
            monotonicUptime: 42
        )
        let decoded = try ServerClockCheckpoint.decode(try checkpoint.encode())
        XCTAssertEqual(decoded, checkpoint)

        for copy in [PaywallCopy.japanese, PaywallCopy.english] {
            let text = copy.auditText.lowercased()
            XCTAssertFalse(text.contains("10"))
            XCTAssertFalse(text.contains("rover"))
            XCTAssertFalse(text.contains("stripe"))
            XCTAssertFalse(text.contains("paypal"))
            XCTAssertFalse(text.contains("http://"))
            XCTAssertFalse(text.contains("https://"))
            XCTAssertFalse(text.contains("外部決済"))
            XCTAssertTrue(text.contains("csv"))
        }
        XCTAssertTrue(PaywallCopy.japanese.deviceRule.contains("1台"))
        XCTAssertTrue(PaywallCopy.japanese.transferRule.contains("3回"))
        XCTAssertTrue(PaywallCopy.japanese.transferRule.contains("30日"))
        XCTAssertTrue(PaywallCopy.japanese.freeTierRule.contains("座標簿"))
        XCTAssertTrue(PaywallCopy.japanese.freeTierRule.contains("CSV"))
        XCTAssertTrue(PaywallCopy.japanese.paymentRule.contains("App Store"))
        XCTAssertTrue(PaywallCopy.english.deviceRule.lowercased().contains("one device"))
        XCTAssertTrue(PaywallCopy.english.transferRule.contains("3"))
        XCTAssertTrue(PaywallCopy.english.transferRule.contains("30"))
        XCTAssertTrue(PaywallCopy.english.freeTierRule.lowercased().contains("coordinate book"))
        XCTAssertTrue(PaywallCopy.english.freeTierRule.contains("CSV"))
        XCTAssertEqual(PaywallCopy.resolve(locale: Locale(identifier: "ja_JP")), .japanese)
        XCTAssertEqual(PaywallCopy.resolve(locale: Locale(identifier: "en_US")), .english)
        XCTAssertEqual(PaywallCopy.resolve(locale: Locale(identifier: "fr_FR")), .japanese)
        XCTAssertEqual(PaidFeature.commander.rawValue, "commander")
    }

    func testCommandTowerOpensForAdvanceStoreKitWhenTicketsAreNotReady() {
        XCTAssertTrue(CommandTowerAccess.allows(enforced: false, ticketAllowsCommander: false, storePlan: nil))
        XCTAssertTrue(CommandTowerAccess.allows(enforced: true, ticketAllowsCommander: true, storePlan: nil))
        XCTAssertTrue(CommandTowerAccess.allows(enforced: true, ticketAllowsCommander: false, storePlan: .advance))
        XCTAssertFalse(CommandTowerAccess.allows(enforced: true, ticketAllowsCommander: false, storePlan: .standard))
        XCTAssertFalse(CommandTowerAccess.allows(enforced: true, ticketAllowsCommander: false, storePlan: .free))
        XCTAssertFalse(CommandTowerAccess.allows(enforced: true, ticketAllowsCommander: false, storePlan: nil))
        XCTAssertFalse(
            CommandTowerAccess.allows(
                enforced: true,
                ticketAllowsCommander: false,
                storePlan: .advance,
                ticketsReady: true
            )
        )
        XCTAssertTrue(
            CommandTowerAccess.allows(
                enforced: true,
                ticketAllowsCommander: true,
                storePlan: nil,
                ticketsReady: true
            )
        )
    }

    func testStoreKitFallbackUnlocksByTierWhenTicketsAreNotReady() {
        XCTAssertFalse(PaidFeatureAccess.ticketsReady(verifierConfigured: false, seatSyncConfigured: false))
        XCTAssertFalse(PaidFeatureAccess.ticketsReady(verifierConfigured: true, seatSyncConfigured: false))
        XCTAssertFalse(PaidFeatureAccess.ticketsReady(verifierConfigured: false, seatSyncConfigured: true))
        XCTAssertTrue(PaidFeatureAccess.ticketsReady(verifierConfigured: true, seatSyncConfigured: true))
        XCTAssertFalse(UnconfiguredTicketVerifier().isConfigured)
        XCTAssertFalse(UnconfiguredSeatSync().isConfigured)

        for feature in PaidFeature.freeFeatures {
            XCTAssertTrue(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: false,
                    storePlan: nil,
                    ticketsReady: false
                ),
                feature.rawValue
            )
        }

        for feature in PaidFeature.standardFeatures {
            XCTAssertTrue(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: false,
                    storePlan: .standard,
                    ticketsReady: false
                ),
                "standard \(feature.rawValue)"
            )
            XCTAssertTrue(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: false,
                    storePlan: .advance,
                    ticketsReady: false
                ),
                "advance \(feature.rawValue)"
            )
            XCTAssertFalse(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: false,
                    storePlan: .free,
                    ticketsReady: false
                ),
                "free \(feature.rawValue)"
            )
            XCTAssertFalse(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: false,
                    storePlan: nil,
                    ticketsReady: false
                ),
                "none \(feature.rawValue)"
            )
        }

        XCTAssertFalse(
            PaidFeatureAccess.allows(
                feature: .commander,
                enforced: true,
                ticketAllows: false,
                storePlan: .standard,
                ticketsReady: false
            )
        )
        XCTAssertTrue(
            PaidFeatureAccess.allows(
                feature: .commander,
                enforced: true,
                ticketAllows: false,
                storePlan: .advance,
                ticketsReady: false
            )
        )
        XCTAssertTrue(
            PaidFeatureAccess.allows(
                feature: .cadStakeout,
                enforced: false,
                ticketAllows: false,
                storePlan: nil,
                ticketsReady: true
            )
        )
    }

    func testReadyTicketsIgnoreStoreKitFallback() {
        for feature in PaidFeature.standardFeatures + PaidFeature.advanceFeatures {
            XCTAssertFalse(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: false,
                    storePlan: .advance,
                    ticketsReady: true
                ),
                feature.rawValue
            )
            XCTAssertTrue(
                PaidFeatureAccess.allows(
                    feature: feature,
                    enforced: true,
                    ticketAllows: true,
                    storePlan: nil,
                    ticketsReady: true
                ),
                feature.rawValue
            )
        }
        XCTAssertTrue(
            PaidFeatureAccess.allows(
                feature: .sima,
                enforced: true,
                ticketAllows: true,
                storePlan: .free,
                ticketsReady: false
            )
        )
    }

    private func sample(
        ver: Int = 1,
        status: TicketStatus = .active,
        plan: SubscriptionPlan = .advance,
        features: [PaidFeature] = [.commander],
        exp: Date = Date(timeIntervalSince1970: 1_702_592_000),
        graceUntil: Date? = Date(timeIntervalSince1970: 1_703_196_800)
    ) -> EntitlementTicket {
        EntitlementTicket(
            ver: ver,
            kid: "test-kid",
            seatId: "seat-1",
            deviceId: "device-1",
            tenantId: "tenant-1",
            plan: plan,
            features: features,
            status: status,
            store: .appStore,
            iat: Date(timeIntervalSince1970: 1_700_000_000),
            exp: exp,
            graceUntil: graceUntil,
            serverTime: Date(timeIntervalSince1970: 1_700_000_100)
        )
    }
}

private struct AcceptingVerifier: EntitlementTicketVerifier {
    func verify(signedPayload: Data, signature: Data) -> TicketVerificationResult {
        guard signature == Data("test-ok".utf8) else { return .rejected(.invalidSignature) }
        guard let ticket = try? EntitlementTicket.decode(signedPayload) else { return .rejected(.malformedPayload) }
        return .verified(ticket)
    }
}

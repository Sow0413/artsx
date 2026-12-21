import Foundation
import XCTest
@testable import SurveyCore

/// 業務口・課金の口を真似る試験用の HTTP。送られた要求を全部残す。
final class FakeServerHTTP: ServerHTTP, @unchecked Sendable {
    struct Sent { var method: String; var url: String; var headers: [String: String]; var body: [String: Any] }
    var sent: [Sent] = []
    var offline = false
    var routes: [String: (Int, [String: Any])] = [:]

    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        if offline { throw URLError(.notConnectedToInternet) }
        let obj = body.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        sent.append(Sent(method: method, url: url, headers: headers, body: obj))
        let path = url.replacingOccurrences(of: "https://srv.test", with: "")
        let (code, reply) = routes["\(method) \(path)"] ?? (404, ["error": "no_route"])
        return (code, try JSONSerialization.data(withJSONObject: reply))
    }
}

final class ArtsAccountTests: XCTestCase {
    let now = ArtsTime.parse("2026-12-20T12:00:00Z")!

    func entitlement(role: String = "standard", tier: String = "standard", seatOk: Bool = true,
                     until: String = "2027-01-20T00:00:00Z", can: [String] = ["add_device", "transfer"]) -> [String: Any] {
        [
            "member_id": "m-1", "tier": tier, "unlocked": true, "status": "active", "status_label": "有効",
            "seat": ["device_id": "d-1", "valid_until": until, "ok": seatOk],
            "store_account": ["google_obfuscated_account_id": "m-1", "apple_app_account_token": "6f1c2a6e-0000-4000-8000-000000000001"],
            "exemption": ["active": false], "role": role, "can": can, "checked_at": "2026-12-20T12:00:00Z",
            "expires_at": "2027-01-20T00:00:00Z",
        ]
    }

    func makeAccount() -> (ArtsAccount, FakeServerHTTP, MemoryAccountStore) {
        let http = FakeServerHTTP()
        let store = MemoryAccountStore()
        http.routes["POST /field/v1/devices/register"] = (200, ["device_id": "d-1", "tenant_id": "m-1", "user_id": "u-1", "again": false])
        http.routes["GET /api/billing/entitlement"] = (200, entitlement())
        return (ArtsAccount(store: store, kind: "iphone", base: "https://srv.test", http: http), http, store)
    }

    func testRegisterSendsOnlyTheHashAndKeepsTheKey() async throws {
        let (account, http, store) = makeAccount()
        let r = await account.ensureRegistered(name: "iPhone")
        XCTAssertEqual(r?.ok, true)
        let me = try XCTUnwrap(account.identity)
        XCTAssertEqual(me.deviceId, "d-1")
        XCTAssertEqual(me.tenantId, "m-1")
        let sent = try XCTUnwrap(http.sent.first)
        XCTAssertEqual(sent.url, "https://srv.test/field/v1/devices/register")
        XCTAssertNil(sent.headers["Authorization"])
        XCTAssertEqual(sent.body["kind"] as? String, "iphone")
        XCTAssertEqual(sent.body["token_sha256"] as? String, ArtsAccount.sha256Hex(me.token))
        XCTAssertFalse((sent.body.values.compactMap { $0 as? String }).contains(me.token), "鍵の平文は送らない")
        XCTAssertGreaterThanOrEqual(me.token.count, 43)
        XCTAssertNil(store.get(ArtsAccount.Keys.pendingToken))
        // 2回目は何もしない
        let again = await account.ensureRegistered(name: "iPhone")
        XCTAssertNil(again)
        XCTAssertEqual(http.sent.count, 1)
    }

    func testOfflineRegistrationRetriesWithTheSameKeyAndInstallId() async {
        let (account, http, _) = makeAccount()
        http.offline = true
        let first = await account.ensureRegistered(name: "iPhone")
        XCTAssertEqual(first?.error, "offline")
        XCTAssertNil(account.identity)
        http.offline = false
        _ = await account.ensureRegistered(name: "iPhone")
        let sent = http.sent
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(account.identity.map { ArtsAccount.sha256Hex($0.token) }, sent[0].body["token_sha256"] as? String)
    }

    func testInstallIdTakenStartsOver() async {
        let (account, http, store) = makeAccount()
        http.routes["POST /field/v1/devices/register"] = (409, ["error": "install_id_taken"])
        _ = await account.ensureRegistered(name: "iPhone")
        XCTAssertNil(store.get(ArtsAccount.Keys.install))
        XCTAssertNil(store.get(ArtsAccount.Keys.pendingToken))
    }

    func testTicketUsesTheDeviceHeaderAndCarriesTheAppleMark() async throws {
        let (account, http, _) = makeAccount()
        _ = await account.ensureRegistered(name: "iPhone")
        let r = await account.refreshTicket(now: now)
        XCTAssertTrue(r.ok)
        let me = try XCTUnwrap(account.identity)
        XCTAssertEqual(http.sent.last?.headers["Authorization"], "Device d-1 \(me.token)")
        let t = try XCTUnwrap(account.ticket)
        XCTAssertEqual(t.standing, .standard)
        XCTAssertEqual(account.appleAccountToken, UUID(uuidString: "6f1c2a6e-0000-4000-8000-000000000001"))
        XCTAssertEqual(t.plan(at: now), .standard)
        XCTAssertTrue(t.may("add_device"))
        XCTAssertFalse(t.may("staff_qr"))
    }

    func testUnauthorizedDropsTheTicket() async {
        let (account, http, _) = makeAccount()
        _ = await account.ensureRegistered(name: "iPhone")
        _ = await account.refreshTicket(now: now)
        XCTAssertNotNil(account.ticket)
        http.routes["GET /api/billing/entitlement"] = (401, ["error": "unauthorized"])
        _ = await account.refreshTicket(now: now)
        XCTAssertNil(account.ticket)
    }

    func testOfflineSevenDaysThenClosed() throws {
        let t = ArtsTicket.fromEntitlement(entitlement())
        XCTAssertTrue(t.opens(at: now.addingTimeInterval(6 * 86_400)))
        XCTAssertFalse(t.opens(at: now.addingTimeInterval(7 * 86_400 + 1)))
        // 時計を戻した端末は開けない
        XCTAssertFalse(t.opens(at: now.addingTimeInterval(-3_600)))
        // 席が無い・席の期限切れは開けない
        XCTAssertNil(ArtsTicket.fromEntitlement(entitlement(seatOk: false)).plan(at: now))
        XCTAssertFalse(ArtsTicket.fromEntitlement(entitlement(until: "2026-12-21T00:00:00Z")).opens(at: now.addingTimeInterval(2 * 86_400)))
    }

    func testTicketRoundTripsThroughTheStore() throws {
        let t = ArtsTicket.fromEntitlement(entitlement(role: "admin", tier: "advance", can: ["staff_qr", "demo_single"]))
        let back = try XCTUnwrap(ArtsTicket.decode(t.encoded()))
        XCTAssertEqual(back, t)
        XCTAssertEqual(back.standing, .admin)
    }

    func testGateOpensFromTheServerSeat() {
        let gate = EntitlementController(enforced: true)
        XCTAssertFalse(gate.allows(.ntripRTK, at: now))
        gate.applySeat(ArtsTicket.fromEntitlement(entitlement()), now: now)
        XCTAssertTrue(gate.allows(.ntripRTK, at: now))
        XCTAssertFalse(gate.allows(.commander, at: now), "スタンダードでは司令塔は開かない")
        XCTAssertFalse(gate.allows(.ntripRTK, at: now.addingTimeInterval(8 * 86_400)), "圏外 7 日を過ぎたら閉じる")
        gate.applySeat(ArtsTicket.fromEntitlement(entitlement(tier: "advance")), now: now)
        XCTAssertTrue(gate.allows(.commander, at: now))
        gate.applySeat(nil, now: now)
        XCTAssertFalse(gate.allows(.ntripRTK, at: now))
    }

    func testApplePurchaseSendsTheSignedTransaction() async {
        let (account, http, _) = makeAccount()
        http.routes["POST /api/billing/apple/sync"] = (200, ["member_id": "m-1", "status": "active", "tier": "standard"])
        _ = await account.ensureRegistered(name: "iPhone")
        let r = await account.sendApplePurchase(signedTransaction: "h.p.s")
        XCTAssertTrue(r.ok)
        let sync = http.sent.first { $0.url.hasSuffix("/api/billing/apple/sync") }
        XCTAssertEqual(sync?.body["signed_transaction"] as? String, "h.p.s")
        XCTAssertTrue(sync?.headers["Authorization"]?.hasPrefix("Device d-1 ") ?? false)
        XCTAssertEqual(http.sent.last?.url, "https://srv.test/api/billing/entitlement", "送った後は利用券を取り直す")
    }

    func testRestoreTransfersAndAdoptsTheOldMember() async {
        let (account, http, store) = makeAccount()
        http.routes["POST /api/billing/transfer"] = (200, ["member_id": "m-old", "transferred": true, "count30": 1])
        http.routes["GET /api/billing/entitlement"] = (200, entitlement())
        _ = await account.ensureRegistered(name: "iPhone")
        let r = await account.transferByApplePurchase(signedTransaction: "jws")
        XCTAssertTrue(r.ok)
        XCTAssertEqual(http.sent.first { $0.url.hasSuffix("/transfer") }?.body["signed_transaction"] as? String, "jws")
        XCTAssertEqual(store.get(ArtsAccount.Keys.tenant), "m-1", "取り直した利用券の契約者に揃う")
    }

    func testForbiddenIssueShowsTheServerAnswer() async {
        let (account, http, _) = makeAccount()
        http.routes["POST /api/billing/demo-qr"] = (403, ["error": "not_allowed", "role": "staff"])
        _ = await account.ensureRegistered(name: "iPhone")
        let r = await account.newDemoQR(poster: true, label: "展示会", days: 30)
        XCTAssertEqual(r.code, 403)
        XCTAssertEqual(ArtsAccount.message(r), "この立場ではこの QR を出せません。")
        let sent = http.sent.last?.body
        XCTAssertEqual(sent?["mode"] as? String, "poster")
        XCTAssertEqual(sent?["days"] as? Int, 14, "掲示用は14日まで")
    }

    func testEnrollSwapsTheIdentityOnlyAfterApproval() async throws {
        let (account, http, _) = makeAccount()
        _ = await account.ensureRegistered(name: "iPhone")
        let before = try XCTUnwrap(account.identity)
        http.routes["POST /field/v1/devices/enroll"] = (200, ["eid": "e1", "pickup": "p1", "status": "waiting_admin"])
        http.routes["POST /field/v1/devices/enroll/e1/pickup"] = (200, ["status": "waiting_admin"])
        _ = await account.enrollRequest("enroll:v1:x", name: "iPhone")
        XCTAssertTrue(account.enrollWaiting)
        _ = await account.enrollPickup()
        XCTAssertEqual(account.identity, before, "承認前は名乗りを変えない")
        http.routes["POST /field/v1/devices/enroll/e1/pickup"] = (200, ["status": "delivered", "device_id": "d-staff"])
        _ = await account.enrollPickup()
        XCTAssertEqual(account.identity?.deviceId, "d-staff")
        XCTAssertNotEqual(account.identity?.token, before.token)
        XCTAssertFalse(account.enrollWaiting)
    }

    func testAbilitiesFollowTheServerList() {
        let staff = ArtsTicket.fromEntitlement(entitlement(role: "staff", tier: "advance", can: ["demo_single", "transfer"]))
        let rows = ArtsAbilities.list(ticket: staff, now: now)
        XCTAssertEqual(rows.first { $0.id == "demo_single" }?.ok, true)
        XCTAssertEqual(rows.first { $0.id == "demo_poster" }?.ok, false)
        XCTAssertEqual(rows.first { $0.id == "demo_poster" }?.whereAvailable, "管理者だけ")
        XCTAssertEqual(rows.first { $0.id == "commander" }?.ok, true)
        let none = ArtsAbilities.list(ticket: nil, now: now)
        XCTAssertTrue(none.allSatisfy { !$0.ok })
        XCTAssertEqual(none.first { $0.id == "rtk" }?.whereAvailable, "スタンダード以上で使えます")
        XCTAssertEqual(ArtsRole.trial.bandText(daysLeft: 3), "お試し中・残り3日")
        XCTAssertEqual(ArtsRole(rawValue: "admin")?.colorHex, 0x6B1F4F)
    }
}

final class ArtsQRTests: XCTestCase {
    func testSharedTableWithAndroid() {
        for (raw, kind) in ArtsQRVectors.table {
            XCTAssertEqual(ArtsQR.classify(raw).kind, kind, raw)
        }
    }

    func testPayloadIsTrimmedAndJoinKeepsTheSite() {
        let t = "AbCdEfGhIjKlMnOpQrSt_-12"
        XCTAssertEqual(ArtsQR.classify(" artsx-join:v1:123456:\(t)\r\n"), .join(payload: "artsx-join:v1:123456:\(t)", siteNo: "123456"))
        XCTAssertEqual(ArtsQR.classify("login:v1:0123456789abcdef0123456789abcdef:\(t)\n\n").kind, "login")
        XCTAssertEqual(ArtsQR.classify(String(repeating: "a", count: 600)), .unknown)
    }

    func testOnlyOurOwnStoreLinkOpens() {
        let ok = ArtsQR.classify("\(ArtsServer.production)/t/abcDEF123_-x")
        XCTAssertEqual(ok.kind, "store_link")
        XCTAssertEqual(ArtsQR.classify("https://evil.example/t/abcDEF123_-x"), .unknown)
        XCTAssertEqual(ArtsQR.classify("\(ArtsServer.production)/t/abc?x=1"), .unknown)
        XCTAssertEqual(ArtsQR.classify("\(ArtsServer.production).evil.example/t/abcDEF123_-x"), .unknown)
    }

    func testFinalRefusalHidesRetry() {
        XCTAssertTrue(ArtsAccount.isFinalRefusal(ServerReply(code: 403, body: ["error": "not_ops"])))
        XCTAssertTrue(ArtsAccount.isFinalRefusal(ServerReply(code: 410, body: ["error": "expired"])))
        XCTAssertFalse(ArtsAccount.isFinalRefusal(ServerReply(code: 0, body: ["error": "offline"])))
        XCTAssertFalse(ArtsAccount.isFinalRefusal(ServerReply(code: 503, body: ["error": "gw_down"])))
        XCTAssertFalse(ArtsAccount.isFinalRefusal(ServerReply(code: 200, body: [:])))
        XCTAssertTrue(ArtsAccount.message(ServerReply(code: 403, body: ["error": "not_ops"])).contains("管理者端末を登録"))
    }

    func testExemptOpensWithoutSeat() {
        let now = Date()
        let t = ArtsTicket.fromEntitlement([
            "tier": "advance", "unlocked": true, "role": "admin",
            "exemption": ["active": true], "checked_at": ArtsTime.format(now),
        ], now: now)
        XCTAssertEqual(t.standing, .admin)
        XCTAssertEqual(t.plan(at: now), .advance)
        XCTAssertNil(t.plan(at: now.addingTimeInterval(8 * 86_400)))
        let locked = ArtsTicket.fromEntitlement(["tier": "advance", "unlocked": false, "exemption": ["active": true],
                                                 "checked_at": ArtsTime.format(now)], now: now)
        XCTAssertNil(locked.plan(at: now))
        let noSeat = ArtsTicket.fromEntitlement(["tier": "advance", "unlocked": true, "checked_at": ArtsTime.format(now)], now: now)
        XCTAssertNil(noSeat.plan(at: now))
    }
}

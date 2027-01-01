import Foundation

/// アーツX の「買って、すぐ使える」（2026-12-20 captain「お客さんが、サブスク払って、簡単に接続出来ないと使えない」）。
/// Android（core/ArtsAccount.kt）と同じ道筋・同じ JSON。サーバー（業務口 weblogin.py・課金 admin_server.py）が正。
///
/// 1. 初回起動でこの端末が自分の鍵（32 バイトの乱数）を作り、sha256 だけを本番の業務口へ送って名乗る（入力はゼロ）。
///    以後は `Authorization: Device <端末ID> <鍵>` で名乗る（サーバーは sha256 だけを持つ）。
/// 2. App Store で買う時に、サーバーが返した契約者の印（`apple_app_account_token`、UUID）を appAccountToken に付ける。
/// 3. 署名つき取引（JWS）をサーバーへ送ると、サーバーが Apple の署名と印を確かめ、この端末の席を付ける（1購入＝同時1台）。
/// 4. アプリはサーバーの利用券（entitlement の席）を見て有料機能を開け閉めする。圏外は最後の確認から 7 日まで。
///    アプリにコード入力欄・解除の QR は置かない（Apple 3.1.1）。
///
/// 鍵の平文は端末のキーチェーン（この端末だけ・バックアップに乗らない）にだけ置く。
public protocol AccountStoring: AnyObject {
    func get(_ key: String) -> String?
    func put(_ key: String, _ value: String?)
}

public final class MemoryAccountStore: AccountStoring {
    public var map: [String: String] = [:]
    public init() {}
    public func get(_ key: String) -> String? { map[key] }
    public func put(_ key: String, _ value: String?) { map[key] = value }
}

/// 本番の宛先。試験の切り替えは Debug の起動引数だけ（画面にも配布物にも出さない）。
public enum ArtsServer {
    public static let production = "https://ik1-424-44363.vs.sakura.ne.jp"
    public static let fieldPath = "/field"
}

/// 端末の名乗り（サーバーが決めた番号と、端末が作った鍵）。
public struct DeviceIdentity: Equatable, Sendable {
    public var deviceId: String
    public var token: String
    public var tenantId: String
    public var userId: String?
}

/// サーバーの利用券（/api/billing/entitlement の返事を端末に残した物）。署名は無い（HTTPS で受け取る）。
public struct ArtsTicket: Codable, Equatable, Sendable {
    public var tier: String
    public var unlocked: Bool
    public var seatOk: Bool
    public var seatUntil: String?
    public var statusLabel: String?
    public var exempt: Bool
    public var appleAccountToken: String?
    public var checkedAt: String
    /// サーバーが決めた立場: admin / staff / trial / standard / advance / free。
    public var role: String
    /// この立場でできること（サーバーの perms.CAN）。
    public var can: [String]
    /// お試し・購入の期限（残り日数の表示用）。
    public var expiresAt: String?

    public static let offlineDays = 7

    enum CodingKeys: String, CodingKey {
        case tier, unlocked, exempt, role, can
        case seatOk = "seat_ok", seatUntil = "seat_until", statusLabel = "status_label"
        case appleAccountToken = "apple", checkedAt = "checked_at", expiresAt = "expires_at"
    }

    public func may(_ action: String) -> Bool { can.contains(action) }

    /// 有料機能を開けておける期限（席の期限と、最後に確かめてから 7 日の早い方）。開けない時は nil。
    public var openUntil: Date? {
        guard unlocked, let checked = ArtsTime.parse(checkedAt) else { return nil }
        let offline = checked.addingTimeInterval(TimeInterval(Self.offlineDays * 86_400))
        // 社内（サーバーが付けた制限解除）は席の配布を待たずに開ける。期限は最後に確かめてから 7 日（2026-12-21）。
        if exempt, seatUntil == nil || !seatOk { return offline }
        guard seatOk, let until = ArtsTime.parse(seatUntil) else { return nil }
        return min(until, offline)
    }

    /// 時計を確かめた時より 10 分以上戻した端末は開けない（時計を戻して圏外の 7 日を延ばさせない）。
    public func opens(at now: Date) -> Bool {
        guard let until = openUntil, let checked = ArtsTime.parse(checkedAt) else { return false }
        return now < until && now >= checked.addingTimeInterval(-600)
    }

    /// 開ける段。開けない時は nil。
    public func plan(at now: Date) -> SubscriptionPlan? {
        guard opens(at: now) else { return nil }
        switch tier {
        case "standard": return .standard
        case "advance": return .advance
        default: return nil
        }
    }

    /// 立場（サーバーの値。知らない値は席なし）。
    public var standing: ArtsRole { ArtsRole(rawValue: role) ?? .free }

    /// お試し・購入の残り日数（切り上げ）。
    public func daysLeft(at now: Date) -> Int? {
        guard let exp = ArtsTime.parse(expiresAt) else { return nil }
        let s = exp.timeIntervalSince(now)
        return s <= 0 ? 0 : Int((s / 86_400).rounded(.up))
    }

    public func encoded() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decode(_ s: String?) -> ArtsTicket? {
        guard let s, let data = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ArtsTicket.self, from: data)
    }

    /// /api/billing/entitlement の返事から。
    public static func fromEntitlement(_ o: [String: Any], now: Date = Date()) -> ArtsTicket {
        let seat = o["seat"] as? [String: Any]
        let acct = o["store_account"] as? [String: Any]
        let ex = o["exemption"] as? [String: Any]
        return ArtsTicket(
            tier: o["tier"] as? String ?? "free",
            unlocked: o["unlocked"] as? Bool ?? false,
            seatOk: seat?["ok"] as? Bool ?? false,
            seatUntil: seat?["valid_until"] as? String,
            statusLabel: o["status_label"] as? String,
            exempt: ex?["active"] as? Bool ?? false,
            appleAccountToken: acct?["apple_app_account_token"] as? String,
            checkedAt: o["checked_at"] as? String ?? ArtsTime.format(now),
            role: o["role"] as? String ?? "free",
            can: (o["can"] as? [Any])?.compactMap { $0 as? String } ?? [],
            expiresAt: o["expires_at"] as? String
        )
    }
}

/// サーバーの時刻の書き方（`2026-12-20T14:00:00Z`、秒の小数あり・なし）。
public enum ArtsTime {
    public static func parse(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: s) { return d }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return frac.date(from: s)
    }

    public static func format(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
}

/// サーバーの返事。code が 2xx 以外なら error に理由の文字。code 0 は通信できなかった。
public struct ServerReply: @unchecked Sendable {
    public let code: Int
    public let body: [String: Any]

    public init(code: Int, body: [String: Any]) {
        self.code = code
        self.body = body
    }

    public var ok: Bool { (200..<300).contains(code) }
    public var error: String {
        if let e = body["error"] as? String { return e }
        return ok ? "" : "http_\(code)"
    }
    public func s(_ key: String) -> String? { body[key] as? String }
}

/// HTTP の一往復（試験では差し替える）。url は完全な形。通信できない時は投げる。
public protocol ServerHTTP: Sendable {
    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data)
}

/// 端末の名乗り・利用券・購入の送信・QR の処理をまとめた1つ。画面はこれだけを呼ぶ。
/// 業務口は base + /field、課金は base + /api/billing。
public final class ArtsAccount: @unchecked Sendable {
    public let store: AccountStoring
    /// "iphone" / "ipad"（業務口の kind）。
    public let kind: String
    public var base: String
    let http: ServerHTTP

    public init(store: AccountStoring, kind: String, base: String = ArtsServer.production, http: ServerHTTP) {
        self.store = store
        self.kind = kind
        self.base = base
        self.http = http
    }

    public var identity: DeviceIdentity? {
        guard let id = store.get(Keys.device), let tok = store.get(Keys.token) else { return nil }
        return DeviceIdentity(deviceId: id, token: tok, tenantId: store.get(Keys.tenant) ?? "", userId: store.get(Keys.user))
    }

    public var ticket: ArtsTicket? { ArtsTicket.decode(store.get(Keys.ticket)) }

    /// App Store の購入に付ける印（サーバーの契約者の印）。まだ受け取っていなければ nil。
    public var appleAccountToken: UUID? { ticket?.appleAccountToken.flatMap(UUID.init(uuidString:)) }

    static func newToken() -> String {
        var rng = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &rng) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func sha256Hex(_ s: String) -> String { SHA256.hex(Data(s.utf8)) }

    private func installId() -> String {
        if let id = store.get(Keys.install) { return id }
        let id = UUID().uuidString
        store.put(Keys.install, id)
        return id
    }

    public func call(_ method: String, _ path: String, body: [String: Any]? = nil, auth: Bool = true) async -> ServerReply {
        var headers: [String: String] = [:]
        if auth, let me = identity { headers["Authorization"] = "Device \(me.deviceId) \(me.token)" }
        var data: Data?
        if let body {
            data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            headers["Content-Type"] = "application/json"
        }
        let url = (base.hasSuffix("/") ? String(base.dropLast()) : base) + path
        do {
            let (code, bytes) = try await http.exchange(method: method, url: url, headers: headers, body: data)
            let obj = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] ?? [:]
            return ServerReply(code: code, body: obj)
        } catch {
            return ServerReply(code: 0, body: ["error": "offline"])
        }
    }

    /// 初回起動で名乗る。既に名乗っていれば何もしない（nil）。
    /// 鍵は名乗る前に置き場へ書く（返事の前に落ちても、次回同じ鍵・同じ install_id でやり直せて二重にならない）。
    @discardableResult
    public func ensureRegistered(name: String) async -> ServerReply? {
        if identity != nil { return nil }
        let tok: String
        if let pending = store.get(Keys.pendingToken) {
            tok = pending
        } else {
            tok = Self.newToken()
            store.put(Keys.pendingToken, tok)
        }
        let r = await call("POST", "\(ArtsServer.fieldPath)/v1/devices/register", body: [
            "kind": kind, "token_sha256": Self.sha256Hex(tok), "install_id": installId(), "name": String(name.prefix(40)),
        ], auth: false)
        if r.ok, let dev = r.s("device_id"), let ten = r.s("tenant_id") {
            store.put(Keys.token, tok)
            store.put(Keys.device, dev)
            store.put(Keys.tenant, ten)
            store.put(Keys.user, r.s("user_id"))
            store.put(Keys.pendingToken, nil)
        } else if r.error == "install_id_taken" {
            // 置き場の鍵だけが変わった。次回は新しい端末として名乗る。
            store.put(Keys.install, nil)
            store.put(Keys.pendingToken, nil)
        }
        return r
    }

    /// 利用券を取り直して保存する。401 は名乗りが効かなくなった（止められた）ので券を消す。
    @discardableResult
    public func refreshTicket(now: Date = Date()) async -> ServerReply {
        let r = await call("GET", "/api/billing/entitlement")
        if r.ok {
            store.put(Keys.ticket, ArtsTicket.fromEntitlement(r.body, now: now).encoded())
            if let mid = r.s("member_id") { store.put(Keys.tenant, mid) }
        } else if r.code == 401 {
            store.put(Keys.ticket, nil)
        }
        return r
    }

    /// App Store の署名つき取引（JWS）を送る（Apple の署名と印の照合→席）。続けて利用券を取り直す。
    @discardableResult
    public func sendApplePurchase(signedTransaction: String) async -> ServerReply {
        let r = await call("POST", "/api/billing/apple/sync", body: ["signed_transaction": signedTransaction])
        if r.ok { await refreshTicket() }
        return r
    }

    /// 機種変更（購入の復元）: 前の端末の席をこの端末へ移す。30日に3回まで（サーバーが数える）。
    @discardableResult
    public func transferByApplePurchase(signedTransaction: String) async -> ServerReply {
        let r = await call("POST", "/api/billing/transfer", body: ["signed_transaction": signedTransaction])
        if r.ok { await afterTransfer(r) }
        return r
    }

    /// 引き継ぎの QR を新しい端末で読んだ時。
    @discardableResult
    public func transferByQR(_ payload: String) async -> ServerReply {
        let r = await call("POST", "/api/billing/transfer", body: ["transfer_qr": payload])
        if r.ok { await afterTransfer(r) }
        return r
    }

    private func afterTransfer(_ r: ServerReply) async {
        if let mid = r.s("member_id") { store.put(Keys.tenant, mid) }
        await refreshTicket()
    }

    /// 古い端末に出す引き継ぎの QR（10分・1回）。
    public func newTransferQR() async -> ServerReply { await call("POST", "\(ArtsServer.fieldPath)/v1/devices/transfer-qr") }

    /// お客様の2台目: この端末（1台目）が「端末を足す」QR を出す（10分・1回）。
    public func newAddQR() async -> ServerReply { await call("POST", "\(ArtsServer.fieldPath)/v1/devices/add-qr") }
    public func addStatus(eid: String) async -> ServerReply { await call("GET", "\(ArtsServer.fieldPath)/v1/devices/add/\(eid)") }
    public func addDecide(eid: String, approve: Bool) async -> ServerReply {
        await call("POST", "\(ArtsServer.fieldPath)/v1/devices/add/\(eid)/\(approve ? "approve" : "deny")")
    }

    /// 管理者の「お試し QR」（ストアの14日お試しへ案内する自社の短い URL）。
    public func newTrialQR() async -> ServerReply { await call("POST", "/api/billing/trial-qr") }

    /// デモ QR（7日）。single＝その場で1人・30分、poster＝掲示用・何人でも・days 日（1〜14）。権限はサーバーが判断（403 not_allowed）。
    public func newDemoQR(poster: Bool, label: String?, days: Int = 3) async -> ServerReply {
        var b: [String: Any] = ["mode": poster ? "poster" : "single", "days": max(1, min(14, days))]
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { b["label"] = String(label.prefix(60)) }
        return await call("POST", "/api/billing/demo-qr", body: b)
    }

    /// 社員登録 QR（管理者だけ）。承認はこの端末で。
    public func newStaffQR() async -> ServerReply { await call("POST", "/api/billing/staff-qr") }
    public func staffStatus(eid: String) async -> ServerReply { await call("POST", "/api/billing/staff-qr/status", body: ["eid": eid]) }
    public func staffDecide(eid: String, approve: Bool) async -> ServerReply {
        await call("POST", "/api/billing/staff-qr/decide", body: ["eid": eid, "approve": approve])
    }

    /// お試しを使えるか（1年に1回。サーバーが判断）。device_mark は端末の印（無ければ送らない）。
    public func trialEligible(deviceMark: String?) async -> ServerReply {
        var b: [String: Any] = [:]
        if let deviceMark { b["device_mark"] = String(deviceMark.prefix(128)) }
        return await call("POST", "/api/billing/trial-eligibility", body: b)
    }

    /// PC のログイン QR を読んだ: 要求の中身（ブラウザ・IP・時刻）を受け取る。
    public func loginScan(_ payload: String) async -> ServerReply {
        await call("POST", "\(ArtsServer.fieldPath)/v1/login/qr/scan", body: ["payload": payload])
    }

    public func loginDecide(_ payload: String, approve: Bool) async -> ServerReply {
        await call("POST", "\(ArtsServer.fieldPath)/v1/login/qr/approve", body: ["payload": payload, "approve": approve])
    }

    /// 「端末を足す」QR・社員登録 QR を読んだ: 新しい鍵を作って申し込み、承認を待つ（受け取り札で引き取る）。
    public func enrollRequest(_ payload: String, name: String) async -> ServerReply {
        let tok = Self.newToken()
        let r = await call("POST", "\(ArtsServer.fieldPath)/v1/devices/enroll", body: [
            "qr": payload, "kind": kind, "token_sha256": Self.sha256Hex(tok), "name": String(name.prefix(40)),
        ], auth: false)
        if r.ok {
            store.put(Keys.enrollToken, tok)
            store.put(Keys.enrollEid, r.s("eid"))
            store.put(Keys.enrollPickup, r.s("pickup"))
        }
        return r
    }

    public var enrollWaiting: Bool { store.get(Keys.enrollEid) != nil }

    /// 承認されたら、この端末の名乗りを新しい契約者の端末に切り替える。まだなら status=waiting_admin。
    public func enrollPickup() async -> ServerReply? {
        guard let eid = store.get(Keys.enrollEid), let pickup = store.get(Keys.enrollPickup) else { return nil }
        let r = await call("POST", "\(ArtsServer.fieldPath)/v1/devices/enroll/\(eid)/pickup", body: ["pickup": pickup], auth: false)
        let pending = [Keys.enrollToken, Keys.enrollEid, Keys.enrollPickup]
        if r.ok, r.s("status") == "delivered" {
            if let dev = r.s("device_id"), let tok = store.get(Keys.enrollToken) {
                store.put(Keys.device, dev)
                store.put(Keys.token, tok)
                store.put(Keys.tenant, "")
                store.put(Keys.user, nil)
                (pending + [Keys.ticket]).forEach { store.put($0, nil) }
                await refreshTicket()
            }
        } else if !r.ok, [403, 404, 409].contains(r.code) {
            pending.forEach { store.put($0, nil) }
        }
        return r
    }

    /// 復旧の QR。この端末を本人端末として申し出る。発行した管理者の承認で終わる。
    public func recoveryRedeem(_ payload: String) async -> ServerReply {
        await call("POST", "\(ArtsServer.fieldPath)/v1/recovery/redeem", body: ["qr": payload])
    }

    /// 現場への参加。
    public func join(_ payload: String) async -> ServerReply {
        await call("POST", "\(ArtsServer.fieldPath)/v1/join", body: ["qr": payload])
    }

    public enum Keys {
        public static let device = "artsx.device_id"
        public static let token = "artsx.device_token"
        public static let tenant = "artsx.tenant_id"
        public static let user = "artsx.user_id"
        public static let install = "artsx.install_id"
        public static let pendingToken = "artsx.pending_token"
        public static let ticket = "artsx.ticket"
        public static let enrollToken = "artsx.enroll_token"
        public static let enrollEid = "artsx.enroll_eid"
        public static let enrollPickup = "artsx.enroll_pickup"
    }

    /// 押し直しても結果の変わらない断りか（立場が足りない・期限切れ・使用済みなど）。通信の失敗や混雑は含めない。
    public static func isFinalRefusal(_ r: ServerReply) -> Bool {
        guard !r.ok else { return false }
        return ["not_ops", "not_advance_ipad", "not_surveyor", "expired", "used", "scan_first_or_used", "unknown",
                "not_personal_device", "not_allowed", "not_admin", "same_device", "account_mismatch"].contains(r.error)
    }

    /// サーバーの理由の文字を、利用者に見せる一言へ（Android と同じ文言）。分からない物は理由の文字だけ。
    public static func message(_ r: ServerReply) -> String {
        switch r.error {
        case "offline": return "通信できません。電波の良い所でもう一度。"
        case "expired": return "この QR は期限が切れています。新しい QR を出してもらってください。"
        case "used", "scan_first_or_used": return "この QR はもう使われています。"
        case "unknown": return "この QR は使えません。"
        case "not_personal_device": return "この端末は本人の端末として登録されていません。"
        case "not_ops": return "この端末はまだ管理者の端末として登録されていません。PC でパスワードを使って管理コンソールに入り、「管理者端末を登録」の QR をこの端末で読んでから、もう一度ログインの QR を読んでください。"
        case "not_advance_ipad", "not_surveyor": return "この承認はアドバンス契約の測量士だけができます。"
        case "device_limit": return "この契約の端末の数が上限です。"
        case "seat_in_use_by_other_device": return "この購入は別の端末で使われています。「この端末へ移す」で移せます。"
        case "transfer_limit": return "端末の付け替えは30日に3回までです。"
        case "account_mismatch": return "この購入は別の契約のものです。"
        case "account_id_missing", "account_token_missing": return "この購入は確かめられませんでした。アプリの中から購入してください。"
        case "same_device": return "同じ端末どうしでは引き継げません。"
        case "too_many_registrations": return "しばらく時間をおいてから、もう一度開いてください。"
        case "unauthorized", "device_auth_required": return "この端末の登録が確かめられません。アプリを開き直してください。"
        case "not_allowed", "not_admin": return "この立場ではこの QR を出せません。"
        case "trial_used_within_year": return "お試しは1年に1回です。お試しなしの購読をお選びください。"
        case "demo_not_referred": return "デモはデモ QR から入った端末だけです。"
        case "ops_tenant_not_set", "no_tenant": return "社内の契約者がまだ使えません。管理コンソールで「制限解除（社内）」を付けてください。"
        case "unknown_enroll": return "この申し込みは扱えません。"
        case "gw_down": return "サーバーが混み合っています。時間をおいてもう一度。"
        case "use_app": return "この画面にはこの立場では入れません。アプリをお使いください。"
        default: return "うまくいきませんでした（\(r.error)）。"
        }
    }
}

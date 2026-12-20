import Foundation

// 右（detail）：参加 QR・測量士ログイン・現場の作成と終了。

/// 参加 QR。期限（サーバの expires_at）を過ぎたら QR を出さない（古い QR を見せ続けない）。
// 判断待ち: 期限はサーバの時計の文字。iPad の時計とずれていると残り時間もずれる（今は iPad の時計で数える）。
@MainActor
public final class JoinQRStore {
    public enum State: Equatable, Sendable {
        case none
        case active(qr: JoinQR, tid: String, expiresAt: Date)
        case expired(tid: String)
        case revoked
    }
    public static let fallbackLifetime: TimeInterval = 600
    public let commander: Commander
    public let clock: AdvanceClock
    public var onChange: (() -> Void)?
    public private(set) var state: State = .none
    public private(set) var message: String?

    public init(commander: Commander, clock: AdvanceClock) { self.commander = commander; self.clock = clock }

    /// 画面に出す QR の文字（期限内の時だけ）。
    public var payload: String? {
        if case .active(let q, _, let exp) = state, clock.now() < exp { return q.payload }
        return nil
    }
    /// 読み上げ用の現場番号。
    public var siteNoText: String? { if case .active(let q, _, _) = state { return q.siteNo }; return nil }
    public var remaining: TimeInterval? {
        if case .active(_, _, let exp) = state { return max(0, exp.timeIntervalSince(clock.now())) }
        return nil
    }
    /// 例「残り 9:59」「失効」。
    public var statusText: String {
        switch state {
        case .none: return "未発行"
        case .active: return "残り \(Countdown.text(remaining ?? 0))"
        case .expired: return "期限切れ"
        case .revoked: return "失効"
        }
    }

    public func issue() async {
        do {
            _ = try commander.requireSite()
            let r = try await commander.issueJoinQR()
            let exp = Self.parseDate(r.expiresAt) ?? clock.now().addingTimeInterval(Self.fallbackLifetime)
            state = .active(qr: r.qr, tid: r.tid, expiresAt: exp); message = nil
        } catch { message = advanceMessage(error) }
        tick()
    }
    /// 1秒ごとに呼ぶ。期限を過ぎたら「期限切れ」へ。
    public func tick() {
        if case .active(_, let tid, let exp) = state, clock.now() >= exp { state = .expired(tid: tid) }
        changed()
    }
    public func revoke() async {
        guard case .active(_, let tid, _) = state else { return }
        do { try await commander.revokeTicket(tid); state = .revoked; message = nil }
        catch GatewayError.notFound { state = .revoked }          // もう失効していた
        catch { message = advanceMessage(error) }
        changed()
    }
    /// 出し直し：今の札を失効させてから新しく出す。
    public func reissue() async {
        if case .active = state { await revoke(); if case .active = state { return } }   // 失効できなければ出し直さない
        await issue()
    }
    public func reset() { state = .none; message = nil; changed() }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.date(from: s)
    }
    private func changed() { onChange?() }
}

/// 測量士ログイン（iPad が QR を 60 秒出し、本人スマホの承認を待つ）。
// 判断待ち: ログアウトの口（/v1/surveyor/logout）が試験の口に無い。今は iPad の中の測量士のセッションを捨てるだけ。
@MainActor
public final class SurveyorLoginStore {
    public enum State: Equatable, Sendable {
        case loggedOut
        case waiting(qr: String, qid: String, expiresAt: Date)
        case expired
        case loggedIn
    }
    public static let qrLifetime: TimeInterval = 60
    public let commander: Commander
    public let clock: AdvanceClock
    public var onChange: (() -> Void)?
    public private(set) var state: State
    public private(set) var message: String?

    public init(commander: Commander, clock: AdvanceClock) {
        self.commander = commander; self.clock = clock
        state = commander.client.surveyorToken == nil ? .loggedOut : .loggedIn
    }
    public var payload: String? { if case .waiting(let q, _, let exp) = state, clock.now() < exp { return q }; return nil }
    public var statusText: String {
        switch state {
        case .loggedOut: return "ログインしていません"
        case .waiting(_, _, let exp): return "本人のスマホで承認してください（残り \(Countdown.text(exp.timeIntervalSince(clock.now()))))"
        case .expired: return "期限が切れました。出し直してください"
        case .loggedIn: return "ログイン中"
        }
    }

    public func start() async {
        do {
            let r = try await commander.startSurveyorLogin()
            guard LoginPayload.isValid(r.qr) else { throw AdvanceStoreError.badQR }
            state = .waiting(qr: r.qr, qid: r.qid, expiresAt: clock.now().addingTimeInterval(Self.qrLifetime)); message = nil
        } catch { message = advanceMessage(error) }
        changed()
    }
    /// 数秒ごとに呼ぶ。期限を過ぎていれば問い合わせずに「期限切れ」。
    public func poll() async {
        guard case .waiting(_, let qid, let exp) = state else { return }
        if clock.now() >= exp { state = .expired; changed(); return }
        do { if try await commander.pollSurveyorLogin(qid: qid) { state = .loggedIn; message = nil } }
        catch GatewayError.expired { state = .expired }
        catch { message = advanceMessage(error) }
        changed()
    }
    public func logout() { commander.client.surveyorToken = nil; state = .loggedOut; changed() }
    private func changed() { onChange?() }
}

/// 現場の作成と終了。
@MainActor
public final class SiteLifecycleStore {
    public enum Phase: Equatable, Sendable { case noSite, open(siteID: String), closed }
    public let commander: Commander
    public var onChange: (() -> Void)?
    public private(set) var cases: [AllowedCase] = []
    public private(set) var phase: Phase
    public private(set) var message: String?

    public init(commander: Commander) {
        self.commander = commander
        phase = commander.siteID.map { .open(siteID: $0) } ?? .noSite
    }

    public func loadCases() async {
        do { cases = try await commander.allowedCases(); message = nil } catch { message = advanceMessage(error) }
        changed()
    }
    /// 作る前の確かめ（許可された案件・系・上限台数）。
    public func validate(caseCode: String, crs: String, cap: Int) throws {
        guard cases.contains(where: { $0.code == caseCode }) else { throw AdvanceStoreError.caseNotAllowed(caseCode) }
        guard !crs.trimmingCharacters(in: .whitespaces).isEmpty else { throw AdvanceStoreError.missingCRS }
        guard (1...RequestsStore.maxRovers).contains(cap) else { throw AdvanceStoreError.badCap(cap) }
    }
    @discardableResult
    public func create(caseCode: String, crs: String, name: String, cap: Int = 10) async -> Bool {
        do {
            try validate(caseCode: caseCode, crs: crs, cap: cap)
            try await commander.createSite(caseCode: caseCode, crs: crs, name: name, cap: cap)
            guard let sid = commander.siteID else { throw GatewayError.badResponse(-5) }
            phase = .open(siteID: sid); message = nil; changed(); return true
        } catch { message = advanceMessage(error); changed(); return false }
    }
    /// 閉じる前に出す文。未決が0なら nil。
    public func closeWarning(unreviewed: Int) -> String? { unreviewed == 0 ? nil : AdvanceStoreError.unconfirmedUnreviewed(unreviewed).message + "。閉じますか" }
    /// 閉じる。未決があれば confirmed が要る（確かめずに閉じない）。
    @discardableResult
    public func close(unreviewed: Int, confirmed: Bool) async -> Bool {
        guard case .open = phase else { message = AdvanceStoreError.noSite.message; changed(); return false }
        if unreviewed > 0 && !confirmed { message = closeWarning(unreviewed: unreviewed); changed(); return false }
        do { try await commander.close(); phase = .closed; message = nil; changed(); return true }
        catch { message = advanceMessage(error); changed(); return false }
    }
    func adopted(_ sid: String) { phase = .open(siteID: sid); changed() }
    private func changed() { onChange?() }
}

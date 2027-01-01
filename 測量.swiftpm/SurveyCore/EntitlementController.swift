import Foundation

/// 有料機能を開けるかの入口。判定は権利票だけを見る。
/// v1 の既定は `enforced = true`。権利票が無い有料機能は、ここでは開かない。
/// 権利票がまだ繋がっていないあいだの StoreKit 控えは `PaidFeatureAccess` が見る。
/// 画面試験の Debug ビルドだけ、起動引数でロックを外す。
/// 時計が戻ったときはロックせず、`refreshRequired` だけ立てる。
public final class EntitlementController {
    public var enforced: Bool
    public let verifier: any EntitlementTicketVerifier
    public private(set) var ticket: EntitlementTicket?
    public private(set) var refreshRequired = false
    /// サーバーの席（業務口の利用券 `ArtsTicket`）から開ける段と期限。Ed25519 の権利票が無い間もこれで開く（2026-12-20 追加）。
    public private(set) var seatPlan: SubscriptionPlan?
    public private(set) var seatOpenUntil: Date?

    public init(enforced: Bool = true, verifier: any EntitlementTicketVerifier = UnconfiguredTicketVerifier()) {
        self.enforced = enforced
        self.verifier = verifier
    }

    /// 無料は、期限切れ・保留・返金・失効のあとでも開ける。
    /// ロックがオフのあいだは、有料も開ける。
    public func allows(_ feature: PaidFeature, at now: Date = Date()) -> Bool {
        if feature.tier == .free { return true }
        if !enforced { return true }
        if let seatPlan, let seatOpenUntil, now < seatOpenUntil, seatPlan.includes(feature) { return true }
        guard let ticket, ticket.grantsPaidAccess(at: now) else { return false }
        guard ticket.plan.includes(feature) else { return false }
        if ticket.features.isEmpty { return true }
        return ticket.features.contains(feature)
    }

    /// サーバーの利用券を入れる。席が無い・期限切れ・圏外 7 日を過ぎた券は閉じる。
    public func applySeat(_ seat: ArtsTicket?, now: Date = Date()) {
        seatPlan = seat?.plan(at: now)
        seatOpenUntil = seatPlan == nil ? nil : seat?.openUntil
    }

    /// 署名検証が済んだ票だけを入れる。未検証の JSON では呼ばない。
    @discardableResult
    public func applyVerifiedTicket(_ ticket: EntitlementTicket) -> Bool {
        guard ticket.ver == EntitlementTicket.supportedVersion else { return false }
        self.ticket = ticket
        return true
    }

    @discardableResult
    public func ingest(
        signedPayload: Data,
        signature: Data,
        now: Date,
        uptime: TimeInterval,
        clock: any ServerClockStoring
    ) -> TicketVerificationResult {
        let result = verifier.verify(signedPayload: signedPayload, signature: signature)
        guard case .verified(let ticket) = result else { return result }
        guard applyVerifiedTicket(ticket) else { return .rejected(.unsupportedVersion) }
        recordServerTime(ticket.serverTime, now: now, uptime: uptime, clock: clock)
        return .verified(ticket)
    }

    public func restoreClock(now: Date, uptime: TimeInterval, clock: any ServerClockStoring) {
        let assessment = ServerClockGuard.assess(previous: clock.loadCheckpoint(), now: now, uptime: uptime)
        refreshRequired = assessment == .refreshRequired
    }

    /// 水位より時計が戻っていたら、古い水位は残し、印だけ付ける。機能は止めない。
    public func recordServerTime(
        _ serverTime: Date,
        now: Date,
        uptime: TimeInterval,
        clock: any ServerClockStoring
    ) {
        let previous = clock.loadCheckpoint()
        let assessment = ServerClockGuard.assess(previous: previous, now: now, uptime: uptime)
        if assessment == .refreshRequired {
            refreshRequired = true
            return
        }
        refreshRequired = false
        let watermark = max(previous?.lastServerTime ?? serverTime, serverTime)
        clock.saveCheckpoint(
            ServerClockCheckpoint(lastServerTime: watermark, wallClock: now, monotonicUptime: uptime)
        )
    }
}

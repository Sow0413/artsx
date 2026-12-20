import StoreKit
import SwiftUI
import UIKit
import SurveyCore

/// StoreKit 2 の購入、復元、更新の監視。
/// 起動直後にはストアへ聞かない。出す画面のプランを開いたときだけ始める。
/// 署名なしの UI テストが、App Store のサインインを出さないため。
/// 有料機能を開けるかは権利票側。ここでの購読表示は、Apple ID の状態を見せるだけ。
@MainActor
final class BillingController: ObservableObject {
    let gate: EntitlementController
    let appAccountToken: UUID

    @Published private(set) var products: [Product] = []
    @Published private(set) var storePlan: SubscriptionPlan?
    @Published private(set) var statusMessage = ""
    @Published private(set) var isBusy = false
    @Published private(set) var refreshRequired = false

    private let clock: any ServerClockStoring
    /// アーツXの業務口の名乗り（購入の印と、署名つき取引の送り先）。SurveyApp が起動時に結ぶ。
    weak var account: ArtsAccountModel?
    private let seatSync: any SeatSyncing
    private var updatesTask: Task<Void, Never>?

    /// Release は常にロックする。Debug の画面試験だけ `-surveyUITest` で外す。
    /// 既定引数から呼べるよう、MainActor の外に置く。
    nonisolated static var releaseEnforced: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-surveyUITest") {
            return false
        }
        #endif
        return true
    }

    init(
        gate: EntitlementController = EntitlementController(
            enforced: BillingController.releaseEnforced,
            verifier: Ed25519TicketVerifier(rawPublicKeys: [:])
        ),
        clock: (any ServerClockStoring)? = nil,
        seatSync: any SeatSyncing = UnconfiguredSeatSync(),
        appAccountToken: UUID? = nil
    ) {
        let store = clock ?? KeychainServerClockStore()
        self.clock = store
        self.seatSync = seatSync
        self.gate = gate
        self.appAccountToken = appAccountToken ?? InstallTokenStore.token()
        gate.restoreClock(now: Date(), uptime: ProcessInfo.processInfo.systemUptime, clock: store)
        refreshRequired = gate.refreshRequired
    }

    func activate() async {
        listenIfNeeded()
        await loadProducts()
        await refreshStorePlan()
    }

    /// iPad 司令塔。権利票が無くても、Sandbox の Advance 購読なら開ける。
    func allowsCommander(at now: Date = Date()) -> Bool {
        CommandTowerAccess.allows(
            enforced: gate.enforced,
            ticketAllowsCommander: gate.allows(.commander, at: now),
            storePlan: storePlan
        )
    }

    func product(for plan: SubscriptionPlan) -> Product? {
        guard let productID = plan.productID else { return nil }
        return products.first { $0.id == productID }
    }

    func purchase(_ plan: SubscriptionPlan) async {
        let copy = PaywallCopy.resolve()
        guard let product = product(for: plan) else {
            statusMessage = copy.productUnavailable
            return
        }
        isBusy = true
        defer { isBusy = false }
        // 購入の印はサーバーの契約者の印（2026-12-20）。取れない時は買わせない（印の違う購入は席に結べない）。
        var token = appAccountToken
        if let account, ArtsAccountModel.networkAllowed {
            guard let serverToken = await account.appleAccountToken() else {
                statusMessage = "サーバーにつながりません。電波の良い所でもう一度お試しください。"
                return
            }
            token = serverToken
        }
        do {
            let result = try await product.purchase(options: [.appAccountToken(token)])
            switch result {
            case .success(let verification):
                await handle(verification)
                statusMessage = gate.enforced ? copy.purchasedWhileLocked : copy.purchased
                await refreshTicket(keepExistingStatus: true)
            case .userCancelled:
                statusMessage = copy.cancelled
            case .pending:
                statusMessage = copy.pending
            @unknown default:
                statusMessage = copy.purchaseFailed
            }
        } catch {
            statusMessage = copy.purchaseFailed
        }
    }

    func restore() async {
        let copy = PaywallCopy.resolve()
        isBusy = true
        defer { isBusy = false }
        do {
            try await AppStore.sync()
            await refreshStorePlan()
            statusMessage = copy.restored
            // 機種変更: 前の端末の席をこの端末へ移す（30日に3回まで・サーバーが数える）。
            for await result in StoreKit.Transaction.currentEntitlements {
                guard case .verified(let transaction) = result, transaction.revocationDate == nil,
                      SubscriptionPlan(productID: transaction.productID) != nil else { continue }
                if let reply = await account?.sendPurchase(jws: result.jwsRepresentation, moveIfElsewhere: true), !reply.ok {
                    statusMessage = ArtsAccount.message(reply)
                }
            }
        } catch {
            statusMessage = copy.restoreFailed
        }
    }

    func showManageSubscriptions() async {
        let copy = PaywallCopy.resolve()
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            statusMessage = copy.manageUnavailable
            return
        }
        do {
            try await AppStore.showManageSubscriptions(in: scene)
        } catch {
            statusMessage = copy.manageUnavailable
        }
    }

    func refreshTicket(keepExistingStatus: Bool = false) async {
        let copy = PaywallCopy.resolve()
        let request = SeatSyncRequest(
            appAccountToken: appAccountToken,
            deviceId: appAccountToken.uuidString,
            seatId: gate.ticket?.seatId,
            tenantId: gate.ticket?.tenantId,
            store: .appStore
        )
        do {
            let envelope = try await seatSync.fetchTicket(request)
            let result = gate.ingest(
                signedPayload: envelope.payload,
                signature: envelope.signature,
                now: Date(),
                uptime: ProcessInfo.processInfo.systemUptime,
                clock: clock
            )
            refreshRequired = gate.refreshRequired
            switch result {
            case .verified:
                statusMessage = copy.ticketUpdated
            case .rejected(.verifierNotConfigured):
                statusMessage = copy.ticketVerifierNotReady
            case .rejected:
                statusMessage = copy.ticketRejected
            }
        } catch let error as SeatSyncError where error == .notConfigured {
            if !keepExistingStatus || statusMessage.isEmpty {
                statusMessage = copy.seatSyncNotReady
            }
        } catch {
            statusMessage = copy.seatSyncNotReady
        }
    }

    private func listenIfNeeded() {
        guard updatesTask == nil else { return }
        updatesTask = Task { @MainActor in
            await self.observeTransactions()
        }
    }

    private func observeTransactions() async {
        for await update in StoreKit.Transaction.updates {
            await handle(update)
        }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        // 署名つき取引をサーバーへ。Apple の署名と印をサーバーが確かめて、この端末に席を付ける。
        if SubscriptionPlan(productID: transaction.productID) != nil, let account {
            await account.sendPurchase(jws: result.jwsRepresentation, moveIfElsewhere: false)
        }
        await transaction.finish()
        await refreshStorePlan()
    }

    private func loadProducts() async {
        let copy = PaywallCopy.resolve()
        do {
            let loaded = try await Product.products(for: SubscriptionCatalog.productIDs)
            products = loaded.sorted { lhs, rhs in
                let left = SubscriptionPlan(productID: lhs.id)?.rank ?? 0
                let right = SubscriptionPlan(productID: rhs.id)?.rank ?? 0
                return left < right
            }
            if products.isEmpty {
                statusMessage = copy.productUnavailable
            } else if statusMessage == copy.productUnavailable {
                statusMessage = ""
            }
        } catch {
            products = []
            statusMessage = copy.productUnavailable
        }
    }

    private func refreshStorePlan() async {
        var best: SubscriptionPlan?
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.revocationDate == nil else { continue }
            if let expiration = transaction.expirationDate, expiration < Date() { continue }
            guard let plan = SubscriptionPlan(productID: transaction.productID) else { continue }
            if let best, best.rank >= plan.rank { continue }
            best = plan
        }
        storePlan = best
    }
}

import StoreKit
import SwiftUI
import SurveyCore

struct PlanEntryButton: View {
    var action: () -> Void

    var body: some View {
        Button(PaywallCopy.japanese.title, action: action)
            .font(SurveyType(14, .heavy))
            .foregroundStyle(SurveyColor.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(SurveyColor.card)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel(PaywallCopy.resolve().title)
            .accessibilityIdentifier("plan-entry")
    }
}

struct PaywallView: View {
    @EnvironmentObject private var billing: BillingController
    @Environment(\.dismiss) private var dismiss

    private var copy: PaywallCopy { PaywallCopy.resolve() }

    static let termsOfUseURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacyPolicyURL = URL(string: "https://www.arts-db.com/artsx-privacy")!

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !billing.gate.enforced {
                        note(copy.unlockedBuildNote)
                    }
                    if billing.refreshRequired {
                        note(copy.clockRefreshNote)
                    }
                    note(copy.deviceRule)
                    note(copy.transferRule)
                    note(copy.freeTierRule)
                    note(copy.groupRule)
                    note(copy.paymentRule)
                    if let storePlan = billing.storePlan {
                        Text("\(copy.storeSubscribed): \(copy.planName(storePlan))")
                            .font(SurveyType(16, .heavy))
                            .foregroundStyle(SurveyColor.text)
                    }
                    ForEach(SubscriptionCatalog.paidPlans, id: \.self) { plan in
                        planCard(plan)
                    }
                    freeList
                    if !billing.statusMessage.isEmpty {
                        Text(billing.statusMessage)
                            .font(SurveyType(15, .heavy))
                            .foregroundStyle(SurveyColor.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    actionButton(copy.restoreTitle, identifier: "paywall-restore") {
                        Task { await billing.restore() }
                    }
                    actionButton(copy.manageTitle, identifier: "paywall-manage") {
                        Task { await billing.showManageSubscriptions() }
                    }
                    Link(destination: SubscriptionCatalog.appleManageSubscriptionsURL) {
                        Text(copy.appleManageLinkTitle)
                            .font(SurveyType(16, .heavy))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("paywall-apple-manage")
                    Text(copy.renewalDisclosure)
                        .font(SurveyType(14, .semibold))
                        .foregroundStyle(SurveyColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("paywall-renewal")
                    Link(destination: Self.termsOfUseURL) {
                        Text(copy.termsTitle)
                            .font(SurveyType(16, .heavy))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("paywall-terms")
                    Link(destination: Self.privacyPolicyURL) {
                        Text(copy.privacyTitle)
                            .font(SurveyType(16, .heavy))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("paywall-privacy")
                    actionButton(copy.refreshTicketTitle, identifier: "paywall-refresh-ticket") {
                        Task { await billing.refreshTicket() }
                    }
                }
                .padding(16)
            }
            .background(SurveyColor.background)
            .navigationTitle(copy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy.closeTitle) { dismiss() }
                        .font(SurveyType(17, .heavy))
                }
            }
        }
        .modifier(SurveyScheme())
        .accessibilityIdentifier("paywall")
        .task { await billing.activate() }
    }

    private func planCard(_ plan: SubscriptionPlan) -> some View {
        let product = billing.product(for: plan)
        let price = product?.displayPrice ?? plan.priceLabel
        return VStack(alignment: .leading, spacing: 8) {
            Text(copy.planName(plan))
                .font(SurveyType(22, .heavy))
            Text("\(copy.monthlyPrefix) \(price)")
                .font(SurveyType(18, .heavy))
            if let trial = trialLine(product) {
                Text(trial)
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.muted)
            }
            if plan == .advance {
                Text(copy.advanceIncludesStandard)
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.text)
            }
            ForEach(listedFeatures(plan), id: \.self) { feature in
                Text("・\(copy.featureName(feature))")
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.text)
            }
            Button {
                Task { await billing.purchase(plan) }
            } label: {
                Text(copy.planName(plan))
                    .font(SurveyType(18, .heavy))
                    .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints)
                    .background(product == nil || billing.isBusy ? SurveyColor.grey : SurveyColor.blue)
                    .foregroundStyle(SurveyColor.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(product == nil || billing.isBusy)
            .accessibilityIdentifier("paywall-purchase-\(plan.rawValue)")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SurveyColor.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
        )
    }

    private var freeList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(copy.planName(.free))
                .font(SurveyType(18, .heavy))
            ForEach(PaidFeature.freeFeatures, id: \.self) { feature in
                Text("・\(copy.featureName(feature))")
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.muted)
            }
        }
    }

    private func listedFeatures(_ plan: SubscriptionPlan) -> [PaidFeature] {
        switch plan {
        case .free:
            return PaidFeature.freeFeatures
        case .standard:
            return PaidFeature.standardFeatures
        case .advance:
            return PaidFeature.advanceFeatures
        }
    }

    /// 商品が未取得のあいだは、カタログの 14 日を出す。取得後は、無料体験が 14 日のときだけ同じ文を出す。
    private func trialLine(_ product: Product?) -> String? {
        guard let product else { return copy.trialLine }
        guard let offer = product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else {
            return nil
        }
        guard Self.freeTrialDays(offer.period) == SubscriptionCatalog.trialDays else { return nil }
        return copy.trialLine
    }

    private static func freeTrialDays(_ period: Product.SubscriptionPeriod) -> Int? {
        switch period.unit {
        case .day:
            return period.value
        case .week:
            return period.value * 7
        case .month:
            return nil
        case .year:
            return nil
        @unknown default:
            return nil
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(SurveyType(15, .semibold))
            .foregroundStyle(SurveyColor.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func actionButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints)
                .background(SurveyColor.card)
                .foregroundStyle(SurveyColor.text)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(billing.isBusy)
        .accessibilityIdentifier(identifier)
    }
}

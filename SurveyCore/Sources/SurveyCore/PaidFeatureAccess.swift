import Foundation

/// 有料機能を開けるか。権利票が本線で、権利票がまだ繋がっていないあいだだけ StoreKit 2 の購読を控えにする。
///
/// - 無料の枠は、期限切れのあとでも開ける。
/// - `enforced == false` なら開ける（Debug の画面試験）。
/// - 権利票がその機能を許すなら開ける。
/// - 権利票の検証と座席同期がまだ繋がっていないときだけ、検証済みの StoreKit 購読が枠に含めば開ける。
/// - 権利票が繋がったあとは、StoreKit の購読だけでは開けない。
public enum PaidFeatureAccess {
    public static func allows(
        feature: PaidFeature,
        enforced: Bool,
        ticketAllows: Bool,
        storePlan: SubscriptionPlan?,
        ticketsReady: Bool
    ) -> Bool {
        if feature.tier == .free { return true }
        if !enforced { return true }
        if ticketAllows { return true }
        guard !ticketsReady else { return false }
        guard let storePlan else { return false }
        return storePlan.includes(feature)
    }

    /// 公開鍵つきの検証と、座席同期の両方が揃ったときだけ、権利票を本線にする。
    public static func ticketsReady(
        verifierConfigured: Bool,
        seatSyncConfigured: Bool
    ) -> Bool {
        verifierConfigured && seatSyncConfigured
    }
}

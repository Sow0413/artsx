import Foundation

/// iPad 司令塔を開けるか。
/// ロックがオフなら開ける。権利票が指揮を許すときも開ける。
/// 権利票の検証がまだ繋がっていない TestFlight / Sandbox では、StoreKit 2 の Advance 購読で開ける。
/// 権利票が繋がったあとは、StoreKit の購読だけでは開けない。
public enum CommandTowerAccess {
    public static func allows(
        enforced: Bool,
        ticketAllowsCommander: Bool,
        storePlan: SubscriptionPlan?,
        ticketsReady: Bool = false
    ) -> Bool {
        PaidFeatureAccess.allows(
            feature: .commander,
            enforced: enforced,
            ticketAllows: ticketAllowsCommander,
            storePlan: storePlan,
            ticketsReady: ticketsReady
        )
    }
}

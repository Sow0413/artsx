import Foundation

/// iPad 司令塔を開けるか。
/// ロックがオフなら開ける。権利票が指揮を許すときも開ける。
/// 権利票の検証がまだ繋がっていない TestFlight / Sandbox では、StoreKit 2 の Advance 購読で開ける。
public enum CommandTowerAccess {
    public static func allows(
        enforced: Bool,
        ticketAllowsCommander: Bool,
        storePlan: SubscriptionPlan?
    ) -> Bool {
        if !enforced { return true }
        if ticketAllowsCommander { return true }
        return storePlan == .advance
    }
}

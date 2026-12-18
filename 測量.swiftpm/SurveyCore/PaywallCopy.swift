import Foundation

/// ペイウォールに出す文。アプリの既定は日本語。英語ロケールでは英語。
public struct PaywallCopy: Equatable, Sendable {
    public var title: String
    public var closeTitle: String
    public var deviceRule: String
    public var transferRule: String
    public var freeTierRule: String
    public var paymentRule: String
    public var groupRule: String
    public var trialLine: String
    public var monthlyPrefix: String
    public var unlockedBuildNote: String
    public var advanceIncludesStandard: String
    public var restoreTitle: String
    public var manageTitle: String
    public var appleManageLinkTitle: String
    public var refreshTicketTitle: String
    public var productUnavailable: String
    public var purchased: String
    public var purchasedWhileLocked: String
    public var restored: String
    public var cancelled: String
    public var pending: String
    public var purchaseFailed: String
    public var restoreFailed: String
    public var manageUnavailable: String
    public var ticketVerifierNotReady: String
    public var ticketUpdated: String
    public var ticketRejected: String
    public var seatSyncNotReady: String
    public var clockRefreshNote: String
    public var storeSubscribed: String
    public var renewalDisclosure: String
    public var termsTitle: String
    public var privacyTitle: String

    public func featureName(_ feature: PaidFeature) -> String {
        switch feature {
        case .builtinGNSS: return names.builtinGNSS
        case .mapPositionAccuracy: return names.mapPositionAccuracy
        case .siteCoordinateBook: return names.siteCoordinateBook
        case .csvBackup: return names.csvBackup
        case .externalReceiver: return names.externalReceiver
        case .ntripRTK: return names.ntripRTK
        case .drawingsOverlay: return names.drawingsOverlay
        case .localization: return names.localization
        case .cadStakeout: return names.cadStakeout
        case .sima: return names.sima
        case .server: return names.server
        case .commander: return names.commander
        }
    }

    public func planName(_ plan: SubscriptionPlan) -> String {
        switch plan {
        case .free: return names.freePlan
        case .standard: return names.standardPlan
        case .advance: return names.advancePlan
        }
    }

    public var auditText: String {
        [
            title, closeTitle, deviceRule, transferRule, freeTierRule, paymentRule, groupRule, trialLine, monthlyPrefix,
            unlockedBuildNote, advanceIncludesStandard, restoreTitle, manageTitle, appleManageLinkTitle,
            refreshTicketTitle, productUnavailable, purchased, purchasedWhileLocked, restored, cancelled,
            pending, purchaseFailed, restoreFailed, manageUnavailable, ticketVerifierNotReady, ticketUpdated,
            ticketRejected, seatSyncNotReady, clockRefreshNote, storeSubscribed, renewalDisclosure,
            termsTitle, privacyTitle,
            names.builtinGNSS, names.mapPositionAccuracy, names.siteCoordinateBook, names.csvBackup,
            names.externalReceiver, names.ntripRTK, names.drawingsOverlay, names.localization,
            names.cadStakeout, names.sima, names.server, names.commander, names.freePlan,
            names.standardPlan, names.advancePlan
        ].joined(separator: "\n")
    }

    public static func == (lhs: PaywallCopy, rhs: PaywallCopy) -> Bool {
        lhs.auditText == rhs.auditText
    }

    public static func resolve(locale: Locale = .current) -> PaywallCopy {
        let code = locale.languageCode?.lowercased() ?? ""
        if code.hasPrefix("en") { return .english }
        return .japanese
    }

    private var names: Names

    private struct Names: Equatable, Sendable {
        var builtinGNSS: String
        var mapPositionAccuracy: String
        var siteCoordinateBook: String
        var csvBackup: String
        var externalReceiver: String
        var ntripRTK: String
        var drawingsOverlay: String
        var localization: String
        var cadStakeout: String
        var sima: String
        var server: String
        var commander: String
        var freePlan: String
        var standardPlan: String
        var advancePlan: String
    }

    public static let japanese = PaywallCopy(
        title: "プラン",
        closeTitle: "閉じる",
        deviceRule: "購入1件につき、同時に使える端末は1台です。",
        transferRule: "端末やストアをまたぐ移し替えは、30日につき3回までです。",
        freeTierRule: "期限切れ、解約、保留、返金のあとも、無料の範囲は使えます。座標簿の閲覧と CSV の書き出しは、いつでも使えます。",
        paymentRule: "支払いは App Store の中だけで完結します。この画面から、App Store 以外の支払いには案内しません。",
        groupRule: "Standard と Advance は同じサブスクリプショングループです。アップグレードとダウングレードは、Apple のサブスクリプション管理で切り替えます。",
        trialLine: "14日間の無料体験",
        monthlyPrefix: "月額",
        unlockedBuildNote: "このビルドでは、有料機能のロックは入っていません。",
        advanceIncludesStandard: "Standard のすべてを含みます。",
        restoreTitle: "購入を復元",
        manageTitle: "サブスクリプションを管理",
        appleManageLinkTitle: "Apple のサブスクリプション管理を開く",
        refreshTicketTitle: "権利票を更新",
        productUnavailable: "App Store から商品を取得できませんでした。商品が取れてから購入できます。",
        purchased: "購入を受け付けました。座席の権利票は、サーバー接続後に反映します。",
        purchasedWhileLocked: "購入を受け付けました。権利票の検証ができるまで、有料機能は開きません。",
        restored: "App Store の購入を確認しました。",
        cancelled: "購入をキャンセルしました。",
        pending: "購入は保留です。承認されると反映されます。",
        purchaseFailed: "購入できませんでした。",
        restoreFailed: "購入を復元できませんでした。",
        manageUnavailable: "サブスクリプション管理を開けませんでした。",
        ticketVerifierNotReady: "権利票の署名検証は、まだ接続していません。",
        ticketUpdated: "権利票を更新しました。",
        ticketRejected: "権利票を確認できませんでした。",
        seatSyncNotReady: "座席の同期は、サーバー仕様が決まってから接続します。",
        clockRefreshNote: "端末の時計が戻っています。次にオンラインで同期したとき、権利票を更新します。機能は止めていません。",
        storeSubscribed: "この Apple ID の購読",
        renewalDisclosure: "自動更新サブスクリプションです。期間終了の24時間前までに、Apple Accountの設定から解約できます。14日間の無料体験のあと、月額が自動で課金されます。",
        termsTitle: "利用規約（Apple 標準 EULA）",
        privacyTitle: "プライバシーポリシー",
        names: Names(
            builtinGNSS: "端末の GNSS",
            mapPositionAccuracy: "地図・位置・精度",
            siteCoordinateBook: "現場と座標簿の閲覧",
            csvBackup: "CSV の書き出し・読み込みとバックアップ",
            externalReceiver: "外部受信機",
            ntripRTK: "NTRIP / RTK",
            drawingsOverlay: "図面の重ね",
            localization: "ローカライズ",
            cadStakeout: "CAD 測設",
            sima: "SIMA",
            server: "サーバー機能",
            commander: "指揮",
            freePlan: "無料",
            standardPlan: "Standard",
            advancePlan: "Advance"
        )
    )

    public static let english = PaywallCopy(
        title: "Plans",
        closeTitle: "Close",
        deviceRule: "One purchase covers one device at a time.",
        transferRule: "Moving a purchase between devices or stores is limited to 3 times in 30 days.",
        freeTierRule: "After expiration, cancellation, a billing hold, or a refund, the free tier stays available. Coordinate book viewing and CSV export remain usable.",
        paymentRule: "Payment happens only inside the App Store. This screen does not link to any other way to pay.",
        groupRule: "Standard and Advance are in one subscription group. Upgrade or downgrade from Apple's subscription management.",
        trialLine: "14-day free trial",
        monthlyPrefix: "Monthly",
        unlockedBuildNote: "Paid features are not locked in this build.",
        advanceIncludesStandard: "Includes every Standard feature.",
        restoreTitle: "Restore purchases",
        manageTitle: "Manage subscription",
        appleManageLinkTitle: "Open Apple subscription management",
        refreshTicketTitle: "Refresh entitlement ticket",
        productUnavailable: "The App Store products could not be loaded. Purchase stays unavailable until they load.",
        purchased: "Purchase received. The seat ticket applies after the server is connected.",
        purchasedWhileLocked: "Purchase received. Paid features stay closed until the ticket can be verified.",
        restored: "Checked purchases with the App Store.",
        cancelled: "Purchase cancelled.",
        pending: "Purchase is pending approval.",
        purchaseFailed: "Purchase failed.",
        restoreFailed: "Could not restore purchases.",
        manageUnavailable: "Could not open subscription management.",
        ticketVerifierNotReady: "Signed ticket verification is not connected yet.",
        ticketUpdated: "Entitlement ticket updated.",
        ticketRejected: "The entitlement ticket could not be confirmed.",
        seatSyncNotReady: "Seat sync connects after the server contract is fixed.",
        clockRefreshNote: "The device clock moved backward. The ticket will refresh on the next online sync. Features stay available.",
        storeSubscribed: "Subscription on this Apple ID",
        renewalDisclosure: "Auto-renewable subscription. Cancel in Apple Account settings at least 24 hours before the period ends. After the 14-day free trial, the monthly price is billed automatically.",
        termsTitle: "Terms of Use (Apple Standard EULA)",
        privacyTitle: "Privacy Policy",
        names: Names(
            builtinGNSS: "Built-in GNSS",
            mapPositionAccuracy: "Map, position, and accuracy",
            siteCoordinateBook: "Sites and coordinate book",
            csvBackup: "CSV export, import, and backup",
            externalReceiver: "External receiver",
            ntripRTK: "NTRIP / RTK",
            drawingsOverlay: "Drawing overlay",
            localization: "Localization",
            cadStakeout: "CAD stakeout",
            sima: "SIMA",
            server: "Server features",
            commander: "Commander",
            freePlan: "Free",
            standardPlan: "Standard",
            advancePlan: "Advance"
        )
    )
}

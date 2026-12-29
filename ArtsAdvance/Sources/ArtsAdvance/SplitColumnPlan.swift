import Foundation

/// 12.9/13 インチと 10/10.9/11 インチの iPad で、地図の列を一番広くするための幅。
/// ポイント数は縦置きの論理ポイント（12.9" は 1024×1366、13" は 1032×1376、11" は 834×1194、
/// 10.9" は 820×1180、10.2" は 810×1080）。横置きはその入れ替え。
/// 全画面の iPad は縦でも横でも size class が regular なので、幅と高さで決める。
public struct SplitColumnPlan: Equatable, Sendable {
    public var sidebarMin: Double
    public var sidebarIdeal: Double
    public var sidebarMax: Double
    public var detailMin: Double
    public var detailIdeal: Double
    public var detailMax: Double
    public var contentMin: Double
    /// 横置きで幅が足りる時だけ左を出す。縦置き・狭い幅は畳む。
    public var showsSidebar: Bool
    /// 地図の印を、浮いている左右の板の下へ置かない余白。
    public var plotLeadingInset: Double
    public var plotTrailingInset: Double
    /// 中央下の主要ボタン列の高さ。
    public var bottomBarHeight: Double

    public init(sidebarMin: Double, sidebarIdeal: Double, sidebarMax: Double,
                detailMin: Double, detailIdeal: Double, detailMax: Double,
                contentMin: Double, showsSidebar: Bool,
                plotLeadingInset: Double? = nil, plotTrailingInset: Double? = nil,
                bottomBarHeight: Double = 52) {
        self.sidebarMin = sidebarMin
        self.sidebarIdeal = sidebarIdeal
        self.sidebarMax = sidebarMax
        self.detailMin = detailMin
        self.detailIdeal = detailIdeal
        self.detailMax = detailMax
        self.contentMin = contentMin
        self.showsSidebar = showsSidebar
        self.plotLeadingInset = plotLeadingInset ?? (showsSidebar ? sidebarIdeal + 20 : 12)
        self.plotTrailingInset = plotTrailingInset ?? (detailIdeal + 20)
        self.bottomBarHeight = bottomBarHeight
    }

    /// 理想幅で見積もった地図の幅。画面の幅から側欄を引いただけ。
    public func mapWidth(screenWidth: Double) -> Double {
        showsSidebar ? screenWidth - sidebarIdeal - detailIdeal : screenWidth - detailIdeal
    }

    public static func make(width: Double, height: Double) -> SplitColumnPlan {
        let landscape = width > height
        let threeColumn = landscape && width >= 1_000
        if threeColumn && width >= 1_280 {
            // 12.9" / 13" の横置き。地図は端まで塗り、左右は浮く板。
            // 右は採否の文が収まる幅。間の地図は画面の半分より広い。幅は広げない。
            return SplitColumnPlan(sidebarMin: 196, sidebarIdeal: 208, sidebarMax: 220,
                                   detailMin: 252, detailIdeal: 276, detailMax: 292,
                                   contentMin: 560, showsSidebar: true)
        }
        if threeColumn {
            // 10.2" / 10.9" / 11" の横置き。左は細く、右は採否が折れない幅。幅は広げない。
            return SplitColumnPlan(sidebarMin: 172, sidebarIdeal: 184, sidebarMax: 196,
                                   detailMin: 248, detailIdeal: 260, detailMax: 272,
                                   contentMin: 460, showsSidebar: true)
        }
        // 縦置き。左は出さない。右は浮く板で、地図はその下まで端まで塗る。
        // 11インチ縦は採否の理由文が収まる幅にし、印は板の左へ寄せる。
        let wide = width >= 1_000
        let detailIdeal = wide ? 248.0 : 248.0
        return SplitColumnPlan(sidebarMin: 188, sidebarIdeal: 216, sidebarMax: 240,
                               detailMin: wide ? 200 : 220,
                               detailIdeal: detailIdeal,
                               detailMax: detailIdeal,
                               contentMin: max(320, width - detailIdeal), showsSidebar: false)
    }
}

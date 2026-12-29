import Foundation

/// R10 のアンテナ高と傾き補正による、ポール高への足し引き。ViDoc と Drogger の引き方は変えない。
public enum R10Height {
    /// 同梱の表。底から位相中心まで。サーバーの表が来るまではこれを使う。
    public static let bundledAntennaMeters = 0.149
    public static let question = "R10の傾き補正を使っていますか。使っている時は、ポール高を引きません（傾き補正は実機で未確認）。"
    public static let tiltFirst = "R10の傾き補正を使っているか、先に選んでください。まだ記録していません。"
    public static let tiltBroke = "観測の途中で、R10の傾き補正の様子が変わりました。この点は残していません。もう一度、観測の始めから測り直してください。"
    public static let antennaMissing = "R10のアンテナ高をまだ受け取っていません。電波のある所で、アプリを一度開いてください。"

    /// アンテナの分。傾き補正を使っている時は 0。ポール高が未確認なら nil。
    public static func dropMeters(
        poleMeters: Double?,
        poleConfirmed: Bool,
        antennaMeters: Double? = bundledAntennaMeters,
        tiltUsed: Bool?
    ) -> Double? {
        if tiltUsed == true { return 0 }
        guard poleConfirmed, let poleMeters, poleMeters.isFinite, poleMeters > 0 else { return nil }
        let antenna = antennaMeters.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
        return poleMeters + antenna
    }

    public static func line(tilt: R10Tilt?, used: Bool?) -> String? {
        guard let tilt else { return nil }
        if used == nil, tilt.state != .off { return nil }
        if tilt.state == .off { return "R10の傾き補正は効いていないと見ています" }
        if used == true { return "R10の傾き補正: 使っている（押すと変えられます）" }
        return "R10の傾き補正: 使っていない（押すと変えられます）"
    }
}

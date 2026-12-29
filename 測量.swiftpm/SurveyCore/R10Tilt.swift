import Foundation

/// AllyNav R10 の傾き補正が効いているかの見立て。推測。
///
/// R10 の `fmin` は、公開されている IM19（傾き補正の部品）の説明書の MEMS 出力と形が同じで、92バイト目からの4バイトが
/// 状態の印（STATUS、下位が先）にあたる。印の意味はその説明書からの読みで、R10 でも同じかはメーカーに確かめていない。
/// 実機の記録に出たのは 0x0 と 0x10 だけで、INITIALIZED と READY は一度も立っていない。
public enum R10TiltState: String, Equatable, Sendable {
    /// 印がどちらも立っていない。今までどおり、ポール高とアンテナ高を引く。
    case off
    /// 効いているかもしれない。位置がポールの先の物かは、印だけでは決めない。人に選んでもらう。
    case maybe
    /// 知らせが来ない・途切れた・検査値が合わない。人に選んでもらう。
    case unknown

    /// 初期化が済んだ（FInitOk）と読める印。推測。
    public static let initialized = 0x20000
    /// 準備ができた（Ready）と読める印。推測。
    public static let ready = 0x2

    public static func active(_ status: Int) -> Bool { status & (initialized | ready) != 0 }
}

/// 位置1つに添える見立て。`link` はつなぐたび、`change` は見立てが変わるたびに進む。人の答えは、両方が同じ間だけ使う。
public struct R10Tilt: Equatable, Sendable {
    public var state: R10TiltState
    public var link: Int
    public var change: Int

    public init(state: R10TiltState, link: Int = 0, change: Int = 0) {
        self.state = state
        self.link = link
        self.change = change
    }

    /// `before` の時と、高さの扱いが変わったおそれがある。つなぎ直しただけで、効いていないままなら変わっていない。
    public func differs(from before: R10Tilt) -> Bool {
        change != before.change || (link != before.link && state != .off)
    }
}

/// 届いた `fmin` の印を、位置ごとの見立てにする。時刻は動かない時計の秒。
public final class R10TiltWatch {
    private var link = 0
    private var change = 0
    private var linkedAt = 0.0
    private var heardAt: Double?
    private var last = 0
    private var active = false
    private var settled: R10TiltState?

    public init() {}

    public func linked(at: Double) {
        link += 1
        linkedAt = at
        heardAt = nil
        active = false
    }

    /// 検査値の合った `fmin` の印。
    public func heard(_ status: Int, at: Double) {
        last = status
        heardAt = at
        active = active || R10TiltState.active(status)
    }

    /// 位置が1つ届いた。前の位置からの間に一度でも印が立っていれば「効いているかもしれない」。
    public func position(at: Double) -> R10Tilt {
        // つないだ直後で、まだ1つも届いていないだけの間は、変わったとは数えない。
        if heardAt == nil, at - linkedAt <= Self.silentSeconds {
            return R10Tilt(state: .unknown, link: link, change: change)
        }
        let state: R10TiltState
        if heardAt == nil || at - (heardAt ?? 0) > Self.silentSeconds {
            state = .unknown
        } else if active || R10TiltState.active(last) {
            state = .maybe
        } else {
            state = .off
        }
        active = false
        if let settled, settled != state { change += 1 }
        settled = state
        return R10Tilt(state: state, link: link, change: change)
    }

    /// これより長く届かなければ「分からない」。実機の記録（毎秒約20回）では、つながっている間の間は最長 0.4 秒。
    public static let silentSeconds = 1.0
}

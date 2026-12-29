import Foundation

/// 回線へ書いた命令から、レーザーがまだ点いているかもしれないかを覚える。
///
/// 原因（司令との突き合わせ用。出荷前に確認する）:
/// iOS は手順を組み直す `resetLink()` と、`start` の送り直しで `ViDocCommandPlan` を作り直す。
/// 作り直した直後の `lamp` は消灯で、画面へそのまま「消灯」を出していた。
/// `stop()` も消灯の命令を書かない。待機の文（`isWaitLine`）で開始をやり直すと、
/// 消灯を書いていないのに手順だけが消灯へ戻る。
/// 機器は命令を受けるまで点いたままになり得る。
///
/// 直し: 点灯の命令を書いたら点灯中とみなし、消灯の命令を実際に書いたか、
/// 機器の状態（cmd 9 の 0）で消灯を確かめるまで、画面は消灯と言わない。
public struct LaserWatch: Equatable, Sendable {
    /// 点灯の命令を書いたあと、消灯を書いていない、または確かめていない。
    public private(set) var mightBeOn = false
    /// 最後に点灯を書いた向き。true が下。
    public private(set) var beamIsDown = true
    /// 消灯の命令を回線へ書いた。
    public private(set) var offWasWritten = false
    /// 機器が消灯（cmd 9 の 0）を返した。
    public private(set) var offWasConfirmed = false
    private var everLit = false

    public init() {}

    /// FFF2 へ実際に書いたバイト。点灯は cmd 4（下）と 20（前）、消灯は cmd 5 と 21。
    public mutating func noteWritten(_ frame: Data) {
        guard frame.count >= 2, frame[frame.startIndex] == 0x55 else { return }
        switch frame[frame.startIndex + 1] {
        case 4:
            markLit(down: true)
        case 20:
            markLit(down: false)
        case 5, 21:
            mightBeOn = false
            offWasWritten = true
        default:
            break
        }
    }

    /// cmd 9 の応答。0 消灯、1 下、2 前。
    public mutating func noteStatus(_ raw: UInt8) {
        switch raw {
        case 0:
            mightBeOn = false
            offWasConfirmed = true
        case 1:
            markLit(down: true)
        case 2:
            markLit(down: false)
        default:
            break
        }
    }

    /// 画面に出す状態。手順が消灯でも、消灯を書いておらず確かめてもいなければ消灯にしない。
    public func shownLamp(plan: ViDocCommandPlan.Lamp) -> ViDocCommandPlan.Lamp {
        if plan == .ranging { return .ranging }
        guard mightBeOn else {
            if plan != .off { return plan }
            if !everLit || offWasWritten || offWasConfirmed { return .off }
            return beamIsDown ? .lower : .front
        }
        if plan == .lower || plan == .front { return plan }
        return beamIsDown ? .lower : .front
    }

    private mutating func markLit(down: Bool) {
        mightBeOn = true
        beamIsDown = down
        everLit = true
        offWasWritten = false
        offWasConfirmed = false
    }
}

import Foundation

/// 観測の拍子。FIX のあいだは 1 秒ごとに「ピッ」、必要な秒数が満ちたら「ポーン」。
/// 数えている途中で FIX が切れたら「切れた」を一度だけ返し、次の FIX から数え直す。
public enum ObservationBeatEvent: Equatable, Sendable {
    /// FIX で数えている途中。second は FIX が続いた秒数（0 始まり）。
    case tick(second: Int)
    /// 必要な秒数に達した。もう記録してよい。
    case done
    /// 数えている途中で FIX が切れた。
    case lost
}

public struct ObservationBeat: Equatable, Sendable {
    public var requiredSeconds: TimeInterval
    public private(set) var lastTick: Int?
    public private(set) var finished = false

    public init(requiredSeconds: TimeInterval) {
        self.requiredSeconds = requiredSeconds
    }

    /// 測位が来るたびに呼ぶ。fixSeconds は今の FIX が続いた秒数（FIX でなければ nil）。
    public mutating func update(fix: Bool, fixSeconds: TimeInterval?) -> ObservationBeatEvent? {
        guard fix, let seconds = fixSeconds, seconds >= 0 else {
            let wasCounting = lastTick != nil && !finished
            reset()
            return wasCounting ? .lost : nil
        }
        if finished { return nil }
        if seconds >= requiredSeconds {
            finished = true
            return .done
        }
        let second = Int(seconds.rounded(.down))
        if let lastTick, second <= lastTick { return nil }
        lastTick = second
        return .tick(second: second)
    }

    public mutating func reset() {
        lastTick = nil
        finished = false
    }
}

import Foundation

// iPad 司令塔の画面の「中身」（Store）が使う時計。試験では手で進める時計に差し替える。

/// 今の時刻と、待つこと。画面の Store はこれだけを通して時間を見る（Date() を直に呼ばない）。
public protocol AdvanceClock: Sendable {
    func now() -> Date
    func sleep(seconds: TimeInterval) async throws
}

/// 本物の時計。
public struct SystemClock: AdvanceClock {
    public init() {}
    public func now() -> Date { Date() }
    public func sleep(seconds: TimeInterval) async throws { try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000)) }
}

/// ボードの取り込みの段取り。1秒ごとに呼ばれ、3秒たっていればボードを取る、そうでなければ灰色だけ進める。
/// 取れなかった時も「取りに行った時刻」で数える（失敗のたびに毎秒叩かない）。
public struct PollSchedule: Sendable, Equatable {
    public static let boardInterval: TimeInterval = 3
    public static let grayInterval: TimeInterval = 1
    public enum Action: Equatable, Sendable { case fetchBoard, advanceGray }
    public private(set) var lastBoardAttempt: Date?
    public init() {}
    public mutating func next(now: Date) -> Action {
        if let l = lastBoardAttempt, now >= l, now.timeIntervalSince(l) < Self.boardInterval { return .advanceGray }
        lastBoardAttempt = now
        return .fetchBoard
    }
    /// 画面の操作（承認・割り振りの保存など）の後に、次の1秒で取り直させる。
    public mutating func fetchSoon() { lastBoardAttempt = nil }
}

/// 秒を「9:59」の形に（参加 QR・ログイン QR の残り時間）。
public enum Countdown {
    public static func text(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

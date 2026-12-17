import Foundation

/// 最後に見たサーバー時刻と、そのときの単調時計。
/// 壁時計が戻っても機能は止めない。次のオンライン同期で権利票を取り直す印だけ付ける。
public struct ServerClockCheckpoint: Equatable, Sendable {
    public var lastServerTime: Date
    public var wallClock: Date
    public var monotonicUptime: TimeInterval

    public init(lastServerTime: Date, wallClock: Date, monotonicUptime: TimeInterval) {
        self.lastServerTime = lastServerTime
        self.wallClock = wallClock
        self.monotonicUptime = monotonicUptime
    }

    public func encode() throws -> Data {
        try JSONEncoder().encode(Stored(self))
    }

    public static func decode(_ data: Data) throws -> ServerClockCheckpoint {
        try JSONDecoder().decode(Stored.self, from: data).checkpoint
    }

    private struct Stored: Codable {
        var lastServerTime: Int64
        var wallClock: Int64
        var monotonicUptime: TimeInterval

        init(_ checkpoint: ServerClockCheckpoint) {
            lastServerTime = UnixTime.seconds(checkpoint.lastServerTime)
            wallClock = UnixTime.seconds(checkpoint.wallClock)
            monotonicUptime = checkpoint.monotonicUptime
        }

        var checkpoint: ServerClockCheckpoint {
            ServerClockCheckpoint(
                lastServerTime: UnixTime.date(lastServerTime),
                wallClock: UnixTime.date(wallClock),
                monotonicUptime: monotonicUptime
            )
        }
    }
}

public protocol ServerClockStoring: AnyObject {
    func loadCheckpoint() -> ServerClockCheckpoint?
    func saveCheckpoint(_ checkpoint: ServerClockCheckpoint)
}

public final class MemoryServerClockStore: ServerClockStoring {
    public var checkpoint: ServerClockCheckpoint?

    public init(checkpoint: ServerClockCheckpoint? = nil) {
        self.checkpoint = checkpoint
    }

    public func loadCheckpoint() -> ServerClockCheckpoint? {
        checkpoint
    }

    public func saveCheckpoint(_ checkpoint: ServerClockCheckpoint) {
        self.checkpoint = checkpoint
    }
}

public enum ServerClockAssessment: Equatable, Sendable {
    case consistent
    case refreshRequired
}

public enum ServerClockGuard {
    /// これより小さいずれは、時計の戻しとは見ない。
    public static let tolerance: TimeInterval = 30

    public static func assess(
        previous: ServerClockCheckpoint?,
        now: Date,
        uptime: TimeInterval
    ) -> ServerClockAssessment {
        guard let previous else { return .consistent }
        if now.addingTimeInterval(tolerance) < previous.lastServerTime {
            return .refreshRequired
        }
        // 起動し直すと単調時計は戻る。そのときはサーバー時刻の水位だけを見る。
        if uptime + 0.5 < previous.monotonicUptime {
            return .consistent
        }
        let elapsed = uptime - previous.monotonicUptime
        let expected = previous.wallClock.addingTimeInterval(elapsed)
        if now.addingTimeInterval(tolerance) < expected {
            return .refreshRequired
        }
        return .consistent
    }
}

enum UnixTime {
    static func seconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.towardZero))
    }

    static func date(_ seconds: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}

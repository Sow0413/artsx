import Foundation

/// R10 を選んだ時に、つないだ相手の機器情報（180A の製造者 2A29・型番 2A24）を先に読む。読むだけで、何も書かない。ViDoc では使わない。
/// 別の機種と分かった時だけ refuse。180A が無い・読めない・遅い時は、制限時間で待つのをやめて判定する。
public final class R10IdentityGate {
    public enum Field: Equatable, Sendable { case maker, model }

    public enum Outcome: Equatable, Sendable {
        case proceed
        case refuse(String)
        case unreadable
    }

    private let later: (TimeInterval, @escaping () -> Void) -> Void
    private let read: (Field) -> Bool
    private let proceed: () -> Void
    private let refuse: (String) -> Void

    private var values: [Field: String] = [:]
    private var waiting: Field?
    private var done = false

    public init(
        later: @escaping (TimeInterval, @escaping () -> Void) -> Void,
        read: @escaping (Field) -> Bool,
        proceed: @escaping () -> Void,
        refuse: @escaping (String) -> Void
    ) {
        self.later = later
        self.read = read
        self.proceed = proceed
        self.refuse = refuse
    }

    public func start() {
        later(Self.limitSeconds) { [weak self] in self?.expire() }
        ask(.maker)
    }

    public func got(_ field: Field, _ value: String?) {
        guard !done, field == waiting else { return }
        if let trimmed = value?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")), !trimmed.isEmpty {
            values[field] = trimmed
        }
        if field == .maker { ask(.model) } else { finish() }
    }

    private func expire() {
        guard !done else { return }
        finish()
    }

    private func ask(_ field: Field) {
        waiting = field
        if read(field) { return }
        if field == .maker { ask(.model) } else { finish() }
    }

    private func finish() {
        done = true
        waiting = nil
        switch Self.notR10(maker: values[.maker], model: values[.model]) {
        case nil: proceed()
        case Self.unreadable: refuse(Self.unreadable)
        case let name?: refuse(name)
        }
    }

    public static let limitSeconds: TimeInterval = 1
    /// R10 と確かめられなかっただけで、別の機種と分かったのではない。締め出さず、つなぎ直す。
    public static let unreadable = "機器情報が読めません"

    private static func made(_ maker: String?) -> Bool { maker?.caseInsensitiveCompare("Pairlink") == .orderedSame }
    private static func dragon(_ model: String?) -> Bool { model?.lowercased().hasPrefix("dragon-") == true }

    /// R10 を選んだ時。読めて別の機種と分かれば、その名前。R10 と確かめられない相手へは、補正も送らない。
    public static func notR10(maker: String?, model: String?) -> String? {
        if maker != nil && !made(maker) || model != nil && !dragon(model) {
            return [maker, model].compactMap { $0 }.joined(separator: " ")
        }
        if made(maker) { return nil }
        return unreadable
    }
}

/// R10 のつなぎ直し。前の線を閉じてすぐだと、古い線へ乗り直して切れることがあるので間を空ける。
public struct R10ReconnectGap: Equatable, Sendable {
    public static let gapSeconds: TimeInterval = 0.7
    public static let limitSeconds: TimeInterval = 8

    public var closedAt: TimeInterval?
    public var failures: Int

    public init(closedAt: TimeInterval? = nil, failures: Int = 0) {
        self.closedAt = closedAt
        self.failures = failures
    }

    public func delay(at now: TimeInterval) -> TimeInterval {
        guard let closedAt else { return 0 }
        let passed = now - closedAt
        let gap = min(Self.gapSeconds * pow(2, Double(min(failures, 10))), Self.limitSeconds)
        if passed < 0 || passed >= gap { return 0 }
        return gap - passed
    }

    public mutating func closed(at now: TimeInterval, notified: Bool) {
        closedAt = now
        failures = notified ? 0 : failures + 1
    }
}

/// R10 へ書いてよい物。補正（RTCM3）だけ。命令は1つも無い。
public enum R10WritePolicy {
    public static func permits(_ bytes: Data) -> Bool {
        !bytes.isEmpty && bytes[bytes.startIndex] == 0xD3
    }
}

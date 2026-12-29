// 未組み立て・未確認：P510（Linux）には SwiftUI が無いので、このファイルは一度も組み立てていない。
// 中身（状態と操作）は ArtsAdvance の Store にあり、Linux で試験済み。ここは包むだけ。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

/// Store の onChange を SwiftUI の再描画につなぐ。
@MainActor
public final class AdvanceViewModel: ObservableObject {
    public let store: AdvanceStore
    private var loop: Task<Void, Never>?
    public init(store: AdvanceStore) {
        self.store = store
        store.onChange = { [weak self] in self?.objectWillChange.send() }
    }
    /// 画面が出ている間だけ回す（3秒ごとのボード・1秒ごとの灰色）。
    public func start() { guard loop == nil else { return }; loop = Task { [store] in await store.run() } }
    public func stop() { loop?.cancel(); loop = nil }
    /// `body` の先頭で呼ぶ。読まないと SwiftUI が objectWillChange を購読しない。
    public func track() { _ = store.boardFetches }
}

/// BoardTone → 色。灰色は解より優先。
extension BoardTone {
    var color: Color {
        switch self {
        case .fix: return .green
        case .float: return .yellow
        case .standalone: return .red
        case .other: return Color(red: 0.45, green: 0.55, blue: 0.65)
        case .gray: return .gray
        }
    }
}

enum RoverPalette {
    static let colors: [Color] = [
        Color(red: 0.45, green: 0.78, blue: 1),
        Color(red: 1, green: 0.72, blue: 0.28),
        Color(red: 0.82, green: 0.66, blue: 1),
        Color(red: 1, green: 0.62, blue: 0.78),
        Color(red: 0.40, green: 0.90, blue: 0.82),
        Color(red: 0.93, green: 0.74, blue: 0.48),
        Color(red: 0.70, green: 0.74, blue: 1),
        Color(red: 0.62, green: 0.95, blue: 0.72),
        Color(red: 0.45, green: 0.92, blue: 0.98),
        Color(red: 1, green: 0.55, blue: 0.55),
        Color(red: 0.82, green: 0.84, blue: 0.88),
    ]
    static func color(_ i: Int?) -> Color { i.map { colors[min($0, colors.count - 1)] } ?? CommandTowerTheme.secondary }
}
#endif

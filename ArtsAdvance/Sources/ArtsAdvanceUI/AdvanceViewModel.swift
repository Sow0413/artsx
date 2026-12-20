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
    static let colors: [Color] = [.blue, .orange, .purple, .pink, .teal, .brown, .indigo, .mint, .cyan, .red, .gray]
    static func color(_ i: Int?) -> Color { i.map { colors[min($0, colors.count - 1)] } ?? .secondary }
}
#endif

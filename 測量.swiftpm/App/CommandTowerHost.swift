#if canImport(SwiftUI) && canImport(ArtsAdvance) && canImport(ArtsAdvanceUI)
import SwiftUI
import ArtsAdvance
import ArtsAdvanceUI

/// 合成の現場が開いてから3段の画面を出す。現場アプリへ戻れる。
struct CommandTowerHost: View {
    var onLeave: () -> Void
    @State private var ready = false
    @State private var failure: String?

    var body: some View {
        Group {
            if ready {
                AdvanceRootView(store: CommandTowerPreview.store, onLeave: onLeave)
            } else {
                ZStack {
                    Color(red: 0.80, green: 0.86, blue: 0.78).ignoresSafeArea()
                    VStack(spacing: 8) {
                        ProgressView()
                        Text(failure ?? "合成の現場を開いています")
                            .font(.footnote)
                    }
                }
                .accessibilityIdentifier(failure == nil ? "advance-loading" : "advance-failed")
            }
        }
        .task {
            await CommandTowerPreview.bootstrap()
            if CommandTowerPreview.store.board == nil {
                failure = CommandTowerPreview.store.boardError ?? "ボードがありません"
            } else {
                ready = true
                if ProcessInfo.processInfo.arguments.contains("-snapshotCreatePreview") {
                    CommandTowerPreview.store.createSnapshot()
                }
            }
        }
    }
}
#endif

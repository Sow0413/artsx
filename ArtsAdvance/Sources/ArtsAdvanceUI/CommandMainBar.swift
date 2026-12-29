// 中央下の主要ボタン。今ある入口だけを横一列に置く。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

struct CommandMainBar: View {
    let store: AdvanceStore
    var showsViewingToggle: Bool
    var viewingOpen: Bool
    var onToggleViewing: () -> Void
    var onLeave: (() -> Void)?
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let onLeave {
                    Button("現場", action: onLeave)
                        .font(.footnote.weight(.heavy))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityIdentifier("command-leave-field")
                        .accessibilityLabel("現場の画面へ戻る")
                }
                if showsViewingToggle {
                    CommandButton(title: viewingOpen ? "見るを閉じる" : "見る", identifier: "tower-open-viewing", action: onToggleViewing)
                }
                CommandButton(title: "データ", identifier: "devices-overview") { store.show(.devices) }
                CommandButton(title: "写し", identifier: "snapshot-open") { store.show(.snapshot) }
                CommandButton(title: "基準点", identifier: "control-points") { store.show(.controlPoints) }
                CommandButton(title: "参加 QR", identifier: "join-qr") { store.show(.joinQR) }
                CommandButton(title: "採否 \(store.reviewBadge)", identifier: "review-queue") { store.show(.reviewQueue) }
                if store.capabilities.conflicts {
                    CommandButton(title: "差異 \(store.conflicts.openCount)", identifier: "conflict-open") { store.show(.conflicts) }
                }
                CommandButton(title: "測量士", identifier: "surveyor-login") { store.show(.surveyorLogin) }
                CommandButton(title: "現場を閉じる", role: .destructive, identifier: "close-site") { store.show(.closeSite) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-main-bar")
    }
}
#endif

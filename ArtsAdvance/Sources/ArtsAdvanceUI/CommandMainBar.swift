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
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let onLeave {
                        Button("現場", action: onLeave)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(CommandTowerTheme.leave)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(CommandTowerTheme.panelSolid, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(CommandTowerTheme.leave.opacity(0.8), lineWidth: 1)
                            )
                            .accessibilityIdentifier("command-leave-field")
                            .accessibilityLabel("現場の画面へ戻る")
                    }
                    if showsViewingToggle {
                        mainButton(viewingOpen ? "見るを閉じる" : "見る", identifier: "tower-open-viewing", action: onToggleViewing)
                    }
                    mainButton("データ", identifier: "devices-overview") { store.show(.devices) }
                    mainButton("写し", identifier: "snapshot-open") { store.show(.snapshot) }
                    mainButton("基準点", identifier: "control-points") { store.show(.controlPoints) }
                    mainButton("参加 QR", identifier: "join-qr") { store.show(.joinQR) }
                    mainButton("採否 \(store.reviewBadge)", identifier: "review-queue") { store.show(.reviewQueue) }
                    if store.capabilities.conflicts {
                        mainButton("差異 \(store.conflicts.openCount)", identifier: "conflict-open") { store.show(.conflicts) }
                    }
                    mainButton("測量士", identifier: "surveyor-login") { store.show(.surveyorLogin) }
                    mainButton("現場を閉じる", identifier: "close-site", destructive: true) { store.show(.closeSite) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minWidth: geo.size.width, alignment: .center)
            }
        }
        .frame(height: 52)
        .background(CommandTowerTheme.panel, in: Capsule())
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-main-bar")
    }

    private func mainButton(_ title: String, identifier: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(destructive ? CommandTowerTheme.danger : CommandTowerTheme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(CommandTowerTheme.panelSolid, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(destructive ? CommandTowerTheme.danger.opacity(0.85) : CommandTowerTheme.line, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}
#endif

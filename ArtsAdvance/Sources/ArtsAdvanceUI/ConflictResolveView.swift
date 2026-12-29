#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

/// 差異の一覧。両方の値・端末・時刻を並べ、人が選んで理由を入れて解決する。
struct ConflictResolveView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        let conflicts = store.conflicts
        VStack(alignment: .leading, spacing: 8) {
            Text("差異")
                .font(.headline)
            if conflicts.items.isEmpty {
                Text("開いている差異はありません")
                    .font(.caption)
                    .accessibilityIdentifier("conflict-empty")
            }
            ForEach(conflicts.items) { item in
                Button {
                    conflicts.select(item.cid)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name.isEmpty ? item.pointID : item.name)
                            .font(.subheadline.weight(.semibold))
                        Text(ConflictCopy.kindLabel(item.kind))
                            .font(.caption)
                            .foregroundStyle(CommandTowerTheme.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("conflict-row-\(item.cid)")
            }
            if let item = conflicts.selected {
                VStack(alignment: .leading, spacing: 4) {
                    Text("サーバー側")
                        .font(.caption.weight(.semibold))
                    Text(item.serverText)
                        .accessibilityIdentifier("conflict-server-value")
                    Text("端末 \(store.conflictDeviceName(item.serverBy))")
                        .font(.caption)
                        .foregroundStyle(CommandTowerTheme.ink)
                        .accessibilityIdentifier("conflict-server-by")
                    Text("届いた側")
                        .font(.caption.weight(.semibold))
                    Text(item.incomingText)
                        .accessibilityIdentifier("conflict-incoming-value")
                    Text("端末 \(store.conflictDeviceName(item.incomingBy))")
                        .font(.caption)
                        .foregroundStyle(CommandTowerTheme.ink)
                        .accessibilityIdentifier("conflict-incoming-by")
                    Text(ConflictCopy.timeLabel(item.openedAt))
                        .font(.caption)
                        .foregroundStyle(CommandTowerTheme.ink)
                        .accessibilityIdentifier("conflict-opened-at")
                    TextField("", text: Binding(get: { conflicts.reasonDraft }, set: { conflicts.reasonDraft = $0 }), prompt: commandPrompt("理由"))
                        .commandFieldChrome()
                        .accessibilityIdentifier("conflict-reason")
                        .accessibilityLabel("理由")
                    CommandButton(title: "サーバーの値を使う", identifier: "conflict-choice-pc") {
                        Task { await conflicts.resolve(choice: "pc") }
                    }
                    CommandButton(title: "届いた値を使う", identifier: "conflict-choice-ipad") {
                        Task { await conflicts.resolve(choice: "ipad") }
                    }
                    TextField("", text: Binding(get: { conflicts.manualN }, set: { conflicts.manualN = $0 }), prompt: commandPrompt("手入力 N"))
                        .commandFieldChrome()
                        .accessibilityIdentifier("conflict-manual-n")
                        .accessibilityLabel("手入力 N")
                    TextField("", text: Binding(get: { conflicts.manualE }, set: { conflicts.manualE = $0 }), prompt: commandPrompt("手入力 E"))
                        .commandFieldChrome()
                        .accessibilityIdentifier("conflict-manual-e")
                        .accessibilityLabel("手入力 E")
                    CommandButton(title: "手入力の値を使う", identifier: "conflict-choice-manual") {
                        Task { await conflicts.resolve(choice: "manual") }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("conflict-detail")
            }
            if let m = conflicts.message {
                Text(m).font(.caption).foregroundStyle(CommandTowerTheme.danger)
                    .accessibilityIdentifier("conflict-message")
            }
        }
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conflict-panel")
        .task { await conflicts.refresh() }
    }
}
#endif

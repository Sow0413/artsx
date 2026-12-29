// 右の操作。作図、承認、割り振り、採否。後から新点観測を差し込む枠を残す。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

struct OperationsPanel: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 8) {
            TowerSketchPad(store: store)
            RequestsSection(store: store)
                .padding(.horizontal, 8)
            assignmentBlock
            DetailView(store: store)
            observeSlot
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-operations")
    }

    private var assignmentBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("割り振り")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            CommandButton(title: "残りを均等に割る", identifier: "assign-split") { store.splitRemaining() }
            CommandButton(title: "割り振りを保存", identifier: "assign-save", isDisabled: !store.assignment.isDirty || store.assignment.saving) {
                Task { await store.saveAssignment() }
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-assignment-ops")
    }

    /// 後から新点観測の操作を入れる枠。今は入口ボタンを置かない。
    private var observeSlot: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("観測")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-ops-slot")
    }
}
#endif

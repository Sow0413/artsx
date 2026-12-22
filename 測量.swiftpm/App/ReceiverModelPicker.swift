import SwiftUI
import SurveyCore

#if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
/// RTK 画面の1行。押すと機種の一覧へ進む。
struct ReceiverModelRow: View {
    @ObservedObject var session: RTKPositionSession

    var body: some View {
        NavigationLink {
            ReceiverModelPicker(session: session)
        } label: {
            LabeledContent("受信機", value: session.receiverModel.name)
                .font(SurveyType(16, .heavy))
        }
        .accessibilityIdentifier("receiver-model")
    }
}

/// 上につなげる機種、下に接続が準備中の機種。準備中は選べない。
struct ReceiverModelPicker: View {
    @ObservedObject var session: RTKPositionSession
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var pending: ReceiverModel?

    var body: some View {
        let found = ReceiverCatalog.search(query)
        let ready = found.filter(\.profile.connectable)
        let waiting = found.filter { !$0.profile.connectable }
        List {
            if !ready.isEmpty {
                Section("つなげる機種") {
                    ForEach(ready) { model in
                        Button { choose(model) } label: { row(model) }
                            .accessibilityIdentifier("receiver-\(model.id)")
                    }
                }
            }
            if !waiting.isEmpty {
                Section("接続を準備中の機種") {
                    ForEach(waiting) { row($0).foregroundStyle(SurveyColor.muted) }
                }
            }
            if found.isEmpty {
                Text("見つかりません").font(SurveyType(16, .heavy))
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "メーカー・機種名")
        .navigationTitle("受信機を選ぶ")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "接続を切って機種を替えますか",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { model in
            Button("\(model.name) に替える") { apply(model) }
            Button("やめる", role: .cancel) {}
        }
    }

    private func row(_ model: ReceiverModel) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name).font(SurveyType(17, .heavy))
                Text(([model.maker] + model.registrations).joined(separator: "　"))
                    .font(SurveyType(13, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                if model.profile.connectable {
                    Text(model.profile.note)
                        .font(SurveyType(13, .semibold))
                        .foregroundStyle(model.profile.fieldVerified ? SurveyColor.green : SurveyColor.amber)
                }
            }
            Spacer(minLength: 0)
            if model.id == session.receiverModel.id {
                Image(systemName: "checkmark").accessibilityLabel("選択中")
            }
        }
        .contentShape(Rectangle())
    }

    private func choose(_ model: ReceiverModel) {
        if session.mode == .rtk, model != session.receiverModel {
            pending = model
        } else {
            apply(model)
        }
    }

    private func apply(_ model: ReceiverModel) {
        session.selectReceiver(model)
        dismiss()
    }
}
#endif

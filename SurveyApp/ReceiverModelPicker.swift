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
        let picks = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? ReceiverMakers.picks() : []
        List {
            if !picks.isEmpty {
                Section("おすすめの受信機") {
                    ForEach(Array(picks.enumerated()), id: \.offset) { _, pick in
                        switch pick {
                        case .one(let model):
                            Button { choose(model) } label: { row(model) }
                                .accessibilityIdentifier("receiver-pick-\(model.id)")
                        case .maker(let maker):
                            DisclosureGroup {
                                ForEach(maker.ready) { model in
                                    Button { choose(model) } label: { row(model) }
                                        .accessibilityIdentifier("receiver-pick-\(model.id)")
                                }
                            } label: {
                                Text(pick.title).font(SurveyType(17, .heavy))
                            }
                            .accessibilityIdentifier("receiver-pick-\(pick.title)")
                        }
                    }
                }
            }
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
        .accessibilityIdentifier("receiver-list")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "メーカー・機種名")
        .navigationTitle("受信機を選ぶ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HelpQuestionButton(anchor: .r10)
            }
        }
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

/// 「その他（標準NMEA）」で、つなぐ機器を選ぶ。
struct NearbyReceiverSection: View {
    @ObservedObject var session: RTKPositionSession

    var body: some View {
        Section {
            ForEach(session.nearby) { device in
                Button(device.name) { session.chooseDevice(device) }
                    .font(SurveyType(17, .heavy))
            }
        } header: {
            Text("近くの機器")
        } footer: {
            Text("受信機を選んでください。一覧に出ない受信機は、iPhone と iPad では使えない Bluetooth の方式かもしれません。")
        }
        .accessibilityIdentifier("nearby-receivers")
    }
}

/// 機種ごとに違う点。できないことと分からないことも、そのまま出す。
struct ReceiverAbilitySection: View {
    @ObservedObject var session: RTKPositionSession

    var body: some View {
        let profile = session.receiverModel.profile
        Section("この受信機でできること") {
            LabeledContent("補正の送信", value: profile.correctionLine(port: session.correctionPort))
                .accessibilityIdentifier("ability-correction")
            LabeledContent("生データ", value: profile.rawLine)
                .accessibilityIdentifier("ability-raw")
            if let line = profile.antennaLine { warning(line) }
            if session.mode == .rtk, session.deviceConnected, profile.handshake == .streaming {
                if session.horizontalAccuracyMeters == nil {
                    warning("受信機から精度が届いていません。受信機の設定で NMEA の GST を出してください。届くまで FIX として記録できません。")
                }
                if session.heightKnown == false {
                    warning("受信機からジオイド高が届いていないため、楕円体高は不明です。")
                }
            }
        }
        .font(SurveyType(15, .heavy))
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(SurveyType(14, .semibold))
            .foregroundStyle(SurveyColor.amber)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif

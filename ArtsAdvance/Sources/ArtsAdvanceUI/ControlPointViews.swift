#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

/// 基準点の一覧。種別・等級・検証・補正を出す。
struct ControlPointListView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        List {
            CommandButton(title: "写し", identifier: "snapshot-open") { store.show(.snapshot) }
            if let summary = store.controls.activeCorrectionSummary(now: store.clock.now()) {
                Text(summary).font(.caption).foregroundStyle(CommandTowerTheme.secondary)
                    .accessibilityIdentifier("control-correction-summary")
            }
            if store.controls.activeCorrection != nil {
                Toggle("補正を表示位置に掛ける", isOn: Binding(
                    get: { store.controls.applyCorrectionToDisplay },
                    set: { store.setApplyControlCorrection($0) }
                ))
                .font(.footnote)
                .accessibilityIdentifier("control-correction-apply")
            }
            if let notice = store.controls.notice {
                Text(notice).font(.caption).foregroundStyle(CommandTowerTheme.warn)
            }
            if let notice = store.projectionNotice {
                Text(notice).font(.caption).foregroundStyle(CommandTowerTheme.warn)
            }
            if store.controlRows.isEmpty {
                Text("基準点がありません").font(.subheadline).foregroundStyle(CommandTowerTheme.secondary)
            }
            ForEach(store.controlRows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).font(.subheadline.weight(.semibold))
                    Text("\(row.kind) · \(row.gradeText) · \(row.heightKindText)")
                        .font(.caption2).foregroundStyle(CommandTowerTheme.secondary)
                    Text(row.verificationText).font(.caption2)
                    Text(row.correctionText).font(.caption2).foregroundStyle(CommandTowerTheme.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { store.selectControlPoint(row.id) }
                .accessibilityIdentifier("control-row-\(row.id)")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("基準点")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-points-list")
    }
}

/// 基準点1点の詳しい所。
struct ControlPointDetailView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        Group {
            if let point = store.controls.selected,
               let row = store.controlRows.first(where: { $0.id == point.id }) {
                Form {
                    LabeledContent("名前", value: row.name)
                    LabeledContent("種別", value: row.kind)
                    LabeledContent("等級", value: row.gradeText)
                    LabeledContent("高さ", value: row.heightKindText)
                    LabeledContent("緯度", value: String(format: "%.8f", row.latitude))
                    LabeledContent("経度", value: String(format: "%.8f", row.longitude))
                    LabeledContent("X（北）", value: row.northing.map { String(format: "%.3f", $0) } ?? "系が決まらない")
                    LabeledContent("Y（東）", value: row.easting.map { String(format: "%.3f", $0) } ?? "系が決まらない")
                    LabeledContent("検証", value: row.verificationText)
                    if let samples = row.sampleCountText {
                        LabeledContent("標本", value: samples)
                    }
                    if let optimism = row.optimismText {
                        Text(optimism).font(.caption).foregroundStyle(CommandTowerTheme.secondary)
                    }
                    if let vertical = row.verticalNoteText {
                        Text(vertical).font(.caption).foregroundStyle(CommandTowerTheme.secondary)
                    }
                    LabeledContent("補正", value: row.correctionText)
                    if !point.sourceNote.isEmpty {
                        Text(point.sourceNote).font(.caption2).foregroundStyle(CommandTowerTheme.secondary)
                    }
                    CommandButton(title: "基準点の一覧", identifier: "control-points-back") { store.show(.controlPoints) }
                }
                .navigationTitle(row.name)
                .accessibilityIdentifier("control-point-detail")
            } else {
                Text("基準点を選んでください")
            }
        }
    }
}
#endif

#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

/// 複数端末の接続状況一覧。子機ごとに解・補正・電池と担当の測点を出す。
struct DeviceOverviewView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        let overview = store.deviceOverview
        List {
            if let dirty = overview.dirtyText {
                Text(dirty).font(.caption).foregroundStyle(CommandTowerTheme.warn)
                    .accessibilityIdentifier("devices-dirty")
            }
            if let behind = overview.behindText {
                Text(behind).font(.caption).foregroundStyle(CommandTowerTheme.warn)
                    .accessibilityIdentifier("devices-behind")
            }
            CommandButton(title: "写し", identifier: "snapshot-open") { store.show(.snapshot) }
            Text(overview.summaryText).font(.caption).foregroundStyle(CommandTowerTheme.secondary)
            Picker("絞り込み", selection: Binding(
                get: { store.deviceOverviewFilter },
                set: { store.deviceOverviewFilter = $0 }
            )) {
                ForEach(DeviceOverviewFilter.allCases, id: \.self) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("devices-filter")
            if let empty = overview.emptyText {
                Text(empty).font(.subheadline).foregroundStyle(CommandTowerTheme.secondary)
            }
            ForEach(overview.visibleRows) { row in
                DeviceOverviewRowView(row: row, store: store)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("接続状況")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("devices-overview-list")
    }
}

struct DeviceOverviewRowView: View {
    let row: DeviceAssignmentRow
    let store: AdvanceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 4) {
                Text(row.title)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                if row.kind == .rover {
                    Text(row.solutionText)
                        .font(.caption2.weight(.bold))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(row.tone.color.opacity(0.28), in: Capsule())
                    if let h = row.healthText {
                        Text(h).font(.caption2).foregroundStyle(CommandTowerTheme.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { openRow() }
            if row.kind == .rover {
                Text(row.deviceID ?? "—").font(.caption2).foregroundStyle(CommandTowerTheme.secondary).lineLimit(1)
                Text(row.correctionText).font(.caption2).lineLimit(1)
                Text(row.progressText).font(.caption2).lineLimit(1)
                if let s = row.silentText { Text(s).font(.caption2).foregroundStyle(CommandTowerTheme.secondary).lineLimit(1) }
                if let b = row.batteryText { Text(b).font(.caption2).foregroundStyle(CommandTowerTheme.secondary).lineLimit(1) }
                if let idle = row.idleText { Text(idle).font(.caption2).foregroundStyle(CommandTowerTheme.secondary) }
                if let m = row.mismatchText { Text(m).font(.caption2).foregroundStyle(CommandTowerTheme.warn) }
            } else {
                Text(row.progressText).font(.caption2).lineLimit(1)
            }
            if !row.points.isEmpty {
                FlexiblePointMarks(points: row.points) { name in store.selectPoint(name) }
            }
        }
        .opacity(row.kind == .rover && row.tone == .gray ? 0.6 : 1)
        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(rowIdentifier)
    }

    private var rowIdentifier: String {
        switch row.kind {
        case .rover: return "device-row-\(row.roverNo ?? "")"
        case .unassigned: return "device-row-unassigned"
        case .orphaned: return "device-row-orphaned"
        }
    }

    private func openRow() {
        if let no = row.roverNo { store.selectRover(no) }
    }
}

/// 担当点を折り返して並べる。点が無くても行の高さは増やしすぎない。
struct FlexiblePointMarks: View {
    let points: [DeviceAssignedPoint]
    var onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(points) { p in
                Button {
                    onSelect(p.name)
                } label: {
                    HStack(spacing: 4) {
                        Text(p.mark).font(.caption)
                        Text(p.name).font(.caption)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("device-point-\(p.name)")
            }
        }
    }
}
#endif

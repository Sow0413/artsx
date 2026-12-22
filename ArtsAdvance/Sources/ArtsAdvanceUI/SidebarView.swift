// 左：現場の頭・申請・子機・点。幅が細いので見出しは抑え、ボタンは RTK ボタンと同じ大きさ。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

struct SidebarView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        List {
            SiteHeaderSection(header: store.header)
            RequestsSection(store: store)
            Section("子機") {
                // 11インチ横では縦に積むと灰色の子機（受信なし）が下のボタンの下へ隠れる。
                HStack(spacing: 6) {
                    CommandButton(title: "接続状況", identifier: "devices-overview-sidebar") { store.show(.devices) }
                    CommandButton(title: "基準点", identifier: "control-points-sidebar") { store.show(.controlPoints) }
                }
                ForEach(store.roverRows) { row in
                    RoverRowView(row: row)
                        .contentShape(Rectangle())
                        .onTapGesture { store.selectRover(row.roverNo) }
                }
            }
            PointListSection(store: store)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { BottomButtons(store: store) }
        .navigationTitle(store.header.siteNo.map { "現場 \($0)" } ?? "司令塔")
        .commandInlineNavigationTitle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("advance-sidebar")
    }
}

struct SiteHeaderSection: View {
    let header: SiteHeaderModel
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(header.siteNo.map { "現場 \($0)" } ?? "現場なし")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let crs = header.crs { Text(crs).font(.caption).foregroundStyle(.secondary) }
                Text(header.summaryText).font(.subheadline)
                if let g = header.grayText { Text(g).font(.caption).foregroundStyle(.secondary) }
                if let c = header.connectionText { Text(c).font(.caption2).foregroundStyle(.red) }
            }
            .padding(.vertical, 2)
        }
    }
}

struct RequestsSection: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        let r = store.requests
        Section("申請 (\(r.requests.count))") {
            ForEach(r.requests) { q in
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.deviceName ?? q.deviceID).font(.subheadline)
                    Text(q.at ?? "").font(.caption2).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { requestActions(r, q) }
                        VStack(alignment: .leading, spacing: 6) { requestActions(r, q) }
                    }
                }
            }
            if let t = r.approveBlockedText { Text(t).font(.caption2).foregroundStyle(.orange) }
            if let m = r.message { Text(m).font(.caption2).foregroundStyle(.red) }
        }
        .task { await r.refresh() }
    }

    @ViewBuilder private func requestActions(_ r: RequestsStore, _ q: JoinRequest) -> some View {
        Menu {
            ForEach((1...10).map { String(format: "R%02d", $0) }, id: \.self) { no in
                Button(no) { try? r.choose(no, for: q.rid) }
            }
        } label: {
            Text(r.roverNo(for: q.rid) ?? "—").rtkControlChrome()
        }
        .buttonStyle(.plain)
        CommandButton(title: "承認", isDisabled: r.isFull || r.busy) { Task { await store.approve(q.rid) } }
        CommandButton(title: "却下", role: .destructive, isDisabled: r.busy) { Task { await r.deny(q.rid) } }
    }
}

struct RoverRowView: View {
    let row: RoverRowModel
    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Text(row.roverNo)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: true)
            Text(row.solutionText)
                .font(.caption2.weight(.bold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(row.tone.color.opacity(0.28), in: Capsule())
            VStack(alignment: .leading, spacing: 0) {
                Text(row.correctionText).font(.caption2).lineLimit(1)
                Text(row.progressText).font(.caption2).lineLimit(1)
                if let s = row.silentText { Text(s).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                if let b = row.batteryText { Text(b).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .opacity(row.tone == .gray ? 0.6 : 1)
        .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
        .listRowBackground(row.isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
    }
}

struct PointListSection: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel
    @State private var query = ""
    @State private var filter = 0

    var body: some View {
        let _ = vm.track()
        let p = store.points
        Section("点（\(p.countText)）") {
            TextField("点名", text: $query)
                .commandPointQuery()
                .autocorrectionDisabled()
                .font(.footnote)
                .onChangeCompat(of: query) { p.query = $0 }
            Picker("絞り込み", selection: $filter) {
                Text("全部").tag(0)
                Text("残り").tag(1)
                Text("済み").tag(2)
            }
            .pickerStyle(.segmented)
            .onChangeCompat(of: filter) { p.filter = [.all, .remaining, .done][$0] }
            ForEach(p.rows) { r in
                HStack(spacing: 4) {
                    Text(r.isDone ? "●" : "◇").font(.caption)
                    Text(r.point.name).font(.subheadline)
                    Spacer(minLength: 0)
                    if let rv = store.assignment.rover(of: r.point.name) {
                        Text(rv)
                            .font(.caption2)
                            .foregroundStyle(RoverPalette.color(MapMarks.colorIndex(rv)))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { store.selectPoint(r.point.name) }
            }
        }
    }
}

struct BottomButtons: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        // 細い左欄では1列に積むと高さが足りず、灰色の子機の「受信なし」が隠れる。短いボタンは横に並べる。
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                CommandButton(title: "参加 QR") { store.show(.joinQR) }
                CommandButton(title: "接続状況") { store.show(.devices) }
            }
            HStack(spacing: 6) {
                CommandButton(title: "基準点") { store.show(.controlPoints) }
                CommandButton(title: "採否 \(store.reviewBadge)") { store.show(.reviewQueue) }
            }
            CommandButton(title: "残りを均等に割る") { store.splitRemaining() }
            CommandButton(title: "割り振りを保存", isDisabled: !store.assignment.isDirty || store.assignment.saving) {
                Task { await store.saveAssignment() }
            }
            CommandButton(title: "現場を閉じる", role: .destructive) { store.show(.closeSite) }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
    }
}
#endif

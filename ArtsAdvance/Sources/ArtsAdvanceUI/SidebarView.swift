// 左：現場の頭・申請・子機・点。幅が細いので見出しは抑え、ボタンは RTK ボタンと同じ大きさ。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

struct SidebarView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        // 11インチ横では List 全体が長く、初期表示で子機 R02〜R04 が下のボタンの下へ隠れる。
        // 頭・申請・子機は先に出し、点の列だけを残りの高さで送る。
        VStack(alignment: .leading, spacing: 0) {
            SiteHeaderSection(header: store.header)
                .padding(.horizontal, 8)
            RequestsSection(store: store)
                .padding(.horizontal, 8)
            RoverListSection(store: store)
                .padding(.horizontal, 8)
            PointListSection(store: store)
            BottomButtons(store: store)
        }
        .fixedSize(horizontal: false, vertical: true)
        .navigationTitle(store.header.titleText)
        .commandInlineNavigationTitle()
        .accessibilityElement(children: .contain)
    }
}

struct SiteHeaderSection: View {
    let header: SiteHeaderModel
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("現場")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(header.titleText)
                .font(.headline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("tower-site-name")
            if let crs = WorldSiteCRS.name(header.crs) ?? header.crs {
                Text("座標系 \(crs)").font(.caption).foregroundStyle(.secondary)
            }
            Text("進み").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(header.summaryText).font(.subheadline).lineLimit(2)
            if let g = header.grayText { Text(g).font(.caption).foregroundStyle(.secondary) }
            if let c = header.connectionText { Text(c).font(.caption2).foregroundStyle(.red) }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RequestsSection: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        let r = store.requests
        VStack(alignment: .leading, spacing: 4) {
            Text("申請 (\(r.requests.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(r.requests) { q in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(q.deviceName ?? q.deviceID).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(q.at ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { requestActions(r, q) }
                        VStack(alignment: .leading, spacing: 6) { requestActions(r, q) }
                    }
                }
            }
            if let t = r.approveBlockedText { Text(t).font(.caption2).foregroundStyle(.orange) }
            if let m = r.message { Text(m).font(.caption2).foregroundStyle(.red) }
        }
        .padding(.vertical, 2)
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

struct RoverListSection: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 4) {
            Text("子機")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(store.roverRows) { row in
                RoverRowView(row: row)
                    .contentShape(Rectangle())
                    .onTapGesture { store.selectRover(row.roverNo) }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sidebar-rovers")
    }
}

struct RoverRowView: View {
    let row: RoverRowModel
    var body: some View {
        // 11インチ横の細い左欄では、1行に詰めると「1/3 点…」のように途中で切れる。
        // 幅は広げず、番号の下に補正・進み・電池を折り返して全文を出す。
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .center, spacing: 4) {
                Text(row.roverNo)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .fixedSize(horizontal: true, vertical: true)
                Text(row.solutionText)
                    .font(.caption2.weight(.bold))
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(row.tone.color.opacity(0.28), in: Capsule())
                Spacer(minLength: 0)
            }
            Text(statusLine)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
            Text(row.progressText)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
            if let s = row.silentText {
                Text(s)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rover-silent-\(row.roverNo)")
            }
        }
        .opacity(row.tone == .gray ? 0.6 : 1)
        .padding(.vertical, 1)
        .background(row.isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rover-row-\(row.roverNo)")
    }

    private var statusLine: String {
        if let b = row.batteryText { return "\(row.correctionText)  \(b)" }
        return row.correctionText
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
        VStack(alignment: .leading, spacing: 4) {
            Text("点（\(p.countText)）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            TextField("点名", text: $query)
                .commandPointQuery()
                .autocorrectionDisabled()
                .font(.footnote)
                .padding(.horizontal, 8)
                .onChangeCompat(of: query) { p.query = $0 }
            Picker("絞り込み", selection: $filter) {
                Text("全部").tag(0)
                Text("残り").tag(1)
                Text("済み").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 8)
            .onChangeCompat(of: filter) { p.filter = [.all, .remaining, .done][$0] }
            List {
                ForEach(p.rows) { r in
                    Button {
                        store.selectPoint(r.point.name)
                    } label: {
                        HStack(spacing: 4) {
                            Text(r.isDone ? "●" : "◇").font(.caption)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.point.name).font(.subheadline)
                                if let note = store.measuredNote(for: r.point.name) {
                                    Text(note)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .accessibilityIdentifier("measured-label-\(r.point.name)")
                                }
                            }
                            Spacer(minLength: 0)
                            if let rv = store.assignment.rover(of: r.point.name) {
                                Text(rv)
                                    .font(.caption2)
                                    .foregroundStyle(RoverPalette.color(MapMarks.colorIndex(rv)))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("point-row-\(r.point.name)")
                    .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 22)
            .frame(height: 96)
        }
    }
}

struct BottomButtons: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 4) {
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
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
    }
}
#endif

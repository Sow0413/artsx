// 未組み立て・未確認（SwiftUI が無い P510 では組めない）。設計書 §5。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance
#if canImport(CoreImage.CIFilterBuiltins)
import CoreImage.CIFilterBuiltins
#endif

struct DetailView: View {
    let store: AdvanceStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 6) {
            if store.detail != .devices && store.detail != .controlPoints && store.detail != .snapshot {
                if case .controlPoint = store.detail {
                    EmptyView()
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            CommandButton(title: "接続状況", identifier: "devices-overview") { store.show(.devices) }
                            CommandButton(title: "基準点", identifier: "control-points") { store.show(.controlPoints) }
                            CommandButton(title: "写し", identifier: "snapshot-open") { store.show(.snapshot) }
                        }
                        if store.newPointObservationEnabled {
                            CommandButton(title: "新点観測", identifier: "new-point-start", prominent: store.detail == .newPoint) {
                                store.startNewPointObservation()
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                    .commandReadablePlate()
                    .padding(.horizontal, 4)
                }
            }
            Group {
                switch store.detail {
                case .reviewQueue: ReviewQueueView(store: store.review)
                case .rover(let no): RoverDetailView(store: store, roverNo: no)
                case .point: PointDetailView(store: store)
                case .joinQR: JoinQRView(store: store.joinQR)
                case .surveyorLogin: SurveyorLoginView(store: store.login)
                case .createSite: CreateSiteView(store: store.site)
                case .closeSite: CloseSiteView(store: store)
                case .devices: DeviceOverviewView(store: store)
                case .controlPoints: ControlPointListView(store: store)
                case .controlPoint: ControlPointDetailView(store: store)
                case .snapshot: SnapshotShareView(store: store)
                case .newPoint: NewPointOperationView(store: store)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .commandInlineNavigationTitle()
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
    }
}

struct RoverDetailView: View {
    let store: AdvanceStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    let roverNo: String
    var body: some View {
        let _ = vm.track()
        Group {
        if let t = store.selectedTile {
            Form {
                LabeledContent("R番号", value: t.roverNo)
                LabeledContent("端末", value: t.deviceID ?? "—")
                LabeledContent("解", value: t.solution.label)
                LabeledContent("精度", value: store.roverDisplay(roverNo)?.accuracyText ?? (t.horizontalAccuracyMeters.map { String(format: "%.3f m", $0) } ?? "—"))
                LabeledContent("補正", value: t.correctionLabel)
                if let d = store.roverDisplay(roverNo) {
                    LabeledContent("緯度", value: String(format: "%.8f", d.rawLatitude))
                    LabeledContent("経度", value: String(format: "%.8f", d.rawLongitude))
                    LabeledContent("X（北）", value: d.rawNorthing.map { String(format: "%.3f", $0) } ?? "系が決まらない")
                    LabeledContent("Y（東）", value: d.rawEasting.map { String(format: "%.3f", $0) } ?? "系が決まらない")
                    if d.correctionApplied {
                        LabeledContent("表示の X", value: d.displayNorthing.map { String(format: "%.3f", $0) } ?? "—")
                        LabeledContent("表示の Y", value: d.displayEasting.map { String(format: "%.3f", $0) } ?? "—")
                    }
                    if let stale = d.staleText { LabeledContent("位置", value: stale) }
                    if let health = d.healthText { LabeledContent("具合", value: health) }
                    if let offset = d.correctionOffsetText {
                        LabeledContent("基準点補正", value: d.correctionApplied ? "\(offset)（表示に適用）" : "\(offset)（未適用）")
                    }
                }
                LabeledContent("最後の受信", value: t.lastReceivedAt ?? "まだ")
                if t.isGray { LabeledContent("受信なし", value: "\(Int(t.silentSeconds))秒") }
                LabeledContent("担当", value: t.progressLabel)
                Section("担当点") { ForEach(store.assignment.points(of: roverNo), id: \.self) { Text($0) } }
                CommandButton(title: "この子機を外す", role: .destructive) { Task { await store.removeSelectedRover() } }
                if let m = store.requests.message { Text(m).font(.caption).foregroundStyle(.red) }
            }
            .navigationTitle(roverNo)
        } else { Text("子機がいません") }
        }
    }
}

struct PointDetailView: View {
    let store: AdvanceStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    @State private var target = ""
    var body: some View {
        let _ = vm.track()
        Group {
        if let r = store.points.selectedRow {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("点名", value: r.point.name)
                    .accessibilityIdentifier("point-detail-name")
                if r.point.pid != r.point.name {
                    LabeledContent("pid", value: r.point.pid)
                        .accessibilityIdentifier("point-detail-pid")
                }
                if let phase = r.point.newPointLabel {
                    LabeledContent("新点", value: phase)
                        .accessibilityIdentifier("point-detail-newpoint")
                }
                if let note = store.measuredNote(for: r.point.name) {
                    Text(note)
                        .font(.footnote)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("measured-label-detail")
                        .accessibilityLabel(note)
                }
                LabeledContent("X（北）", value: r.point.northing.map { String(format: "%.3f", $0) } ?? "—")
                LabeledContent("Y（東）", value: r.point.easting.map { String(format: "%.3f", $0) } ?? "—")
                LabeledContent("高さ", value: r.point.height.map { String(format: "%.3f", $0) } ?? "—")
                    .accessibilityIdentifier("point-detail-height")
                if let pn = r.point.provisionalNorthing, let pe = r.point.provisionalEasting {
                    LabeledContent("仮の X", value: String(format: "%.3f", pn))
                    LabeledContent("仮の Y", value: String(format: "%.3f", pe))
                }
                LabeledContent("状態", value: r.isDone ? "● 済み" : "◇ 残り")
                LabeledContent("観測の数", value: "\(r.observationCount)")
                LabeledContent("一番小さい較差", value: r.bestDeltaMeters.map { String(format: "%.3f m", $0) } ?? "—")
                Text("割り振り")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LabeledContent("担当", value: store.assignment.rover(of: r.point.name) ?? "なし")
                Picker("子機", selection: $target) {
                    Text("選ぶ").tag("")
                    ForEach(store.assignment.roverList, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .font(.footnote)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { pointActions(r.point.name) }
                    VStack(alignment: .leading, spacing: 6) { pointActions(r.point.name) }
                }
                if let m = store.assignment.message { Text(m).font(.caption).foregroundStyle(.red) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .navigationTitle(r.point.name)
        } else { Text("点を選んでください") }
        }
    }

    @ViewBuilder private func pointActions(_ name: String) -> some View {
        CommandButton(title: "付ける") {
            do { try store.assignment.assign([name], to: target) } catch {}
        }
        CommandButton(title: "移す") {
            do { try store.assignment.move([name], to: target) } catch {}
        }
        CommandButton(title: "外す", isDisabled: store.assignment.rover(of: name) == nil) {
            store.assignment.unassign([name])
        }
        CommandButton(title: "保存", isDisabled: !store.assignment.isDirty || store.assignment.saving) {
            Task { await store.saveAssignment() }
        }
    }
}

struct ReviewQueueView: View {
    let store: ReviewQueueStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 8) {
            if !store.unsent.isEmpty {
                CommandButton(title: "未送信 \(store.unsent.count) 件を送り直す") { Task { await store.retryUnsent() } }
            }
            ForEach(store.rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(row.candidate.pointName)  \(row.candidate.roverNo)  \(row.candidate.solution.label)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("精度 \(row.candidate.horizontalAccuracyMeters.map { String(format: "%.3f", $0) } ?? "—") m · 較差 \(row.candidate.deltaMeters.map { String(format: "%.3f", $0) } ?? "—") m")
                        .font(.caption2)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("理由（FLOAT の採用と、却下に必要）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("理由を入力", text: Binding(get: { row.reasonDraft }, set: { store.setReason($0, for: row.id) }), axis: .vertical)
                        .font(.footnote)
                        .lineLimit(3)
                        .accessibilityIdentifier("review-reason-\(row.id)")
                        .accessibilityLabel("理由")
                    if let h = row.adoptHint {
                        Text(h)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("review-reason-hint")
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { reviewActions(row) }
                        VStack(alignment: .leading, spacing: 6) { reviewActions(row) }
                    }
                }
                .padding(.vertical, 4)
                .commandReadablePlate()
            }
            if !store.mismatched.isEmpty {
                Text("食い違い（同じ観測番号で中身が違う）").font(.caption.weight(.semibold))
                ForEach(store.mismatched) { Text("\($0.pointName) \($0.roverNo) \($0.obsID)") }
            }
            if let m = store.message { Text(m).font(.caption).foregroundStyle(.red) }
        }
        .padding(.horizontal, 4)
        .navigationTitle("採否 \(store.pendingCount)")
    }

    @ViewBuilder private func reviewActions(_ row: ReviewQueueStore.Row) -> some View {
        CommandButton(title: "採用", isDisabled: !row.canAdopt) { Task { await store.decide(row.id, .adopt) } }
        CommandButton(title: "保留") { Task { await store.decide(row.id, .hold) } }
        CommandButton(title: "却下", role: .destructive, isDisabled: !row.canReject) { Task { await store.decide(row.id, .reject) } }
    }
}

/// QR の画像（CoreImage）。
enum QRImage {
    static func make(_ s: String) -> Image? {
        #if canImport(CoreImage.CIFilterBuiltins) && canImport(UIKit)
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return Image(decorative: cg, scale: 1).interpolation(.none)
        #else
        return nil
        #endif
    }
}

struct JoinQRView: View {
    let store: JoinQRStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    var body: some View {
        let _ = vm.track()
        VStack(spacing: 12) {
            if let p = store.payload, let img = QRImage.make(p) { img.resizable().scaledToFit().frame(maxWidth: 280) }
            if let no = store.siteNoText { Text(no).font(.system(size: 40, weight: .bold, design: .monospaced)) }
            Text(store.statusText).font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { joinActions }
                VStack(spacing: 6) { joinActions }
            }
            if let m = store.message { Text(m).font(.caption).foregroundStyle(.red) }
        }
        .padding(8)
        .commandReadablePlate()
        .navigationTitle("参加 QR")
    }

    @ViewBuilder private var joinActions: some View {
        CommandButton(title: "発行", isDisabled: store.payload != nil) { Task { await store.issue() } }
        CommandButton(title: "出し直し") { Task { await store.reissue() } }
        CommandButton(title: "失効", role: .destructive, isDisabled: store.payload == nil) { Task { await store.revoke() } }
    }
}

struct SurveyorLoginView: View {
    let store: SurveyorLoginStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    var body: some View {
        let _ = vm.track()
        VStack(spacing: 12) {
            if let p = store.payload, let img = QRImage.make(p) { img.resizable().scaledToFit().frame(maxWidth: 240) }
            Text(store.statusText).font(.subheadline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { loginActions }
                VStack(alignment: .leading, spacing: 6) { loginActions }
            }
            if let m = store.message { Text(m).font(.caption).foregroundStyle(.red) }
        }
        .padding(8)
        .navigationTitle("測量士ログイン")
    }

    @ViewBuilder private var loginActions: some View {
        CommandButton(title: "ログインの QR") { Task { await store.start() } }
        CommandButton(title: "ログアウト") { store.logout() }
    }
}

struct CreateSiteView: View {
    let store: SiteLifecycleStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    @State private var code = ""
    @State private var crs = ""
    @State private var name = ""
    @State private var cap = 10
    var body: some View {
        let _ = vm.track()
        Form {
            Picker("案件", selection: $code) { ForEach(store.cases) { Text($0.name ?? $0.code).tag($0.code) } }
            // 判断待ち: 系は現場パック（FieldPackPlacement）の置き場から確かめる。ここでは文字で受ける。
            TextField("座標系（例 JGD2011/6）", text: $crs)
            TextField("現場の名前", text: $name)
            Stepper("上限 \(cap) 台", value: $cap, in: 1...10)
            CommandButton(title: "作成") { Task { await store.create(caseCode: code, crs: crs, name: name, cap: cap) } }
            if let m = store.message { Text(m).font(.caption).foregroundStyle(.red) }
        }
        .task { await store.loadCases() }
        .navigationTitle("現場の作成")
    }
}

struct CloseSiteView: View {
    let store: AdvanceStore
    /// 中身が変わったら描き直す（Store の onChange → AdvanceViewModel）。
    @EnvironmentObject private var vm: AdvanceViewModel
    @State private var confirm = false
    var body: some View {
        let _ = vm.track()
        VStack(spacing: 12) {
            Text(store.closeWarning ?? "採否の決まっていない観測はありません")
                .font(.subheadline)
                .multilineTextAlignment(.center)
            CommandButton(title: "現場を閉じる", role: .destructive) {
                if store.closeWarning != nil { confirm = true } else { Task { _ = await store.closeSite(confirmed: false) } }
            }
            if let m = store.site.message { Text(m).font(.caption).foregroundStyle(.red) }
        }
        .padding(8)
        .confirmationDialog(store.closeWarning ?? "", isPresented: $confirm) {
            Button("未決のまま閉じる", role: .destructive) { Task { _ = await store.closeSite(confirmed: true) } }
        }
        .navigationTitle("現場を閉じる")
    }
}

/// 右の列。新点観測の開始後に、子機を選んで送る。
struct NewPointOperationView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 8) {
            Text("新点観測")
                .font(.headline)
            Text("地図の好きな場所を押すと仮の点を置きます。押した場所はだいたいの目標です。測ったあとは同じ名前のまま、実測の座標と高さに置き換えます。")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            if let pending = store.pendingNewPoint {
                LabeledContent("仮の点", value: pending.name)
                    .accessibilityIdentifier("new-point-pending-name")
                LabeledContent("pid", value: pending.pid)
                    .accessibilityIdentifier("new-point-pending-pid")
            } else {
                Text(store.newPointArmed ? "地図を押してください" : "「新点観測」から始めてください")
                    .font(.footnote)
                    .accessibilityIdentifier("new-point-wait-tap")
            }
            Text("子機")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(store.assignment.roverList, id: \.self) { rover in
                    CommandButton(title: rover, identifier: "new-point-rover-\(rover)",
                                  prominent: store.newPointRover == rover) {
                        store.newPointRover = rover
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("new-point-rover")
            CommandButton(title: "ここを測って", identifier: "new-point-send", prominent: true,
                          isDisabled: store.pendingNewPoint == nil || store.newPointRover.isEmpty || store.newPointBusy) {
                Task { await store.sendNewPointOrder() }
            }
            CommandButton(title: "やめる", identifier: "new-point-cancel") {
                store.cancelNewPointObservation()
            }
            if let m = store.newPointMessage {
                Text(m)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("new-point-message")
            }
        }
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("new-point-panel")
        .navigationTitle("新点観測")
    }
}
#endif

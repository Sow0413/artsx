import SwiftUI
import SurveyCore

/// 現場の画面に置く1行。押すと「国と座標系」を開く。無料版からアドバンスまで同じ。
struct SiteCrsRow: View {
    @ObservedObject var field: FieldModel
    @EnvironmentObject private var account: ArtsAccountModel
    @State private var shows = false

    var body: some View {
        Button { shows = true } label: {
            HStack {
                Text("国と座標系").font(SurveyType(16, .heavy))
                Spacer(minLength: 8)
                Text(field.zoneChoiceLabel)
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").foregroundStyle(SurveyColor.muted)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("site-crs")
        .sheet(isPresented: $shows) { SiteCrsSheet(field: field, library: account.crs) }
    }
}

/// 最初の位置が日本の外だったときだけ、地図に出す。
struct SiteCrsSuggestionButton: View {
    @ObservedObject var field: FieldModel
    @EnvironmentObject private var account: ArtsAccountModel
    @State private var shows = false
    let hit: CrsCountryHit

    var body: some View {
        Button { shows = true } label: {
            Text("\(CrsLibrary.borders.japaneseName(hit.iso))\(hit.inside ? "" : "の近く")にいるようです。座標系を選ぶ")
                .font(SurveyType(15, .heavy))
                .foregroundStyle(SurveyColor.amber)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("crs-suggestion")
        .sheet(isPresented: $shows) { SiteCrsSheet(field: field, library: account.crs) }
    }
}

/// 地図の標高の欄。まだ出せない時は、押すとその場で国のジオイドを取るか、国と座標系の画面を開く。
struct SiteHeightText: View {
    @ObservedObject var field: FieldModel
    @EnvironmentObject private var account: ArtsAccountModel
    @State private var shows = false

    var zone: Int { field.drawing.zone }

    private var text: String {
        guard let position = field.navigationReading.position else { return CoordinateText.orthometricHeight(nil) }
        return CoordinateText.siteHeight(position, zone: field.drawing.zone)
    }

    var body: some View {
        let height = text
        let missing = height == CoordinateText.orthometricHeight(nil)
        Text(missing ? (field.fetchingHeights ? "標高 取得中" : "\(height)（押して出す）") : height)
            .foregroundStyle(missing ? SurveyColor.blue : SurveyColor.text)
            .contentShape(Rectangle())
            .onTapGesture {
                guard missing, !field.fetchingHeights else { return }
                if field.canAskHeights { field.askHeights(account.crs) } else { shows = true }
            }
            .accessibilityIdentifier("height-orthometric")
            .onChange(of: field.navigationReading.position?.timestamp) { _, _ in field.extendHeights(account.crs) }
            .sheet(isPresented: $shows) { SiteCrsSheet(field: field, library: account.crs) }
    }
}

/// 国と座標系の選択の状態。計算と保存は SurveyCore にある。
@MainActor
final class SiteCrsModel: ObservableObject {
    enum Origin: Equatable { case none, loading, saved, bundled, server, missing }

    let library: CrsLibrary
    /// 開いた時に観測していた位置。動いても候補は変えない。
    let position: GeodeticPosition?
    let hits: [CrsCountryHit]

    @Published private(set) var iso: String?
    @Published private(set) var pack: CrsPack?
    @Published private(set) var origin = Origin.none
    @Published private(set) var geoids: [CrsGeoidInfo] = []
    @Published private(set) var fetchingGeoid = false
    @Published var showsAll = false
    @Published private(set) var entry: CrsEntry?
    /// 測地系変換の番号。nil は、補正が現地の測地系で届く場合。
    @Published var shift: Int?
    @Published var heightText = ""
    @Published private(set) var geoidID: String?
    private var heightChosen = false
    @Published var message: String?

    init(library: CrsLibrary, position: GeodeticPosition?) {
        self.library = library
        let usable = position.flatMap { $0.isPlottable ? $0 : nil }
        self.position = usable
        hits = usable.map { library.locate(latitude: $0.latitudeDegrees, longitude: $0.longitudeDegrees) } ?? []
        if let height = usable?.ellipsoidalHeightMeters { heightText = String(format: "%.1f", height) }
    }

    func name(_ iso: String) -> String { library.index?.countries[iso]?.ja ?? CrsLibrary.borders.japaneseName(iso) }

    func start() async {
        if iso == nil, let first = hits.first { await choose(first.iso) }
        await library.refresh()
        refreshGeoids()
        if let iso, origin == .missing || origin == .saved || origin == .bundled { await load(iso) }
    }

    func choose(_ next: String) async {
        iso = next
        pack = nil
        entry = nil
        shift = nil
        geoidID = nil
        heightChosen = false
        showsAll = false
        message = nil
        await load(next)
        refreshGeoids()
    }

    private func load(_ target: String) async {
        if pack == nil {
            if let here = try? library.local(target) {
                pack = here.pack
                origin = here.origin == .bundled ? .bundled : .saved
            } else {
                origin = .loading
            }
        }
        let taken = try? await library.country(target)
        guard iso == target else { return }
        guard let taken else {
            if pack == nil { origin = .missing }
            return
        }
        // もう座標系を選んだあとは、選んだ中身を入れ替えない。
        if entry == nil { pack = taken.pack }
        switch taken.origin {
        case .server: origin = .server
        case .saved: origin = .saved
        case .bundled: origin = .bundled
        }
    }

    private func refreshGeoids() {
        guard let position else { return }
        geoids = library.geoids?.candidates(iso: iso, latitude: position.latitudeDegrees, longitude: position.longitudeDegrees) ?? []
        // 標高が出る形を初めから選んでおく。国の物を先に使い、日本では世界モデルを勝手に選ばない。
        if !heightChosen, geoidID == nil { geoidID = geoids.first { $0.country == iso || iso != "JP" }?.id }
    }

    /// 高さの種類を人が選んだ。nil は楕円体高のまま。
    func chooseHeight(_ id: String?) {
        heightChosen = true
        geoidID = id
    }

    var originText: String {
        switch origin {
        case .none: return ""
        case .loading: return "当社のサーバーから取得しています。"
        case .saved: return "この端末に保存済みです。圏外でも使えます。"
        case .bundled: return "最初から入っています。圏外でも使えます。"
        case .server: return "取得して保存しました。圏外でも使えます。"
        case .missing: return "この国のデータを取得できません。WGS84/UTM で測れます。"
        }
    }

    /// 日本では、都道府県で決まっている平面直角の系を先頭に出す。
    private func japaneseFirst(_ found: [CrsEntry]) -> [CrsEntry] {
        guard iso == "JP", let position else { return found }
        let zones = PlaneZoneCatalog.likelyZones(latitude: position.latitudeDegrees, longitude: position.longitudeDegrees)
        // JGD2011 の系だけを動かす。古い測地系と UTM の順は変えない。
        var first: [CrsEntry] = []
        for zone in zones {
            first += found.filter { ($0.rank ?? 0) == 0 && SiteDXF.zone(forEPSG: $0.epsg) == zone }
        }
        let moved = Set(first.map(\.epsg))
        return first + found.filter { !moved.contains($0.epsg) }
    }

    var entries: [CrsEntry] {
        let near = japaneseFirst(CrsChooser.candidates(pack, latitude: position?.latitudeDegrees, longitude: position?.longitudeDegrees))
        guard showsAll, position != nil else { return near }
        let known = Set(near.map(\.epsg))
        return near + CrsChooser.candidates(pack, latitude: nil, longitude: nil).filter { !known.contains($0.epsg) }
    }

    var shifts: [CrsShift] { entry.flatMap { pack?.shifts(for: $0) } ?? [] }

    func pick(_ next: CrsEntry) {
        entry = next
        // 公表の変換があれば最初の物を仮に選ぶ。全部0の変換は、変換なしと同じ。
        let first = pack?.shifts(for: next).first
        shift = first.flatMap { $0.p.allSatisfy { $0 == 0 } ? nil : $0.op }
        message = nil
    }

    var referenceHeight: Double? { Double(heightText.trimmingCharacters(in: .whitespaces)) }
    var geoid: CrsGeoidInfo? { geoids.first { $0.id == geoidID } }

    /// 日本の平面直角は今までの系で扱い、番号も式も変えない。ジオイドを選んだ時は、標高だけを足す。
    var japaneseZone: Int? {
        guard iso == "JP", let entry else { return nil }
        return SiteDXF.zone(forEPSG: entry.epsg)
    }

    /// 確定に使う設定とジオイドを作る。足りない物があれば理由を出して nil。
    func build() async -> (SiteCrsDefinition, CrsGeoidGrid?)? {
        guard let entry else { return nil }
        do {
            var definition = try SiteCrsDefinition.make(entry: entry, pack: pack, id: WorldCrsRegistry.newID(), shift: shift, referenceHeight: shift == nil ? nil : referenceHeight)
            guard let info = geoid, let position else { return (definition, nil) }
            fetchingGeoid = true
            defer { fetchingGeoid = false }
            guard let grid = await library.geoid(library.listedGeoid(info.id) ?? info, latitude: position.latitudeDegrees, longitude: position.longitudeDegrees) else {
                message = "ジオイドを取得できませんでした。電波の良い所でもう一度試すか、高さを楕円体高にしてください。"
                return nil
            }
            definition.geoid = CrsGeoidRef(id: info.id, name: info.name, frame: info.frame ?? "", sha256: info.sha256 ?? "")
            return (definition, grid)
        } catch {
            message = (error as? CrsError)?.message ?? "座標系を作れませんでした。"
            return nil
        }
    }
}

struct SiteCrsSheet: View {
    @ObservedObject var field: FieldModel
    @StateObject private var model: SiteCrsModel
    @Environment(\.dismiss) private var dismiss
    @State private var asks = false
    @State private var working = false

    init(field: FieldModel, library: CrsLibrary) {
        self.field = field
        _model = StateObject(wrappedValue: SiteCrsModel(library: library, position: field.reading.position))
    }

    private var current: SiteCrsDefinition? { WorldCrsRegistry.find(field.drawing.zone)?.definition }

    var body: some View {
        NavigationStack {
            List {
                currentSection
                countrySection
                if model.iso != nil { systemSection }
                if model.entry != nil {
                    if !model.shifts.isEmpty { shiftSection }
                    heightSection
                    confirmSection
                }
                Section {
                    NavigationLink("国別の表（あり・なし）と出典") { CrsStatusPage(library: model.library) }
                        .accessibilityIdentifier("crs-status")
                }
            }
            .font(SurveyType(16, .semibold))
            .navigationTitle("国と座標系")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
            .task { await model.start() }
        }
    }

    private var currentSection: some View {
        Section("いまの現場") {
            LabeledContent("座標系", value: field.zoneChoiceLabel)
            if current == nil { LabeledContent("高さ", value: field.drawing.heights?.geoid.name ?? "楕円体高") }
            if let current {
                if let op = current.datumOp { LabeledContent("測地系の変換", value: op.name) }
                LabeledContent("高さ", value: current.geoid?.name ?? "楕円体高")
                NavigationLink("現場合わせ（既知点に合わせる）") { SiteCalibrationPage(field: field, definition: current) }
                    .accessibilityIdentifier("site-calibration")
            }
        }
    }

    private var countrySection: some View {
        Section {
            ForEach(model.hits) { hit in
                Button { Task { await model.choose(hit.iso) } } label: {
                    CrsChoiceRow(title: model.name(hit.iso), note: hit.inside ? "いまの位置（仮）" : "約\(String(format: "%.0f", hit.km))km", chosen: model.iso == hit.iso)
                }
                .accessibilityIdentifier("country-\(hit.iso)")
            }
            NavigationLink {
                CrsCountryPage(library: model.library, chosen: model.iso) { iso in Task { await model.choose(iso) } }
            } label: {
                if let iso = model.iso, !model.hits.contains(where: { $0.iso == iso }) {
                    CrsChoiceRow(title: model.name(iso), note: "手で選んだ国", chosen: true)
                } else {
                    Text("ほかの国を選ぶ")
                }
            }
            .accessibilityIdentifier("country-other")
        } header: {
            Text("国")
        } footer: {
            Text(model.position == nil
                ? "まだ測位していないので、国を選んでください。"
                : model.hits.isEmpty ? "近くに国が見つかりません。国を選んでください。" : "最初の位置から当てた仮の候補です。違うときは選び直してください。")
        }
    }

    private var systemSection: some View {
        Section {
            if model.origin == .loading { ProgressView() }
            ForEach(model.entries) { entry in
                Button { choose(entry) } label: {
                    CrsChoiceRow(title: entry.name, note: "EPSG:\(String(entry.epsg))", chosen: model.entry?.epsg == entry.epsg)
                }
                .accessibilityIdentifier("crs-\(String(entry.epsg))")
            }
            if model.position != nil, let pack = model.pack, !pack.crs.isEmpty {
                Toggle("この国の座標系をすべて表示", isOn: $model.showsAll)
            }
        } header: {
            Text("座標系")
        } footer: {
            Text(model.originText)
        }
    }

    private var shiftSection: some View {
        Section {
            Picker("変換", selection: $model.shift) {
                Text("しない（補正が現地の測地系で届く）").tag(Optional<Int>.none)
                ForEach(model.shifts) { shift in
                    Text(shift.accM.map { "\(shift.name)　公表精度 \(String(format: "%g", $0))m" } ?? shift.name).tag(Optional(shift.op))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if model.shift != nil {
                HStack {
                    Text("現場の代表の楕円体高 m")
                    TextField("例 60", text: $model.heightText)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("crs-reference-height")
                }
            }
        } header: {
            Text("測地系の変換")
        } footer: {
            Text("補正サービスが WGS84・ITRF なら変換を選びます。公表精度が粗いときは、確定のあとに現場合わせをしてください。")
        }
    }

    private var heightSection: some View {
        Section {
            Picker("高さ", selection: Binding(get: { model.geoidID }, set: { model.chooseHeight($0) })) {
                Text("楕円体高のまま").tag(Optional<String>.none)
                ForEach(model.geoids) { info in Text("\(info.name) で標高にする").tag(Optional(info.id)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("高さ")
        } footer: {
            if let frame = model.geoid?.frame, !frame.isEmpty {
                Text("このジオイドは \(frame) の楕円体高が前提です。補正の測地系が違うと高さがずれます（北米の NAD83 では1〜2m）。")
            } else if model.geoids.isEmpty {
                Text("ジオイドは、測位して通信できる所で選べます。")
            }
        }
    }

    private var confirmSection: some View {
        Section {
            if let message = model.message { Text(message).foregroundStyle(SurveyColor.amber) }
            Button { asks = true } label: {
                HStack {
                    Text("この座標系に決める").font(SurveyType(18, .heavy))
                    if working || model.fetchingGeoid { ProgressView() }
                }
                .frame(maxWidth: .infinity, minHeight: 48)
            }
            .disabled(working || field.drawing.project == nil)
            .accessibilityIdentifier("crs-confirm")
            .confirmationDialog("\(model.entry?.name ?? "")に決めますか", isPresented: $asks, titleVisibility: .visible) {
                Button("決める") { confirm() }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("決めたあとは、場所を移動しても自動では変わりません。これまでの測点は、緯度経度から新しい座標系で計算し直して表示します。")
            }
        } footer: {
            if field.drawing.project == nil { Text("先にプロジェクトを作ってください。") }
        }
    }

    private func choose(_ entry: CrsEntry) {
        model.pick(entry)
    }

    private func choose(_ zone: Int, heights: SiteHeights?) {
        field.chooseCoordinateZone(zone)
        if field.drawing.zone == zone, field.drawing.setHeights(heights) { dismiss() } else { model.message = field.drawing.message }
    }

    private func confirm() {
        guard model.entry != nil else { return }
        let japanese = model.japaneseZone
        if let japanese, model.geoid == nil {
            choose(japanese, heights: nil)
            return
        }
        working = true
        Task {
            defer { working = false }
            guard let (definition, geoid) = await model.build() else { return }
            if let japanese {
                choose(japanese, heights: definition.geoid.flatMap { ref in geoid.map { SiteHeights(geoid: ref, grids: [$0]) } })
                return
            }
            if field.confirmCrs(definition, geoid: geoid) { dismiss() } else { model.message = field.drawing.message }
        }
    }
}

struct CrsChoiceRow: View {
    var title: String
    var note: String
    var chosen: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(SurveyType(16, .heavy)).foregroundStyle(SurveyColor.text)
                Text(note).font(SurveyType(13, .semibold)).foregroundStyle(SurveyColor.muted)
            }
            Spacer(minLength: 0)
            if chosen { Image(systemName: "checkmark").accessibilityLabel("選択中") }
        }
        .contentShape(Rectangle())
    }
}

/// 国の手動の切り替え。日本語・英語・国コードで探せる。
struct CrsCountryPage: View {
    let library: CrsLibrary
    let chosen: String?
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        List {
            ForEach(library.search(query), id: \.iso) { row in
                Button {
                    choose(row.iso)
                    dismiss()
                } label: {
                    CrsChoiceRow(title: row.country.ja, note: note(row.country), chosen: chosen == row.iso)
                }
                .accessibilityIdentifier("pick-country-\(row.iso)")
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "国名・英語名・国コード")
        .navigationTitle("国を選ぶ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func note(_ country: CrsCountry) -> String {
        guard country.status != nil else { return country.en }
        return country.onlyUtm ? "\(country.en)　国の座標系なし・UTMで測れます" : country.en
    }
}

/// 国別の「あり・なし・許諾待ち・未確認」と出典。
struct CrsStatusPage: View {
    let library: CrsLibrary
    @State private var query = ""
    @State private var saved: [String] = []
    private let items = [("crs", "座標系"), ("datum", "測地系の変換"), ("geoid", "国のジオイド"), ("dist", "配布の条件")]

    var body: some View {
        List {
            Section {
                ForEach(saved, id: \.self) { iso in
                    HStack {
                        Text(CrsLibrary.borders.japaneseName(iso))
                        Spacer()
                        if iso == "JP" {
                            Text("同梱").foregroundStyle(SurveyColor.muted)
                        } else {
                            Button("消す", role: .destructive) {
                                try? library.remove(iso)
                                saved = library.savedCountries()
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("この端末にある国")
            } footer: {
                Text("消しても、座標系を決めた現場はそのまま使えます。")
            }
            if library.index == nil {
                Text("国別の表は、通信できる所で一度開くと保存されます。")
            } else {
                ForEach(library.search(query), id: \.iso) { row in
                    DisclosureGroup("\(row.country.ja)（\(row.iso)）") {
                        ForEach(items, id: \.0) { key, title in
                            if let status = row.country.status?[key] {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(title)　\(status.label)").font(SurveyType(15, .heavy))
                                    if let note = status.note, !note.isEmpty { Text(note).font(SurveyType(13, .semibold)) }
                                    if let source = status.source, !source.isEmpty {
                                        Text(source).font(SurveyType(12, .semibold)).foregroundStyle(SurveyColor.muted).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section("データの出典") {
                Text("座標系: EPSG Dataset（所有者 IOGP）。利用条件 https://epsg.org/terms-of-use.html")
                Text("国の仮判定: Natural Earth。領土の判断を示すものではありません。")
            }
            .font(SurveyType(13, .semibold))
        }
        .searchable(text: $query, prompt: "国名・英語名・国コード")
        .navigationTitle("国別の表")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { saved = library.savedCountries() }
    }
}

/// 既知点を測った値と、成果の値を並べて合わせる。
struct SiteCalibrationPage: View {
    private struct Row: Identifiable {
        let id = UUID()
        var point: CoordinateBookEntry
        var north = ""
        var east = ""
        var height = ""
        var useH = true
        var useV = true
    }

    @ObservedObject var field: FieldModel
    let definition: SiteCrsDefinition
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = []
    @State private var fixScale = true
    @State private var tilt = false
    @State private var solved: CrsCalib?
    @State private var message: String?
    @State private var asks = false

    var body: some View {
        List {
            Section {
                ForEach($rows) { $row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(CoordinateBookIdentity.displayLabel(row.point, among: field.basicPoints())).font(SurveyType(16, .heavy))
                            Spacer()
                            Button("外す", role: .destructive) { rows.removeAll { $0.id == row.id } }.buttonStyle(.borderless)
                        }
                        HStack {
                            TextField("北 m", text: $row.north)
                            TextField("東 m", text: $row.east)
                            TextField("高さ m", text: $row.height)
                        }
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numbersAndPunctuation)
                        Toggle("平面に使う", isOn: $row.useH)
                        Toggle("高さに使う", isOn: $row.useV)
                    }
                }
                Menu("測った点を足す") {
                    ForEach(field.basicPoints().filter { point in !rows.contains { $0.point.id == point.id } }) { point in
                        Button(CoordinateBookIdentity.displayLabel(point, among: field.basicPoints())) { rows.append(Row(point: point)) }
                    }
                }
            } header: {
                Text("既知点")
            } footer: {
                Text("先に地図で既知点を測り、ここで成果の座標を入れます。3点以上あると、ずれを確かめられます。")
            }
            Section {
                Toggle("縮尺を変えない", isOn: $fixScale)
                Toggle("高さの傾きも合わせる（4点以上）", isOn: $tilt)
                Button("計算する") { solve() }.font(SurveyType(17, .heavy))
                if let message { Text(message).foregroundStyle(SurveyColor.amber) }
            }
            if let solved { resultSection(solved) }
        }
        .font(SurveyType(15, .semibold))
        .navigationTitle("現場合わせ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func resultSection(_ calib: CrsCalib) -> some View {
        Section("結果") {
            LabeledContent("使った点", value: "平面 \(calib.hn)　高さ \(calib.vn)")
            LabeledContent("縮尺", value: String(format: "%+.1f ppm", calib.scalePpm))
            LabeledContent("回転", value: String(format: "%+.1f 秒", calib.rotSec))
            ForEach(Array(calib.residuals.enumerated()), id: \.offset) { _, r in
                LabeledContent(r.name ?? "") {
                    Text(String(format: "北 %+.3f　東 %+.3f", r.dN, r.dE) + (r.dH.map { String(format: "　高 %+.3f", $0) } ?? ""))
                }
            }
            ForEach(calib.warnings.compactMap(Self.warning), id: \.self) { Text($0).foregroundStyle(SurveyColor.amber) }
            Button("この合わせに決める") { asks = true }
                .font(SurveyType(18, .heavy))
                .confirmationDialog("現場合わせを決めますか", isPresented: $asks, titleVisibility: .visible) {
                    Button("決める") { confirm(calib) }
                    Button("やめる", role: .cancel) {}
                } message: {
                    Text("この現場の座標と高さが、合わせた値に変わります。")
                }
        }
    }

    private static func warning(_ code: String) -> String? {
        switch code {
        case "scale_large": return "縮尺が大きく変わっています。点の取り違えを確かめてください。"
        case "rotation_large": return "回転が大きいです。北と東の入れ違いを確かめてください。"
        case "horizontal_1pt": return "平面は1点なので、ずらすだけです。向きは合わせていません。"
        case "horizontal_no_check": return "平面は2点なので、間違いに気づけません。もう1点測ると確かめられます。"
        case "vertical_no_check": return "高さは1点なので、間違いに気づけません。"
        case "vertical_none": return "高さは合わせていません。"
        case "horizontal_none": return "平面は合わせていません。"
        case "tilt_not_used": return "高さの傾きは、点が足りないか並びが偏っているので使っていません。"
        default: return nil
        }
    }

    private func number(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces)) }

    private func solve() {
        solved = nil
        message = nil
        // 合わせる前の座標で解く。前の合わせを重ねない。
        guard var site = WorldCrsRegistry.find(definition.id) else { return }
        do {
            site = try site.withoutCalibration()
            var pairs: [CrsCalibPair] = []
            for row in rows {
                guard let north = number(row.north), let east = number(row.east) else {
                    message = "\(row.point.name) の北と東を入れてください。"
                    return
                }
                guard let p = site.forward(latitude: row.point.latitudeDegrees, longitude: row.point.longitudeDegrees, height: row.point.ellipsoidalHeightMeters) else { continue }
                pairs.append(CrsCalibPair(name: row.point.name, n: p.north, e: p.east, h: p.height, designN: north, designE: east, designH: number(row.height), useH: row.useH, useV: row.useV))
            }
            solved = try CrsCalib.solve(pairs, fixScale: fixScale, tilt: tilt)
        } catch {
            message = (error as? CrsError)?.message ?? "計算できませんでした。"
        }
    }

    private func confirm(_ calib: CrsCalib) {
        guard let site = WorldCrsRegistry.find(definition.id) else { return }
        var next = definition
        next.id = WorldCrsRegistry.newID()
        next.calib = calib
        if field.confirmCrs(next, geoid: site.geoid) { dismiss() } else { message = field.drawing.message }
    }
}

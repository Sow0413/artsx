import SwiftUI
import SurveyCore

// RTK の接続。受信機と NTRIP の値だけを出し、測地系の注意は (i) の中。
// 画面の精度は、つながったあとの位置が既存のバッジへそのまま入る。

#if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
struct RTKSettingsView: View {
    @ObservedObject var session: RTKPositionSession
    let siteDirectory: URL
    var latitude: Double? = nil
    var longitude: Double? = nil
    @EnvironmentObject private var billing: BillingController
    @Environment(\.dismiss) private var dismiss
    @State private var showsPaywall = false

    @State private var enabled = true
    @State private var host = "d-gnss.jp"
    @State private var portText = "2101"
    @State private var mountpoint: RTKMountpoint = .rrsgd2024
    @State private var visibleMount = RTKMountpoint.rrsgd2024.rawValue
    @State private var customMount = ""
    @State private var mounts: [String] = []
    @State private var mountNote = ""
    @State private var listing = false
    @State private var user = ""
    @State private var password = ""
    @State private var showsNote = false
    /// 手入力の欄は「詳しい設定」に畳む（ID が入っていれば畳んだまま）。
    @State private var showsDetail = false
    @State private var freeStations: [FreeStation] = []
    @State private var freeNote = ""
    @State private var freeLoading = false
    @State private var freeLoginOptional = false
    @State private var freeTerms = ""

    var body: some View {
        NavigationStack {
            Form {
                ArtsRoleSections()

                Section {
                    Text(statusLine)
                        .font(SurveyType(20, .heavy))
                        .foregroundStyle(statusColor)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    ReceiverModelRow(session: session)
                    labeled(session.receiverModel.name, session.vidocLine, id: "vidoc-status")
                    labeled("ファームウェア", session.firmwareVersion ?? "未取得", id: "vidoc-firmware")
                    labeled("NTRIP", session.ntripLine, id: "ntrip-status")
                }

                if session.receiverModel.profile.searchesPort, session.mode == .rtk, !session.deviceConnected {
                    NearbyReceiverSection(session: session)
                }

                Section {
                    if session.mode == .rtk {
                        Button(role: .destructive) {
                            session.disconnectRTK()
                        } label: {
                            Text("切断").frame(maxWidth: .infinity).font(SurveyType(18, .heavy))
                        }
                    } else {
                        Button(action: connect) {
                            Text("接続").frame(maxWidth: .infinity).font(SurveyType(18, .heavy))
                        }
                        .disabled(enabled && !freeLoginOptional && (user.isEmpty || password.isEmpty))
                    }
                }

                Section {
                    Button {
                        Task { await loadFreeStations() }
                    } label: {
                        Text(freeLoading ? "近くの局を探しています" : "近くの無料基準局を探す")
                            .font(SurveyType(16, .heavy))
                    }
                    .disabled(freeLoading)
                    .accessibilityIdentifier("free-stations-search")
                    if !freeNote.isEmpty {
                        Text(freeNote)
                            .font(SurveyType(13, .semibold))
                            .foregroundStyle(SurveyColor.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("free-stations-note")
                    }
                    ForEach(freeStations) { station in
                        Button {
                            apply(station)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(station.network)　\(String(format: "%.1f", station.km)) km")
                                    .font(SurveyType(16, .heavy))
                                Text([station.place, station.mount, station.login].filter { !$0.isEmpty }.joined(separator: "　"))
                                    .font(SurveyType(13, .semibold))
                                    .foregroundStyle(SurveyColor.muted)
                            }
                        }
                        .accessibilityIdentifier("free-station-\(station.mount)")
                    }
                    if let url = URL(string: freeTerms), !freeTerms.isEmpty {
                        Link("利用条件", destination: url)
                            .font(SurveyType(14, .heavy))
                    }
                } header: {
                    Text("無料の基準局")
                }

                Section {
                    DisclosureGroup("詳しい設定", isExpanded: $showsDetail) {
                    Toggle("補正", isOn: $enabled)
                        .font(SurveyType(16, .heavy))
                    field("接続先", text: $host)
                    field("ポート", text: $portText, numbers: true)
                    Picker("マウント", selection: $visibleMount) {
                        ForEach(mountChoices, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .font(SurveyType(16, .heavy))
                    .onChange(of: visibleMount) { _, name in
                        if RTKMountpoint(rawValue: name) != nil {
                            if customMount != "" { customMount = "" }
                        } else if customMount != name {
                            customMount = name
                        }
                    }
                    field("マウント名", text: $customMount)
                        .onChange(of: customMount) { _, typed in
                            let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty, visibleMount != trimmed else { return }
                            visibleMount = trimmed
                        }
                    Button {
                        Task {
                            if await billing.confirmAccess(to: .ntripRTK) {
                                fetchMounts()
                            } else {
                                showsPaywall = true
                            }
                        }
                    } label: {
                        Text(listing ? "一覧を取得中" : "マウント一覧を取得")
                            .font(SurveyType(16, .heavy))
                    }
                    .disabled(listing)
                    if !mountNote.isEmpty {
                        Text(mountNote)
                            .font(SurveyType(13, .semibold))
                            .foregroundStyle(SurveyColor.amber)
                    }
                    ForEach(mounts, id: \.self) { name in
                        Button(name) {
                            visibleMount = name
                            customMount = RTKMountpoint(rawValue: name) == nil ? name : ""
                        }
                        .font(SurveyType(16, .heavy))
                    }
                    field("ID", text: $user)
                    LabeledContent("パスワード") {
                        SecureField("パスワード", text: $password)
                            .multilineTextAlignment(.trailing)
                    }
                    .font(SurveyType(16, .heavy))
                    Text(password.isEmpty ? "未入力" : "入力済み（欄は伏せます）")
                        .font(SurveyType(13, .semibold))
                        .foregroundStyle(SurveyColor.muted)
                    Button {
                        showsNote = true
                    } label: {
                        Label("測地系", systemImage: "info.circle")
                            .font(SurveyType(16, .heavy))
                    }
                    }
                    .font(SurveyType(16, .heavy))
                    .accessibilityIdentifier("rtk-detail")
                } header: {
                    Text("NTRIP")
                }

                ReceiverAbilitySection(session: session)

                if !session.ntripLine.isEmpty, session.ntripLine != "未接続", session.ntripLine != "認証中", !session.ntripLine.hasPrefix("補正受信中"), !session.ntripLine.hasPrefix("NTRIP 接続") {
                    Section {
                        Text(session.ntripLine)
                            .font(SurveyType(14, .heavy))
                            .foregroundStyle(SurveyColor.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle("RTK")
            .accessibilityIdentifier("rtk-settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HelpQuestionButton(anchor: .rtk)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                        .font(SurveyType(17, .heavy))
                }
            }
            .onAppear(perform: loadSettings)
            .sheet(isPresented: $showsPaywall) {
                PaywallView()
            }
            .alert("RTK", isPresented: $showsNote) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text(note)
            }
        }
        .modifier(SurveyScheme())
    }

    private func labeled(_ title: String, _ value: String, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(SurveyType(15, .heavy))
                .foregroundStyle(SurveyColor.muted)
            Text(value)
                .font(SurveyType(15, .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .accessibilityIdentifier(id)
            Spacer(minLength: 0)
        }
    }

    private func field(_ title: String, text: Binding<String>, numbers: Bool = false) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(numbers ? .numberPad : .default)
        }
        .font(SurveyType(16, .heavy))
    }

    private var statusLine: String {
        if session.mode == .rtk, !session.deviceConnected { return session.vidocLine }
        guard let meters = session.horizontalAccuracyMeters, meters.isFinite, meters >= 0 else { return fixLabel }
        let approximate = !(session.mode == .rtk && session.fix == .rtkFix)
        return "\(fixLabel)　\(AccuracyFormat.label(meters: meters, approximate: approximate))"
    }

    private var fixLabel: String {
        switch session.fix {
        case .rtkFix: return "FIX"
        case .float: return "FLOAT"
        case .dgps: return "DGPS"
        case .clas: return "CLAS"
        case .standalone: return "単独"
        case .none: return "—"
        }
    }

    private var statusColor: Color {
        switch session.fix {
        case .rtkFix: return SurveyColor.green
        case .float, .dgps, .clas: return SurveyColor.amber
        default: return SurveyColor.text
        }
    }

    private var note: String {
        var lines = [
            shownMount.datum2024 ? "測地成果2024。2011とは混ぜない。" : "測地成果2011。新規は2024。"
        ]
        if let count = session.satelliteCount { lines.append("衛星 \(count)") }
        if let age = session.correctionAgeSeconds { lines.append(String(format: "補正 %.0f秒", age)) }
        lines.append(session.ntripConnected ? "補正 受信中" : "補正 なし")
        if !session.message.isEmpty { lines.append(session.message) }
        return lines.joined(separator: "\n")
    }

    private func loadSettings() {
        let stored = RTKSettingsStore.load(from: siteDirectory)
        enabled = stored.correctionsEnabled
        host = stored.host
        portText = String(stored.port)
        mountpoint = stored.mountpoint
        let storedCustom = stored.customMount?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if storedCustom.isEmpty || storedCustom == stored.mountpoint.rawValue {
            visibleMount = stored.mountpoint.rawValue
            customMount = ""
        } else {
            visibleMount = storedCustom
            customMount = storedCustom
        }
        user = stored.user
        if password.isEmpty { password = RTKKeychain.load(user: stored.user) }
        showsDetail = user.isEmpty || password.isEmpty
    }

    private func connect() {
        Task { await connectIfAllowed() }
    }

    private func connectIfAllowed() async {
        guard await billing.confirmAccess(to: .externalReceiver) else {
            showsPaywall = true
            return
        }
        if enabled {
            guard await billing.confirmAccess(to: .ntripRTK) else {
                showsPaywall = true
                return
            }
        }
        let port = UInt16(portText) ?? 2101
        let typed = password.isEmpty ? RTKKeychain.load(user: user) : password
        password = typed
        let sent = RTKMountSelection.send(pickerShown: visibleMount, typed: customMount)
        var settings = RTKSettings(correctionsEnabled: enabled, host: host, port: port,
                                   mountpoint: mountpoint,
                                   user: user)
        settings.select(shown: sent)
        visibleMount = settings.activeMount
        customMount = settings.customMount ?? ""
        mountpoint = settings.mountpoint
        RTKSettingsStore.save(settings, to: siteDirectory)
        if !typed.isEmpty { RTKKeychain.save(user: user, password: typed) }
        session.connectRTK(settings: settings, password: typed)
    }

    private var mountChoices: [String] {
        var names = RTKMountpoint.allCases.map(\.rawValue)
        if !names.contains(visibleMount) { names.append(visibleMount) }
        return names
    }

    private var shownMount: RTKMountpoint {
        RTKMountpoint(rawValue: visibleMount) ?? mountpoint
    }

    private func apply(_ station: FreeStation) {
        host = station.host
        portText = String(station.port)
        visibleMount = station.mount
        customMount = RTKMountpoint(rawValue: station.mount) == nil ? station.mount : ""
        freeLoginOptional = station.loginLooksOptional
        freeTerms = station.terms
        freeNote = station.login.isEmpty ? "この局を入れました。" : "この局を入れました。ログイン: \(station.login)"
        showsDetail = true
        if station.loginLooksOptional {
            user = ""
            password = ""
        }
    }

    private func loadFreeStations() async {
        guard let latitude, let longitude else {
            freeNote = "位置がまだありません。測位してから探してください。"
            return
        }
        freeLoading = true
        defer { freeLoading = false }
        var request = URLRequest(url: FreeStations.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = FreeStations.requestBody(latitude: latitude, longitude: longitude)
        // 返事が来ないままボタンを止めない。一度だけ取り直す。
        request.timeoutInterval = 10
        for attempt in 0..<2 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200, let reply = FreeStations.parse(data) else {
                    if attempt == 0 { continue }
                    freeNote = "基準局の一覧を取れませんでした。"
                    return
                }
                freeStations = reply.stations
                if reply.stations.isEmpty {
                    freeNote = reply.reason.isEmpty ? "近くに無料の基準局はありません。" : reply.reason
                } else {
                    let date = reply.listDate.map { "　一覧 \($0)" } ?? ""
                    freeNote = "近い順です。押すと接続先に入ります。\(date)"
                }
                return
            } catch {
                if attempt == 0 { continue }
                freeNote = "基準局の一覧を取れませんでした。"
            }
        }
    }

    private func fetchMounts() {
        listing = true
        let port = UInt16(portText) ?? 2101
        let typed = password.isEmpty ? RTKKeychain.load(user: user) : password
        let config = NTRIPClient.Config(host: host, port: port, mountpoint: "", user: user, password: typed)
        NTRIPClient.fetchMounts(config: config) { names, failure in
            DispatchQueue.main.async {
                listing = false
                mounts = names
                mountNote = names.isEmpty ? (failure ?? "") : ""
            }
        }
    }
}
#endif

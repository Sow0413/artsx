import SwiftUI
import SurveyCore
#if canImport(Security)
import Security
#endif

// MARK: - 艦の鍵は Keychain に置く（JSON にもログにも残さない）
enum ShipKeychain {
    private static let service = "arts.survey.ship"
    private static let account = "field"

    static func save(_ key: String) {
        #if canImport(Security)
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !key.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
        #endif
    }

    static func load() -> String {
        #if canImport(Security)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return "" }
        return text
        #else
        return ""
        #endif
    }
}

// MARK: - 送る係
@MainActor
final class ShipSender: ObservableObject {
    @Published private(set) var hasKey = !ShipKeychain.load().isEmpty && ShipSender.storedBase != nil
    @Published private(set) var cases: [ShipCase] = []
    @Published var code: String = UserDefaults.standard.string(forKey: "ship.case") ?? "" {
        didSet { UserDefaults.standard.set(code, forKey: "ship.case") }
    }
    @Published private(set) var sending = false
    @Published private(set) var message: String?
    @Published private(set) var reply: ShipObservationReply?

    /// 艦の住所は QR から受け取り、端末に覚える（コードには持たない）。
    static var storedBase: URL? {
        UserDefaults.standard.string(forKey: "ship.base").flatMap(URL.init(string:))
    }

    private var client: ShipClient {
        ShipClient(base: Self.storedBase ?? URL(string: "https://invalid.invalid")!, key: ShipKeychain.load())
    }

    func saveKey(_ typed: String) {
        let key = ShipLink.key(fromQR: typed)
        guard let base = ShipLink.base(fromQR: typed) ?? Self.storedBase else {
            message = "艦の住所が読めません。QR の中身（https:// から）をそのまま貼ってください。"
            return
        }
        guard !key.isEmpty else {
            message = "鍵が読めません。QR の中身を貼ってください。"
            return
        }
        UserDefaults.standard.set(base.absoluteString, forKey: "ship.base")
        ShipKeychain.save(key)
        hasKey = true
        message = "鍵を入れました。"
        Task { await loadCases() }
    }

    func forgetKey() {
        ShipKeychain.save("")
        hasKey = false
        cases = []
        reply = nil
        message = "鍵を消しました。"
    }

    func loadCases() async {
        guard hasKey else { return }
        do {
            cases = try await client.cases()
            if !cases.contains(where: { $0.code == code }), let first = cases.first { code = first.code }
        } catch let error as ShipLinkError {
            message = error.message
            if error == .unauthorized { hasKey = false }
        } catch {
            message = ShipLinkError.transport(String(describing: error)).message
        }
    }

    /// 座標一覧（緯度経度入りの CSV）と生データ（.ubx）を送る。系は現場の系か点の位置で決める（ExportZone）。
    func send(field: FieldModel) async {
        guard !sending else { return }                      // 送っている最中の二度押しで同じ物を二重に送らない
        guard let project = field.drawing.project else {
            message = "先にプロジェクトを作ってください。"
            return
        }
        guard ShipLink.validCode(code) else {
            message = "送り先の案件を選んでください。"
            return
        }
        let entries = ProjectStore.coordinateBookEntries(projectName: project.name, at: field.drawing.projectsRoot)
        guard !entries.isEmpty else {
            message = "座標簿に点がありません。"
            return
        }
        sending = true
        defer { sending = false }
        message = "艦へ送っています。"
        reply = nil
        let decision = ExportZone.decide(trusted: field.trustedZone, entries: entries, current: field.drawing.zone)
        let csv = Data(CoordinateDelivery.csv(entries, zone: decision.zone).utf8)
        let client = self.client
        let target = code
        do {
            let answer = try await client.sendObservations(code: target, csv: csv)
            reply = answer
            var notes = ["\(project.name) の \(entries.count) 点を \(target) へ送りました（\(PlaneZoneLabel.button(decision.zone))）。"]
            if let note = decision.note { notes.append(note) }
            if let note = answer.note { notes.append("艦: \(note)") }
            if let left = SiteScope.stagedWarning(field.stagedPoints().count) { notes.append(left) }
            let raw = await sendRawFiles(client: client, code: target, folder: field.siteRawFolder)
            if let raw { notes.append(raw) }
            message = notes.joined(separator: "\n")
        } catch let error as ShipLinkError {
            message = error.message
            if error == .unauthorized { hasKey = false }
        } catch {
            message = ShipLinkError.transport(String(describing: error)).message
        }
    }

    /// 今の現場の生データ（Documents/raw/<現場>/ の .ubx）を送る。他の現場の物は送らない。艦は同じ物を重ねない（sha256 で見る）。
    private func sendRawFiles(client: ShipClient, code: String, folder: URL) async -> String? {
        let (ubx, sidecars) = SiteScope.rawFiles(in: folder)
        guard !ubx.isEmpty else { return nil }
        // 生データの付属（同じ名前の .json＝点名・開始時刻・傾き〔IMU〕）も送る。艦が PPK の答え合わせに使う
        for file in sidecars {
            let data = await Task.detached { try? Data(contentsOf: file) }.value
            if let data, !data.isEmpty { _ = try? await client.sendRaw(code: code, filename: file.lastPathComponent, data: data) }
        }
        var sent = 0, same = 0, failed = 0
        for file in ubx {
            let data = await Task.detached { try? Data(contentsOf: file) }.value
            guard let data, !data.isEmpty else { failed += 1; continue }
            do {
                let answer = try await client.sendRaw(code: code, filename: file.lastPathComponent, data: data)
                if answer.duplicate == true { same += 1 } else { sent += 1 }
            } catch {
                failed += 1
            }
        }
        var text = "生データ: 新しく \(sent) 本"
        if same > 0 { text += "・送り済み \(same) 本" }
        if failed > 0 { text += "・送れなかった \(failed) 本（もう一度押すと送り直します）" }
        return text + "。艦が電子基準点で PPK します。"
    }
}

// MARK: - 画面
struct ShipSendPanel: View {
    @ObservedObject var field: FieldModel
    @StateObject private var sender = ShipSender()
    @State private var typedKey = ""
    @State private var scanning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("艦へ送る")
                .font(SurveyType(22, .heavy))
                .padding(.top, 20)
                .accessibilityIdentifier("section-ship")
            Text("座標と生データを艦へ送ります。標高は艦が国土地理院の公式計算で出して返します。")
                .font(SurveyType(15, .semibold))
                .foregroundStyle(SurveyColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("送る現場: \(field.drawing.project?.name ?? "未選択")")
                .font(SurveyType(17, .heavy))
                .lineLimit(1)
                .accessibilityIdentifier("ship-site")
            if let left = SiteScope.stagedWarning(field.stagedPoints().count) {
                Text(left)
                    .font(SurveyType(15, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if sender.hasKey {
                if !sender.cases.isEmpty {
                    Picker("送り先の案件", selection: $sender.code) {
                        ForEach(sender.cases) { item in
                            Text(item.code).tag(item.code)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(SurveyType(18, .heavy))
                    .accessibilityIdentifier("ship-case")
                }
                DeskTile(title: sender.sending ? "送っています" : "艦へ送る", systemImage: "paperplane.fill",
                         caption: sender.code.isEmpty ? nil : sender.code, dimmed: sender.sending,
                         identifier: "ship-send", prominent: true) {
                    Task { await sender.send(field: field) }
                }
            } else {
                DeskTile(title: "QR を読む", systemImage: "qrcode.viewfinder", caption: "艦の画面に出た鍵の QR",
                         identifier: "ship-qr", prominent: true) {
                    scanning = true
                }
                Text("読めない時は、QR の中身（https:// から）を下に貼ってください。")
                    .font(SurveyType(14, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("艦の鍵（QR の中身を https:// からそのまま貼る）", text: $typedKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(SurveyType(18, .heavy))
                    .padding(12)
                    .background(SurveyColor.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("ship-key")
                DeskTile(title: "鍵を入れる", systemImage: "key.fill", dimmed: typedKey.isEmpty, identifier: "ship-key-save") {
                    sender.saveKey(typedKey)
                    typedKey = ""
                }
            }
            if sender.sending {
                ProgressView()
            }
            if let message = sender.message {
                Text(message)
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ship-message")
            }
            if let reply = sender.reply {
                if let warning = reply.zoneWarning {
                    Text(warning)
                        .font(SurveyType(16, .heavy))
                        .foregroundStyle(SurveyColor.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(reply.rows) { row in
                    ShipRowCard(row: row)
                }
            }
            if sender.hasKey {
                Button("鍵を消す") { sender.forgetKey() }
                    .font(SurveyType(14, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ship-key-forget")
            }
        }
        .task { await sender.loadCases() }
        .fullScreenCover(isPresented: $scanning) {
            ShipQRSheet(accept: { text in
                guard ShipLink.isShipQR(text) else { return false }
                sender.saveKey(text)
                scanning = false
                return true
            }, close: { scanning = false })
        }
    }
}

/// 1点の結果。標高を一番大きく、楕円体高とジオイド高は脇に。
private struct ShipRowCard: View {
    var row: ShipObservationRow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.name)
                    .font(SurveyType(18, .heavy))
                Spacer()
                if let solution = row.solution, !solution.isEmpty {
                    Text(solution)
                        .font(SurveyType(15, .heavy))
                        .foregroundStyle(SurveyColor.muted)
                }
            }
            if let height = row.orthometricHeight {
                Text("標高 \(String(format: "%.3f", height)) m")
                    .font(SurveyType(28, .heavy))
                    .accessibilityIdentifier("ship-height-\(row.name)")
            } else {
                Text("標高は出せませんでした（楕円体高のみ）")
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(SurveyColor.amber)
            }
            if let method = row.heightMethod, method.contains("アンテナ") {
                Text("アンテナの高さです（地面に下ろしていません）。ポール高か下レーザーを設定して測り直してください。")
                    .font(SurveyType(14, .heavy))
                    .foregroundStyle(SurveyColor.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ship-antenna-\(row.name)")
            }
            if let ellipsoidal = row.ellipsoidalHeight, let geoid = row.geoidHeight {
                Text("楕円体高 \(String(format: "%.3f", ellipsoidal)) − ジオイド高 \(String(format: "%.3f", geoid))")
                    .font(SurveyType(14, .semibold))
                    .foregroundStyle(SurveyColor.muted)
            }
            HStack(spacing: 12) {
                verdict("平面", row.verdict, row.planarMillimeters)
                verdict("高さ", row.heightVerdict, row.heightMillimeters)
            }
            if let caution = row.caution, !caution.isEmpty {
                Text(caution)
                    .font(SurveyType(14, .heavy))
                    .foregroundStyle(SurveyColor.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SurveyColor.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func verdict(_ label: String, _ value: String?, _ millimeters: Double?) -> some View {
        if let value, !value.isEmpty {
            let mm = millimeters.map { String(format: " %+.0fmm", $0) } ?? ""
            Text("\(label) \(value)\(mm)")
                .font(SurveyType(15, .heavy))
                .foregroundStyle(value == "合" ? SurveyColor.blue : (value == "警告" ? SurveyColor.red : SurveyColor.muted))
        }
    }
}

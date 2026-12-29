#if canImport(SwiftUI) && canImport(ArtsAdvance) && canImport(ArtsAdvanceUI)
import SwiftUI
import ArtsAdvance
import ArtsAdvanceUI
#if canImport(Security)
import Security
#endif

/// 実サーバーか、画面確認用の合成現場を開く。接続先が無いときは設定を出す。
struct CommandTowerHost: View {
    var onLeave: () -> Void
    @State private var ready = false
    @State private var failure: String?
    @State private var showsSettings = false
    @State private var liveStore: AdvanceStore?

    var body: some View {
        Group {
            if CommandTowerPreview.requested {
                previewBody
            } else if showsSettings || !CommandTowerConnection.isConfigured {
                CommandTowerSettingsView(
                    onLeave: onLeave,
                    onConnect: {
                        showsSettings = false
                        ready = false
                        failure = nil
                        liveStore = CommandTowerConnection.makeStore()
                    }
                )
            } else if ready, let liveStore {
                AdvanceRootView(store: liveStore, onLeave: {
                    ZumenSurveyorStore.clear()
                    onLeave()
                })
                .task {
                    await watchSurveyorToken(liveStore)
                }
            } else {
                statusBody
            }
        }
        .task {
            if CommandTowerPreview.requested {
                await CommandTowerPreview.bootstrap()
                if CommandTowerPreview.store.board == nil {
                    failure = CommandTowerPreview.store.boardError ?? "ボードがありません"
                } else {
                    ready = true
                    if ProcessInfo.processInfo.arguments.contains("-snapshotCreatePreview") {
                        CommandTowerPreview.store.createSnapshot()
                    }
                }
                return
            }
            guard CommandTowerConnection.isConfigured else {
                showsSettings = true
                return
            }
            let store = liveStore ?? CommandTowerConnection.makeStore()
            liveStore = store
            await store?.open(siteID: CommandTowerConnection.siteID)
            if let token = store?.commander.client.surveyorToken, !token.isEmpty {
                ZumenSurveyorStore.token = token
            } else {
                ZumenSurveyorStore.clear()
            }
            if store?.board == nil {
                failure = store?.boardError ?? "ボードがありません"
                showsSettings = true
            } else {
                ready = true
            }
        }
    }

    private var previewBody: some View {
        Group {
            if ready {
                AdvanceRootView(store: CommandTowerPreview.store, onLeave: {
                    ZumenSurveyorStore.clear()
                    onLeave()
                })
                .task {
                    await watchSurveyorToken(CommandTowerPreview.store)
                }
            } else {
                statusBody
            }
        }
    }

    private var statusBody: some View {
        ZStack {
            Color(red: 0.80, green: 0.86, blue: 0.78).ignoresSafeArea()
            VStack(spacing: 8) {
                ProgressView()
                Text(failure ?? "現場を開いています")
                    .font(.footnote)
            }
        }
        .accessibilityIdentifier(failure == nil ? "advance-loading" : "advance-failed")
    }

    @MainActor
    private func watchSurveyorToken(_ store: AdvanceStore) async {
        while !Task.isCancelled {
            if let token = store.commander.client.surveyorToken, !token.isEmpty {
                if ZumenSurveyorStore.token != token {
                    ZumenSurveyorStore.token = token
                }
            } else if ZumenSurveyorStore.token != nil {
                ZumenSurveyorStore.clear()
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }
}

/// 司令塔の接続先。トークンは Keychain に置き、コードには書かない。
enum CommandTowerConnection {
    private static let urlKey = "arts.commandTower.url"
    private static let siteKey = "arts.commandTower.site"

    static var baseURL: String {
        get { UserDefaults.standard.string(forKey: urlKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: urlKey) }
    }

    static var siteID: String {
        get { UserDefaults.standard.string(forKey: siteKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: siteKey) }
    }

    static var isConfigured: Bool {
        URL(string: baseURL)?.scheme?.hasPrefix("http") == true && !siteID.isEmpty && !token.isEmpty
    }

    static var token: String {
        get { CommandTowerKeychain.load() }
        set { CommandTowerKeychain.save(newValue) }
    }

    @MainActor
    static func makeStore() -> AdvanceStore? {
        guard let url = URL(string: baseURL), isConfigured else { return nil }
        let saved = token
        let client = GatewayClient(
            config: GatewayConfig(baseURL: url, deviceID: "command-tower", token: { saved })
        )
        return AdvanceStore(commander: Commander(client: client), surveyor: "command-tower")
    }
}

enum CommandTowerKeychain {
    private static let service = "arts.survey.command-tower"
    private static let account = "token"

    static func save(_ token: String) {
        #if canImport(Security)
        let data = Data(token.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !token.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
        #endif
    }

    static func load() -> String {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return "" }
        return text
        #else
        return ""
        #endif
    }
}

struct CommandTowerSettingsView: View {
    var onLeave: () -> Void
    var onConnect: () -> Void
    @State private var url = CommandTowerConnection.baseURL
    @State private var site = CommandTowerConnection.siteID
    @State private var token = ""
    @State private var message = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("サーバー URL", text: $url)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("tower-url")
                TextField("現場 ID", text: $site)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("tower-site")
                SecureField("司令塔トークン", text: $token)
                    .accessibilityIdentifier("tower-token")
                if !message.isEmpty {
                    Text(message).foregroundStyle(.red)
                }
                Button("接続する") {
                    let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard URL(string: trimmedURL)?.scheme?.hasPrefix("http") == true, !trimmedSite.isEmpty else {
                        message = "サーバー URL と現場 ID を入れてください。"
                        return
                    }
                    let savedToken = trimmedToken.isEmpty ? CommandTowerConnection.token : trimmedToken
                    guard !savedToken.isEmpty else {
                        message = "司令塔トークンを入れてください。"
                        return
                    }
                    CommandTowerConnection.baseURL = trimmedURL
                    CommandTowerConnection.siteID = trimmedSite
                    CommandTowerConnection.token = savedToken
                    onConnect()
                }
                .accessibilityIdentifier("tower-connect")
                Button("現場アプリへ戻る", action: onLeave)
            }
            .navigationTitle("司令塔の接続")
            .accessibilityIdentifier("tower-settings")
        }
    }
}
#endif

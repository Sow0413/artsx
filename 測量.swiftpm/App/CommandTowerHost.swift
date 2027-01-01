#if canImport(SwiftUI) && canImport(ArtsAdvance) && canImport(ArtsAdvanceUI)
import SwiftUI
import UIKit
import ArtsAdvance
import ArtsAdvanceUI
import SurveyCore

/// 実サーバーか、画面確認用の合成現場を開く。開く前に測量士ログインを出す。
struct CommandTowerHost: View {
    var account: ArtsAccount
    var onLeave: () -> Void
    @State private var ready = false
    @State private var failure: String?
    @State private var liveStore: AdvanceStore?
    @State private var demo: CommandTowerDemoSession?
    @State private var demoEpoch = 0
    @State private var phase: LivePhase = .starting
    @State private var loginEpoch = 0

    private var demoRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerDemo")
    }

    var body: some View {
        Group {
            if CommandTowerPreview.requested {
                previewBody
            } else if let demo {
                demoBody(demo)
            } else if demoRequested {
                CommandTowerLaunchView(
                    message: failure,
                    onLeave: onLeave,
                    onDemo: { Task { await startDemo() } }
                )
            } else {
                liveBody
            }
        }
        .task {
            if demoRequested, demo == nil, !CommandTowerPreview.requested {
                await startDemo()
                return
            }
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
            await openLive()
        }
        .task(id: loginEpoch) {
            await pollLoginIfNeeded()
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        switch phase {
        case .starting:
            statusBody
        case .login:
            if let liveStore {
                CommandTowerLoginView(
                    store: liveStore.login,
                    onLeave: onLeave,
                    onDemo: { Task { await startDemo() } },
                    onReissue: {
                        Task { await reissueLogin() }
                    }
                )
            } else {
                statusBody
            }
        case .noSite:
            CommandTowerNoticeView(
                identifier: "tower-no-site",
                title: "開いている現場がありません",
                message: "この iPad がリーダーの開いている現場がありません。現場を作成してから、もう一度開いてください。",
                onLeave: onLeave,
                onDemo: { Task { await startDemo() } },
                retryTitle: nil,
                onRetry: nil
            )
        case .notice(let text, let retry):
            CommandTowerNoticeView(
                identifier: retry ? "tower-retry" : "tower-blocked",
                title: retry ? "つながりません" : "司令塔を開けません",
                message: text,
                onLeave: onLeave,
                onDemo: { Task { await startDemo() } },
                retryTitle: retry ? "もう一度" : nil,
                onRetry: retry ? { Task { await openLive() } } : nil
            )
        case .board:
            if ready, let liveStore {
                AdvanceRootView(store: liveStore, onLeave: {
                    onLeave()
                })
                .task {
                    await watchSurveyorToken(liveStore)
                }
            } else {
                statusBody
            }
        }
    }

    private func demoBody(_ session: CommandTowerDemoSession) -> some View {
        ZStack(alignment: .top) {
            AdvanceRootView(store: session.store, onLeave: {
                demo = nil
                onLeave()
            })
            .id(demoEpoch)
            HStack(spacing: 8) {
                Text("デモ")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(Color.white)
                    .background(Color(red: 16 / 255, green: 20 / 255, blue: 26 / 255).opacity(0.94), in: Capsule())
                    .accessibilityIdentifier("demo-banner")
                Button("最初からやり直す") {
                    Task { await restartDemo() }
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(Color.white)
                .background(Color(red: 16 / 255, green: 20 / 255, blue: 26 / 255).opacity(0.94), in: Capsule())
                .accessibilityIdentifier("demo-reset")
                Spacer(minLength: 0)
            }
            .padding(.top, 8)
            .padding(.leading, 72)
        }
        .task(id: demoEpoch) {
            if ProcessInfo.processInfo.arguments.contains("-commandTowerDemoStill") {
                session.ingest()
                return
            }
            while !Task.isCancelled {
                session.ingest()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    @MainActor
    private func startDemo() async {
        let session = CommandTowerDemoSession()
        await session.bootstrap()
        if session.store.board == nil {
            failure = session.store.boardError ?? "デモを開けません"
            demo = nil
            phase = .notice(failure ?? "デモを開けません", retry: false)
            return
        }
        demo = session
        demoEpoch += 1
        ready = true
        failure = nil
    }

    @MainActor
    private func restartDemo() async {
        guard let demo else { return }
        await demo.reset()
        demoEpoch += 1
    }

    private var previewBody: some View {
        Group {
            if ready {
                AdvanceRootView(store: CommandTowerPreview.store, onLeave: {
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(failure == nil ? "advance-loading" : "advance-failed")
    }

    @MainActor
    private func openLive() async {
        phase = .starting
        failure = nil
        ready = false
        if CommandTowerConnectMock.requested {
            CommandTowerConnectMock.reset()
            if CommandTowerConnectMock.restore {
                ZumenSurveyorStore.token = CommandTowerConnectMock.surveyorToken
            } else {
                ZumenSurveyorStore.clear()
            }
        }
        guard let store = CommandTowerConnection.makeStore(account: account) else {
            phase = .notice("この iPad の端末登録がまだです。通信できる状態でアプリを開き直してください。", retry: true)
            return
        }
        liveStore = store
        if let saved = ZumenSurveyorStore.token, !saved.isEmpty {
            store.commander.client.surveyorToken = saved
            await resumeAfterLogin(store)
            return
        }
        await beginLogin(store)
    }

    @MainActor
    private func beginLogin(_ store: AdvanceStore) async {
        store.commander.client.surveyorToken = nil
        await store.login.start()
        phase = .login
        loginEpoch += 1
    }

    @MainActor
    private func reissueLogin() async {
        guard let liveStore else { return }
        await liveStore.login.start()
        loginEpoch += 1
    }

    @MainActor
    private func pollLoginIfNeeded() async {
        guard phase == .login, let store = liveStore else { return }
        while !Task.isCancelled, phase == .login {
            await store.login.poll()
            if case .loggedIn = store.login.state {
                if let token = store.commander.client.surveyorToken, !token.isEmpty {
                    ZumenSurveyorStore.token = token
                }
                await resumeAfterLogin(store)
                return
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    @MainActor
    private func resumeAfterLogin(_ store: AdvanceStore) async {
        let hadToken = !(store.commander.client.surveyorToken ?? "").isEmpty
        do {
            let me = CommandTowerMe.parse(try await store.commander.me())
            switch CommandTowerResumeCheck.decide(hadToken: hadToken, me: me) {
            case .needLogin:
                ZumenSurveyorStore.clear()
                store.commander.client.surveyorToken = nil
                await beginLogin(store)
            case .noSite:
                phase = .noSite
            case .open(let siteID):
                CommandTowerConnection.rememberSite(siteID)
                await store.open(siteID: siteID)
                if store.board == nil {
                    if let error = store.boardError, error.contains("測量士のログイン") {
                        ZumenSurveyorStore.clear()
                        store.commander.client.surveyorToken = nil
                        await beginLogin(store)
                    } else {
                        phase = .notice(store.boardError ?? "ボードがありません", retry: true)
                    }
                } else {
                    ready = true
                    phase = .board
                }
            case .retry(let message):
                phase = .notice(message, retry: true)
            }
        } catch {
            switch CommandTowerResumeCheck.decide(hadToken: hadToken, error: error) {
            case .needLogin:
                ZumenSurveyorStore.clear()
                store.commander.client.surveyorToken = nil
                await beginLogin(store)
            case .retry(let message):
                phase = .notice(message, retry: true)
            default:
                phase = .notice(advanceMessage(error), retry: true)
            }
        }
    }

    @MainActor
    private func watchSurveyorToken(_ store: AdvanceStore) async {
        while !Task.isCancelled {
            if let token = store.commander.client.surveyorToken, !token.isEmpty {
                if ZumenSurveyorStore.token != token {
                    ZumenSurveyorStore.token = token
                }
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }
}

private enum LivePhase: Equatable {
    case starting
    case login
    case noSite
    case notice(String, retry: Bool)
    case board
}

/// 司令塔の接続。iPad 自身の端末IDと鍵、組み込みのサーバーURLを使う。
enum CommandTowerConnection {
    private static let siteKey = "arts.commandTower.site"

    static var siteID: String {
        UserDefaults.standard.string(forKey: siteKey) ?? ""
    }

    static func rememberSite(_ id: String) {
        UserDefaults.standard.set(id, forKey: siteKey)
    }

    @MainActor
    static func makeStore(account: ArtsAccount) -> AdvanceStore? {
        if CommandTowerConnectMock.requested {
            guard let url = CommandTowerConnect.fieldBaseURL("https://\(CommandTowerConnectMock.host)") else { return nil }
            let client = GatewayClient(
                config: CommandTowerConnect.config(
                    baseURL: url,
                    deviceID: CommandTowerConnectMock.deviceID,
                    token: { CommandTowerConnectMock.deviceToken }
                ),
                session: CommandTowerConnectMock.session
            )
            if let saved = ZumenSurveyorStore.token { client.surveyorToken = saved }
            return AdvanceStore(commander: Commander(client: client), surveyor: CommandTowerConnectMock.deviceID)
        }
        guard let identity = account.identity,
              let url = CommandTowerConnect.fieldBaseURL(account.base) else { return nil }
        let deviceID = identity.deviceId
        let token = identity.token
        let client = GatewayClient(
            config: CommandTowerConnect.config(baseURL: url, deviceID: deviceID, token: { token })
        )
        if let saved = ZumenSurveyorStore.token { client.surveyorToken = saved }
        return AdvanceStore(commander: Commander(client: client), surveyor: deviceID)
    }
}

struct CommandTowerLaunchView: View {
    var message: String?
    var onLeave: () -> Void
    var onDemo: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let message, !message.isEmpty {
                    Text(message).foregroundStyle(.red)
                }
                Button("デモを見る", action: onDemo)
                    .accessibilityIdentifier("tower-demo")
                Button("現場アプリへ戻る", action: onLeave)
                    .accessibilityIdentifier("tower-leave")
            }
            .padding(24)
            .navigationTitle("司令塔")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-launch")
    }
}

struct CommandTowerLoginView: View {
    let store: SurveyorLoginStore
    var onLeave: () -> Void
    var onDemo: () -> Void
    var onReissue: () -> Void
    @State private var tick = 0

    var body: some View {
        let _ = tick
        NavigationStack {
            VStack(spacing: 16) {
                Text("測量士ログイン")
                    .font(.title2.weight(.bold))
                if let payload = store.payload, let image = ArtsQRImage.render(payload) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 280, maxHeight: 280)
                        .accessibilityIdentifier("tower-login-qr")
                        .accessibilityLabel("測量士ログインの QR")
                }
                Text(store.statusText)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("tower-login-status")
                if case .expired = store.state {
                    Button("QR を出し直す", action: onReissue)
                        .accessibilityIdentifier("tower-login-reissue")
                }
                if let message = store.message, !message.isEmpty {
                    Text(message).foregroundStyle(.red)
                }
                Button("デモを見る", action: onDemo)
                    .accessibilityIdentifier("tower-demo")
                Button("現場アプリへ戻る", action: onLeave)
                    .accessibilityIdentifier("tower-leave")
            }
            .padding(24)
            .navigationTitle("司令塔")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-login")
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                tick += 1
            }
        }
    }
}

struct CommandTowerNoticeView: View {
    var identifier: String
    var title: String
    var message: String
    var onLeave: () -> Void
    var onDemo: () -> Void
    var retryTitle: String?
    var onRetry: (() -> Void)?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .accessibilityIdentifier("\(identifier)-title")
                Text(message)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("\(identifier)-message")
                if let retryTitle, let onRetry {
                    Button(retryTitle, action: onRetry)
                        .accessibilityIdentifier("tower-retry-button")
                }
                Button("デモを見る", action: onDemo)
                    .accessibilityIdentifier("tower-demo")
                Button("現場アプリへ戻る", action: onLeave)
                    .accessibilityIdentifier("tower-leave")
            }
            .padding(24)
            .navigationTitle("司令塔")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}
#endif

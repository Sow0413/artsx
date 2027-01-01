import SwiftUI
import SurveyCore
#if canImport(UIKit)
import UIKit
#endif

@main
struct SurveyApp: App {
    private let environment = AppEnvironment.live()
    @StateObject private var billing: BillingController
    @StateObject private var account: ArtsAccountModel

    init() {
        let billing = BillingController()
        let account = ArtsAccountModel(gate: billing.gate)
        billing.account = account
        _billing = StateObject(wrappedValue: billing)
        _account = StateObject(wrappedValue: account)
    }

    var body: some Scene {
        WindowGroup {
            AppShell(
                source: environment.source,
                tiles: environment.tiles,
                packDirectory: environment.packs,
                controlPoints: environment.points,
                controlPointNotice: environment.notice,
                siteDirectory: environment.site
            )
            .environmentObject(billing)
            .environmentObject(account)
            .task { await account.start() }
        }
    }
}

/// 現場アプリはそのまま。iPad だけ司令塔へ入り、Advance の権利で開く。
struct AppShell: View {
    @EnvironmentObject private var billing: BillingController
    @EnvironmentObject private var account: ArtsAccountModel
    @Environment(\.scenePhase) private var scenePhase
    let source: any PositionSource
    let tiles: TileStore
    let packDirectory: URL
    var controlPoints: [ControlPoint] = []
    var controlPointNotice: String? = nil
    let siteDirectory: URL

    @State private var showsCommandTower = false
    @State private var showsPaywall = false
    @State private var checkingAccess = false
    @State private var incomingSnapshotURL: URL?
    @State private var showsLoginPreview = false

    var body: some View {
        Group {
            #if canImport(ArtsAdvanceUI)
            if showsCommandTower {
                CommandTowerHost(account: account.account) {
                    showsCommandTower = false
                }
            } else {
                fieldRoot
            }
            #else
            fieldRoot
            #endif
        }
        .sheet(isPresented: $showsPaywall) {
            PaywallView()
        }
        .sheet(isPresented: $showsLoginPreview) {
            ArtsQRReadSheet()
                .environmentObject(account)
        }
        .task {
            await billing.refreshStoreEntitlement()
            await openPreviewIfRequested()
            if LoginApprovePreview.kind != nil {
                showsLoginPreview = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await billing.refreshStoreEntitlement() }
            }
        }
        .onChange(of: billing.storePlan) { _, plan in
            if showsPaywall, plan == .advance, isPad {
                showsPaywall = false
                showsCommandTower = true
            }
        }
    }

    private var fieldRoot: some View {
        RootView(
            source: source,
            tiles: tiles,
            packDirectory: packDirectory,
            controlPoints: controlPoints,
            controlPointNotice: controlPointNotice,
            siteDirectory: siteDirectory,
            account: account.account,
            onOpenCommandTower: isPad ? { Task { await openCommandTower() } } : nil,
            incomingSnapshotURL: incomingSnapshotURL
        )
        .onOpenURL { url in
            guard isSnapshotFile(url) else { return }
            showsCommandTower = false
            incomingSnapshotURL = url
        }
    }

    private func isSnapshotFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "artsxsnap"
    }

    private var isPad: Bool {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    private func openPreviewIfRequested() async {
        #if canImport(ArtsAdvanceUI)
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-commandTowerPreview") || args.contains("-commandTowerDemo") || args.contains("-commandTowerConnectMock") else { return }
        await openCommandTower()
        #endif
    }

    private func openCommandTower() async {
        guard isPad, !checkingAccess else { return }
        checkingAccess = true
        defer { checkingAccess = false }
        if billing.gate.enforced {
            await billing.activate()
        }
        if billing.allowsCommander() {
            showsCommandTower = true
        } else {
            showsPaywall = true
        }
    }
}

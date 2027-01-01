import Combine
import Foundation
import SwiftUI
import SurveyCore
#if canImport(ArtsAdvance)
import ArtsAdvance
#endif

#if !SURVEY_PLAYGROUND && canImport(AVFoundation)
import AVFoundation
#endif

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var field: FieldModel
    #if canImport(ArtsAdvance)
    @StateObject private var childWatch: ChildQueueWatcher
    #endif
    @StateObject private var appearance = SurveyAppearance()
    @State private var showsDrawingImport = false
    @State private var showsSnapshotReceive = false
    var onOpenCommandTower: (() -> Void)? = nil
    var incomingSnapshotURL: URL? = nil

    init(
        source: any PositionSource,
        tiles: TileStore,
        packDirectory: URL,
        controlPoints: [ControlPoint] = [],
        controlPointNotice: String? = nil,
        siteDirectory: URL,
        account: ArtsAccount,
        onOpenCommandTower: (() -> Void)? = nil,
        incomingSnapshotURL: URL? = nil
    ) {
        self.onOpenCommandTower = onOpenCommandTower
        self.incomingSnapshotURL = incomingSnapshotURL
        let model = FieldModel(
            source: source,
            tiles: tiles,
            packDirectory: packDirectory,
            controlPoints: controlPoints,
            controlPointNotice: controlPointNotice,
            siteDirectory: siteDirectory
        )
        _field = StateObject(wrappedValue: model)
        #if canImport(ArtsAdvance)
        _childWatch = StateObject(wrappedValue: ChildQueueWatcher(account: account, field: model))
        #endif
    }

    var body: some View {
        let _ = SurveyColor.install(appearance.outdoor)
        VStack(spacing: 0) {
            if field.extras.mesh {
                MeshRelayStatus(field: field)
            }
            if field.extras.sharesLocation {
                LocationShareBanner(field: field)
            }
            if field.gnssState == .connecting || field.gnssState == .reconnecting {
                Text(field.gnssState.label)
                    .font(SurveyType(14, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }
            if field.tab != .seat, field.tab != .map {
                AccuracyBadgeView(
                    badge: field.badge,
                    stage: field.stageTransition.stage,
                    compact: field.tab == .measure || field.tab == .export
                )
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 8)
            }
            if field.tab != .seat, field.tab != .map, let correction = field.correctionStore.active {
                CorrectionStatusBar(correction: correction)
            }
            if field.tab != .seat, field.tab != .map, let progress = field.benchmarkProgressLabel {
                Text(progress)
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            ZStack {
                MapTabView(field: field, appearance: appearance, showsDrawingImport: $showsDrawingImport, onOpenCommandTower: onOpenCommandTower)
                    .opacity(field.tab == .map ? 1 : 0)
                    .allowsHitTesting(field.tab == .map)
                    .accessibilityElement(children: field.tab == .map ? .contain : .ignore)
                    .accessibilityHidden(field.tab != .map)
                if field.tab == .drawing {
                    DrawingTabView(field: field, drawing: field.drawing)
                } else if field.tab == .measure {
                    MeasureLogView(field: field)
                } else if field.tab == .export {
                    ExportTabView(field: field)
                } else if field.tab == .seat {
                    OperatorView(field: field, drawing: field.drawing)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !SurveyBuild.basicMode {
                themeButton
            }
            if field.tab != .seat {
                SurveyTabBar(selection: $field.tab)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SurveyColor.background.ignoresSafeArea())
        .environment(\.surveyOutdoor, appearance.outdoor)
        .preferredColorScheme(appearance.outdoor ? .light : .dark)
        .background {
            if !SurveyBuild.basicMode {
                OperationKeyCommands(field: field)
            }
            StakeoutSpeaker(field: field)
            if field.operation.level == .skilled, field.operation.eyesFree {
                VolumeSliderHost()
                    .frame(width: 1, height: 1)
                    .offset(x: -2000)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onAppear {
            field.start()
            field.setSightForeground(scenePhase == .active)
            #if canImport(ArtsAdvance)
            childWatch.start()
            #endif
            syncVolume()
            #if canImport(ArtsAdvance)
            if SnapshotReceiveLaunch.requested || incomingSnapshotURL != nil {
                showsSnapshotReceive = true
            }
            #endif
        }
        .onChange(of: incomingSnapshotURL) { _, url in
            if url != nil { showsSnapshotReceive = true }
        }
        #if canImport(ArtsAdvance)
        .sheet(isPresented: $showsSnapshotReceive) {
            SnapshotReceiveView(field: field, incomingURL: incomingSnapshotURL) {
                showsSnapshotReceive = false
            }
        }
        #endif
        .onDisappear {
            #if canImport(ArtsAdvance)
            childWatch.stop()
            #endif
            field.stop()
            VolumeConfirmWatcher.stop()
        }
        #if canImport(ArtsAdvance)
        .onChange(of: field.reading) { _, reading in
            childWatch.feed(reading.position, paused: field.sharePaused)
        }
        .environmentObject(childWatch)
        #endif
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                field.resumeGNSS()
                #if canImport(ArtsAdvance)
                childWatch.becameActive()
                #endif
            } else {
                field.pauseGNSS()
                field.endRawCapture()
            }
            field.setSightForeground(phase == .active)
            syncVolume()
        }
        .onChange(of: field.operation.level) { _, _ in syncVolume() }
        .onChange(of: field.operation.eyesFree) { _, _ in syncVolume() }
        .onReceive(NotificationCenter.default.publisher(for: .surveyConfirmObservation)) { _ in
            field.consumePendingConfirm()
        }
        .modifier(MeshPresenceWatcher(field: field))
        .sheet(isPresented: $showsDrawingImport) {
            NavigationStack {
                SheetImportPage(field: field) {
                    showsDrawingImport = false
                }
                .navigationTitle("図面を読み込む")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { showsDrawingImport = false }
                    }
                }
            }
        }
        .sheet(isPresented: $field.showsPrivacy) {
            LocationPrivacySheet(field: field)
        }
        .sheet(isPresented: $field.showsExtras) {
            ExtraSettingsSheet(field: field)
        }
        .sheet(isPresented: $field.showsToolOrder) {
            ToolOrderSheet(field: field)
        }
        .sheet(isPresented: $field.showsStature) {
            StatureSheet(field: field)
        }
        .sheet(isPresented: $field.asksStature) {
            StatureAskSheet(field: field)
        }
        .sheet(isPresented: $field.showsCrosshair) {
            CrosshairSheet(field: field)
        }
        .sheet(isPresented: $field.showsBatter) {
            BatterSheet(field: field, drawing: field.drawing)
        }
        .sheet(isPresented: $field.showsPace) {
            PaceSheet(field: field)
        }
        .sheet(isPresented: $field.showsARStakeout) {
            ARStakeoutSheet(field: field)
        }
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        .sheet(isPresented: $field.showsR10Tilt, onDismiss: { field.closeR10Tilt() }) {
            R10TiltSheet(field: field)
        }
        .sheet(isPresented: $field.showsRTK) {
            if let session = field.rtkSession {
                RTKSettingsView(
                    session: session,
                    siteDirectory: field.siteDirectory,
                    latitude: field.reading.position?.latitudeDegrees,
                    longitude: field.reading.position?.longitudeDegrees
                )
            }
        }
        .onChange(of: field.showsRTK) { _, showing in
            if !showing { field.resumeGNSS() }
        }
        #endif
    }

    private func syncVolume() {
        if field.operation.level == .skilled, field.operation.eyesFree, scenePhase == .active {
            VolumeConfirmWatcher.start {
                field.receiveOperation(.volumeUp)
            }
        } else {
            VolumeConfirmWatcher.stop()
        }
    }

    private var themeButton: some View {
        Button(action: appearance.cycle) {
            Text(appearance.label)
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints)
                .background(appearance.outdoor ? SurveyColor.color(OutdoorContrast.yellow) : SurveyColor.card)
                .foregroundStyle(appearance.outdoor ? SurveyColor.color(OutdoorContrast.black) : SurveyColor.text)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
                )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .accessibilityLabel(appearance.label)
    }
}

/// 地図と図面で、画面の上を前にした方向が変わったときだけ読む。オペ画面では読まない。実機の声は未確認。
private struct StakeoutSpeaker: View {
    @ObservedObject var field: FieldModel
    @State private var spoken = ""

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: phrase) { _, next in
                if let utterance = field.stakeoutUtterance, utterance.mode != field.stakeoutSpeechMode {
                    field.stakeoutSpeechMode = utterance.mode
                }
                guard field.tab == .map || field.tab == .drawing else { return }
                guard let next, next != spoken else {
                    if next == nil { StakeoutVoice.stop() }
                    return
                }
                spoken = next
                StakeoutVoice.say(field.stakeoutUtterance?.speech ?? next)
            }
            .onChange(of: field.tab) { _, tab in
                if tab == .seat {
                    spoken = ""
                    StakeoutVoice.stop()
                }
            }
    }

    private var phrase: String? {
        guard field.tab == .map || field.tab == .drawing else { return nil }
        return field.stakeoutUtterance?.directionKey
    }
}

enum StakeoutVoice {
    static func say(_ text: String) {
        #if !SURVEY_PLAYGROUND && canImport(AVFoundation)
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        utterance.rate = 0.5
        speaker.speak(utterance)
        #else
        _ = text
        #endif
    }

    static func stop() {
        #if !SURVEY_PLAYGROUND && canImport(AVFoundation)
        speaker.stopSpeaking(at: .immediate)
        #endif
    }

    #if !SURVEY_PLAYGROUND && canImport(AVFoundation)
    private static let speaker = AVSpeechSynthesizer()
    #endif
}

enum AppEnvironment {
    static func live() -> (source: any PositionSource, tiles: TileStore, packs: URL, points: [ControlPoint], notice: String?, site: URL) {
        let directories = directories(inTemporary: false)
        let tiles = TileStore(packDirectory: directories.packs, cacheDirectory: directories.cache)
        let loaded = ControlPointLoader.load(siteDirectory: directories.site)
        // 既定はセッション内の iPhone 単独。RTK は設定するまで位置の出どころが変わらない。
        // Playgrounds では CoreBluetooth の受信機をコンパイルしない。
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        let source: any PositionSource = RTKPositionSession()
        #else
        let source: any PositionSource = CoreLocationPositionSource()
        #endif
        return (source, tiles, directories.packs, loaded.points, loaded.notice, directories.site)
    }

    static func preview(source: any PositionSource) -> (source: any PositionSource, tiles: TileStore, packs: URL, points: [ControlPoint], notice: String?, site: URL) {
        let directories = directories(inTemporary: true)
        let tiles = TileStore(
            packDirectory: directories.packs,
            cacheDirectory: directories.cache,
            network: PreviewTileSource()
        )
        let loaded = ControlPointLoader.load(siteDirectory: directories.site)
        return (source, tiles, directories.packs, loaded.points, loaded.notice, directories.site)
    }

    private static func directories(inTemporary: Bool) -> (packs: URL, cache: URL, site: URL) {
        let manager = FileManager.default
        let base: URL
        if inTemporary {
            base = manager.temporaryDirectory.appendingPathComponent("survey-preview-\(UUID().uuidString)", isDirectory: true)
        } else {
            base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        }
        let packs = base.appendingPathComponent("BaseMapPacks", isDirectory: true)
        let site = base.appendingPathComponent("SitePack", isDirectory: true)
        let cache = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(inTemporary ? "GSITileCache-\(UUID().uuidString)" : "GSITileCache", isDirectory: true)
        try? manager.createDirectory(at: packs, withIntermediateDirectories: true)
        try? manager.createDirectory(at: site, withIntermediateDirectories: true)
        try? manager.createDirectory(at: cache, withIntermediateDirectories: true)
        return (packs, cache, site)
    }
}

private struct PreviewTileSource: TileFetching {
    func fetch(_ tile: TileID) async throws -> Data {
        throw TileError.notFound(tile)
    }
}

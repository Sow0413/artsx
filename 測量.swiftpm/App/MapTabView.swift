import SwiftUI
import SurveyCore

private struct MapControlsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MapTabView: View {
    @ObservedObject var field: FieldModel
    @ObservedObject var appearance: SurveyAppearance
    @State private var controlsHeight: CGFloat = 128

    var body: some View {
        GeometryReader { geo in
            let top = max(geo.safeAreaInsets.top, 54)
            let bottom = max(geo.safeAreaInsets.bottom, 21)
            let controlsLimit = min(controlsHeight, max(96, geo.size.height * 0.28))
            ZStack {
                SurveyMapView(field: field)
                safetyRims
                VStack(spacing: 6) {
                    topChrome
                        .padding(.top, top + 4)
                    Spacer(minLength: 0)
                        .allowsHitTesting(false)
                    bottomChrome(limit: controlsLimit)
                    SurveyTabBar(selection: $field.tab)
                        .padding(.bottom, max(bottom, 6))
                }
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .sheet(isPresented: $field.showsIncidentStats) {
            IncidentStatsSheet(field: field)
        }
        .sheet(isPresented: $field.showsDisaster) {
            DisasterSheet(field: field)
        }
    }

    private var safetyRims: some View {
        ZStack {
            if !SurveyBuild.basicMode, field.extras.proximity {
                SafetyWash(level: field.crew.worst)
            }
            if !SurveyBuild.basicMode, field.extras.fall {
                ThreatRim(cues: [], fall: field.crew.fallCue)
            }
            if !SurveyBuild.basicMode, field.extras.pushToTalk {
                TalkRim(pointer: field.talkPointer)
            }
            if !SurveyBuild.basicMode, field.extras.sos {
                SOSRim(pointer: field.sosPointer)
            }
        }
        .allowsHitTesting(false)
    }

    private var topChrome: some View {
        VStack(alignment: .leading, spacing: 6) {
            if field.extras.mesh {
                MeshRelayStatus(field: field)
            }
            if field.extras.sharesLocation {
                LocationShareBanner(field: field)
            }
            if field.gnssState == .connecting || field.gnssState == .reconnecting {
                Text(field.gnssState.label)
                    .font(SurveyType(12, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 28)
                    .mapGlassPlate(corner: 8)
            }
            if field.tab != .seat {
                AccuracyBadgeView(badge: field.badge, stage: field.stageTransition.stage, compact: true)
            }
            if !SurveyBuild.basicMode, let correction = field.correctionStore.active {
                CorrectionStatusBar(correction: correction)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .mapGlassPlate(corner: 8)
            }
            if !SurveyBuild.basicMode, let progress = field.benchmarkProgressLabel {
                Text(progress)
                    .font(SurveyType(13, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .padding(.horizontal, 8)
                    .mapGlassPlate(corner: 8)
            }
            if !SurveyBuild.basicMode {
                WorkBar(field: field)
            }
            if !SurveyBuild.basicMode, let guide = field.stakeoutGuide {
                VStack(alignment: .leading, spacing: 1) {
                    Text(guide.speech)
                        .font(SurveyType(22, .heavy))
                        .minimumScaleFactor(0.5)
                        .lineLimit(2)
                    if let detail = guide.detail {
                        Text(detail)
                            .font(SurveyType(15, .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
                .foregroundStyle(SurveyColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .mapGlassPlate(corner: 10)
                .accessibilityElement(children: .combine)
            }
            if !SurveyBuild.basicMode,
               let station = field.drawing.operatorGuide(at: field.navigationReading.position)?.line,
               field.drawing.stationLine != nil {
                Text(station)
                    .font(SurveyType(20, .heavy))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .foregroundStyle(SurveyColor.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .mapGlassPlate(corner: 10)
            }
            if !SurveyBuild.basicMode, field.extras.proximity {
                SafetyBanner(crew: field.crew) {
                    field.recordIncident(trigger: .manual)
                }
            }
            if !SurveyBuild.basicMode, field.extras.fall {
                FallBanner(fall: field.fall, incoming: field.crew.fallSpeech) {
                    field.cancelFall()
                }
            }
            if !SurveyBuild.basicMode, field.extras.firstResponse {
                FirstResponseCard(field: field)
            }
            if !SurveyBuild.basicMode, field.extras.sos {
                SOSControl(field: field)
            }
            if !SurveyBuild.basicMode, field.extras.recordsIncidents {
                IncidentTray(field: field)
            }
            controlRow
            if !SurveyBuild.basicMode, field.extras.disaster, field.disasterMode {
                Text("災害派遣。圏外のまま、近くの端末へ中継します。")
                    .font(SurveyType(12, .heavy))
                    .foregroundStyle(SurveyColor.onAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(SurveyColor.redBackground.opacity(0.92), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if !SurveyBuild.basicMode, field.enclosingBook {
                enclosureBanner
            } else if field.drawing.pick == .mapPoint {
                mapPickBanner
            }
            if let line = field.basicStakeoutLine {
                Text(line)
                    .font(SurveyType(14, .heavy))
                    .foregroundStyle(SurveyColor.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .mapGlassPlate(corner: 8)
                    .accessibilityIdentifier("stakeout-guide")
            }
            if SurveyBuild.basicMode, field.tab == .map, let message = field.captureMessage {
                Text(message)
                    .font(SurveyType(12, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .mapGlassPlate(corner: 8)
                    .accessibilityIdentifier("gcp-saved")
            }
        }
        .padding(.horizontal, 8)
    }

    private var controlRow: some View {
        HStack(alignment: .center, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    controlPills
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: MapChromeMetrics.tap + 2)
            RecenterButton(following: field.followUser) {
                field.recenter()
            }
        }
    }

    @ViewBuilder
    private var controlPills: some View {
        if !SurveyBuild.basicMode {
            ExtraEntryButton {
                field.showsExtras = true
            }
        }
        #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
        if field.rtkSession != nil {
            RTKEntryButton {
                field.openRTK()
            }
        }
        #endif
        MapPill(
            title: appearance.compactLabel,
            fill: appearance.outdoor ? SurveyColor.color(OutdoorContrast.yellow).opacity(0.92) : SurveyColor.mapGlass,
            ink: appearance.outdoor ? SurveyColor.color(OutdoorContrast.black) : SurveyColor.text,
            action: appearance.cycle
        )
        .accessibilityIdentifier("theme-toggle")
        .accessibilityLabel(appearance.label)
        if SurveyBuild.basicMode {
            MapPill(title: "GCPを残す") {
                _ = field.recordControlPoint()
            }
            .accessibilityIdentifier("basic-gcp")
        }
        if !SurveyBuild.basicMode, field.extras.pushToTalk {
            MapPill(
                title: field.radio.spaceAudio ? "定位オン" : "定位",
                fill: field.radio.spaceAudio ? SurveyColor.amberBackground : SurveyColor.mapGlass,
                ink: field.radio.spaceAudio ? SurveyColor.amber : SurveyColor.text
            ) {
                field.radio.setSpaceAudio(!field.radio.spaceAudio)
            }
            .accessibilityLabel(field.radio.spaceAudio ? "音声の方向定位オン" : "音声の方向定位オフ")
        }
        if !SurveyBuild.basicMode, field.extras.disaster {
            MapPill(
                title: "災害",
                fill: field.disasterMode ? SurveyColor.red : SurveyColor.mapGlass,
                ink: field.disasterMode ? Color.white : SurveyColor.text
            ) {
                field.showsDisaster = true
            }
        }
        if !SurveyBuild.basicMode, field.extras.stats || field.extras.accidentReport {
            MapPill(
                title: field.extras.stats ? "統計" : "事故報告",
                fill: field.showIncidentHeat ? SurveyColor.red : SurveyColor.mapGlass,
                ink: field.showIncidentHeat ? Color.white : SurveyColor.text
            ) {
                field.showsIncidentStats = true
            }
        }
        if !SurveyBuild.basicMode {
            Text(reachCaption)
                .font(SurveyType(12, .heavy))
                .foregroundStyle(SurveyColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(minHeight: MapChromeMetrics.tap)
                .mapGlassPlate()
        }
    }

    private func bottomChrome(limit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            AttributionLabel()
                .padding(.leading, 8)
            ScrollView {
                scrollingChrome
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: MapControlsHeightKey.self, value: proxy.size.height)
                        }
                    }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: limit)
            .onPreferenceChange(MapControlsHeightKey.self) { next in
                guard next > 1, abs(next - controlsHeight) > 0.5 else { return }
                controlsHeight = next
            }
            .accessibilityIdentifier("map-controls")
        }
    }

    private var reachCaption: String {
        let meters = String(format: field.drawing.machinePresetID == nil ? "%.1f" : "%.0f", field.drawing.machineRadiusMeters)
        if let id = field.drawing.machinePresetID, let preset = MachineCatalog.named(id) {
            return "作業半径 \(meters)m（\(preset.label)・目安）"
        }
        return "作業半径 \(meters)m"
    }

    private var scrollingChrome: some View {
        VStack(spacing: 8) {
            if !SurveyBuild.basicMode, field.selectedControlPoint != nil || field.benchmark != nil {
                BenchmarkCard(field: field)
                    .frame(maxHeight: 460)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if !SurveyBuild.basicMode {
                    BenchmarkHint(
                        notice: field.controlPointNotice,
                        loadedCount: field.controlPoints.count,
                        visibleCount: field.visibleControlPoints.count
                    )
                    DownloadBar(
                        message: field.downloadMessage,
                        isDownloading: field.isDownloading,
                        onSave: field.downloadVisibleArea,
                        onCancel: field.cancelDownload
                    )
                }
                LocationPanel(
                    reading: field.navigationReading,
                    note: field.navigationNote,
                    statureNotice: SurveyBuild.basicMode ? nil : field.statureNotice,
                    onStature: SurveyBuild.basicMode ? nil : { field.showsStature = true },
                    showsLevel: !SurveyBuild.basicMode && field.stature.style == .sight,
                    levelTilt: field.sightTiltRadians
                )
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !SurveyBuild.basicMode {
                    toolButton("水準器") { field.showsCrosshair = true }
                    toolButton("丁張") { field.showsBatter = true }
                    toolButton("AR位置出し") { field.showsARStakeout = true }
                    toolButton("歩測") { field.showsPace = true }
                    captureButton
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: 640)
    }

    private func toolButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: 560, minHeight: OutdoorContrast.primaryPoints)
                .frame(maxWidth: .infinity)
                .background(SurveyColor.blue)
                .foregroundStyle(SurveyColor.onAccent)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var enclosureBanner: some View {
        HStack(spacing: 8) {
            Text("見えている範囲で座標簿を絞る")
                .font(SurveyType(13, .heavy))
                .foregroundStyle(SurveyColor.text)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("この範囲") { field.confirmBookEnclosure() }
                .font(SurveyType(13, .heavy))
                .foregroundStyle(SurveyColor.green)
                .frame(minHeight: MapChromeMetrics.tap)
            Button("やめる") { field.cancelBookEnclosure() }
                .font(SurveyType(13, .heavy))
                .foregroundStyle(SurveyColor.text)
                .frame(minHeight: MapChromeMetrics.tap)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .mapGlassPlate(corner: 10)
    }

    private var mapPickBanner: some View {
        HStack(spacing: 8) {
            Text("図面の点に対応する場所をタップ")
                .font(SurveyType(13, .heavy))
                .foregroundStyle(SurveyColor.text)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("戻る") { field.cancelDrawingMapPick() }
                .font(SurveyType(14, .heavy))
                .foregroundStyle(SurveyColor.text)
                .frame(minHeight: MapChromeMetrics.tap)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(SurveyColor.amberBackground.opacity(0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var captureButton: some View {
        OperationBar(field: field, showsSkill: false, compact: true)
    }
}

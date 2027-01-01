import SwiftUI
import UIKit
import SurveyCore

private struct MapChromeHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MapTabView: View {
    @ObservedObject var field: FieldModel
    @ObservedObject var appearance: SurveyAppearance
    @EnvironmentObject private var billing: BillingController
    @Binding var showsDrawingImport: Bool
    var onOpenCommandTower: (() -> Void)? = nil
    @State private var chromeHeight: CGFloat = 0
    /// 地図の測点名の一覧は押した時だけ開く（常に出すと地図を隠す。2026-12-21 captain）。
    @State private var showsSiteNames = false
    @State private var showsPaywall = false
    @State private var stakeoutFolded = false
    @State private var stakeKeepPressed = false

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                if field.tab == .map {
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        HStack(alignment: .center, spacing: 8) {
                            AccuracyBadgeView(badge: field.badge, stage: field.stageTransition.stage, compact: true)
                                .frame(maxWidth: .infinity)
                            if SurveyBuild.basicMode {
                                siteStatusChip
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("map-status-row")
                    } else {
                        AccuracyBadgeView(badge: field.badge, stage: field.stageTransition.stage, compact: true)
                            .padding(.horizontal, 8)
                            .padding(.top, 4)
                    }
                    if SurveyBuild.basicMode, let message = field.coordinateMessage {
                        Text(message)
                            .font(SurveyType(13, .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .foregroundStyle(SurveyColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .mapGlassPlate(corner: 8)
                            .padding(.horizontal, 8)
                            .accessibilityIdentifier("coordinate-result")
                    }
                }
                if let status = field.uiTestDrawingStatus {
                    Text(status)
                        .font(SurveyType(14, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(SurveyColor.card)
                        .accessibilityIdentifier("draw-overlay-status")
                }
                if !field.zumenMapPaths.isEmpty || !field.childMapPaths.isEmpty || !field.kuiMapPaths.isEmpty {
                    Text("合わせた図面を地図に出しています")
                        .font(SurveyType(14, .heavy))
                        .foregroundStyle(SurveyColor.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(SurveyColor.card)
                        .accessibilityIdentifier("zumen-map-overlay")
                }
                if SurveyBuild.basicMode, field.drawing.overlayCapped, let note = field.drawing.message {
                    Text(note)
                        .font(SurveyType(14, .heavy))
                        .foregroundStyle(SurveyColor.text)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(SurveyColor.card)
                        .accessibilityIdentifier("draw-capped-note")
                }
                if !SurveyBuild.basicMode {
                    WorkBar(field: field)
                }
                if !SurveyBuild.basicMode, let guide = field.stakeoutGuide {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(guide.speech)
                            .font(SurveyType(34, .heavy))
                            .minimumScaleFactor(0.5)
                            .lineLimit(2)
                        if let detail = guide.detail {
                            Text(detail)
                                .font(SurveyType(20, .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                    }
                    .foregroundStyle(SurveyColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .background(SurveyColor.card)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(SurveyColor.line).frame(height: SurveyColor.stroke)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !SurveyBuild.basicMode,
                   let station = field.drawing.operatorGuide(at: field.navigationReading.position)?.line,
                   field.drawing.stationLine != nil {
                    Text(station)
                        .font(SurveyType(34, .heavy))
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                        .foregroundStyle(SurveyColor.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(SurveyColor.card)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(SurveyColor.line).frame(height: SurveyColor.stroke)
                        }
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
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                }
                if !SurveyBuild.basicMode, field.extras.firstResponse {
                    FirstResponseCard(field: field)
                }
                if !SurveyBuild.basicMode, field.extras.sos {
                    SOSControl(field: field)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
                if !SurveyBuild.basicMode, field.extras.recordsIncidents {
                    IncidentTray(field: field)
                }
                HStack {
                    if !SurveyBuild.basicMode {
                        ExtraEntryButton {
                            field.showsExtras = true
                        }
                    }
                    #if !SURVEY_PLAYGROUND && canImport(CoreBluetooth) && canImport(Network)
                    if let session = field.rtkSession {
                        RTKEntryButton(connected: session.mode == .rtk && session.deviceConnected, fix: session.fix) {
                            // RTK 画面は誰でも開ける（一番上に立場の帯）。有料の確かめは中の「接続」で行う（2026-12-21）。
                            field.openRTK()
                        }
                    }
                    #endif
                    if !SurveyBuild.basicMode, field.extras.pushToTalk {
                        Button(field.radio.spaceAudio ? "定位オン" : "定位") {
                            field.radio.setSpaceAudio(!field.radio.spaceAudio)
                        }
                        .font(SurveyType(14, .heavy))
                        .foregroundStyle(field.radio.spaceAudio ? SurveyColor.amber : SurveyColor.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(SurveyColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityLabel(field.radio.spaceAudio ? "音声の方向定位オン" : "音声の方向定位オフ")
                    }
                    if !SurveyBuild.basicMode, field.extras.disaster {
                        Button("災害") {
                            field.showsDisaster = true
                        }
                        .font(SurveyType(14, .heavy))
                        .foregroundStyle(field.disasterMode ? Color.white : SurveyColor.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(field.disasterMode ? SurveyColor.red : SurveyColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    if !SurveyBuild.basicMode, field.extras.stats || field.extras.accidentReport {
                        Button(field.extras.stats ? "統計" : "事故報告") {
                            field.showsIncidentStats = true
                        }
                        .font(SurveyType(14, .heavy))
                        .foregroundStyle(SurveyColor.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(field.showIncidentHeat ? SurveyColor.red : SurveyColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    if SurveyBuild.basicMode {
                        MapLoadMenu(field: field, showsDrawingImport: $showsDrawingImport)
                        Button(action: appearance.cycle) {
                            Text(appearance.compactLabel)
                                .font(SurveyType(13, .heavy))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(minHeight: MapChromeMetrics.tap)
                                .foregroundStyle(appearance.outdoor ? SurveyColor.color(OutdoorContrast.black) : SurveyColor.text)
                                .background(
                                    appearance.outdoor ? SurveyColor.color(OutdoorContrast.yellow).opacity(0.92) : SurveyColor.mapGlass,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(SurveyColor.mapGlassStroke, lineWidth: SurveyColor.mapStrokeWidth)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("theme-toggle")
                        .accessibilityLabel(appearance.label)
                    }
                    if UIDevice.current.userInterfaceIdiom == .pad, let onOpenCommandTower {
                        Button("司令塔", action: onOpenCommandTower)
                            .font(SurveyType(14, .heavy))
                            .foregroundStyle(SurveyColor.text)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(SurveyColor.card)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityIdentifier("command-tower-entry")
                            .accessibilityLabel("司令塔")
                    }
                    Spacer()
                    if !SurveyBuild.basicMode {
                    Text(reachCaption)
                        .font(SurveyType(13, .heavy))
                        .foregroundStyle(SurveyColor.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(SurveyColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.trailing, 12)
                .padding(.top, 6)
                if !SurveyBuild.basicMode, field.extras.disaster, field.disasterMode {
                    Text("災害派遣。圏外のまま、近くの端末へ中継します。")
                        .font(SurveyType(13, .heavy))
                        .foregroundStyle(SurveyColor.onAccent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(SurveyColor.redBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
                if !SurveyBuild.basicMode, field.enclosingBook {
                    enclosureBanner
                } else if field.drawing.pick == .mapPoint {
                    mapPickBanner
                }
                if !SurveyBuild.basicMode, let lines = field.basicStakeoutLines {
                    StakeoutGuideBlock(lines: lines)
                }
                if SurveyBuild.basicMode, field.tab == .map, let message = mapCaptureMessage {
                    Text(message)
                        .font(SurveyType(15, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .accessibilityIdentifier("gcp-saved")
                }
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                pinnedMapChrome
                if !field.mapTargetVisible {
                    ScrollView {
                        scrollingChrome
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(key: MapChromeHeight.self, value: proxy.size.height)
                                }
                            }
                    }
                    .onPreferenceChange(MapChromeHeight.self) { chromeHeight = $0 }
                    .layoutPriority(1)
                    .frame(height: mapChromeBand(in: geo.size.height))
                    .accessibilityIdentifier("map-controls")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .background {
                SurveyMapView(field: field, passThroughBottom: MapChromeMetrics.tap + 36)
                    .ignoresSafeArea()
            }
            .background(SurveyColor.mapBackdrop)
        }
        .keyboardDoneButton()
        .dismissKeyboardOnOutsideTap()
        .overlay(alignment: .top) {
            if ProcessInfo.processInfo.arguments.contains("-uitestScene") {
                HStack(spacing: 12) {
                    Button("次の現場") { field.selectNextProject() }
                        .accessibilityIdentifier("next-site")
                    Button("九系現場へ") { field.selectProject(named: "九系現場") }
                        .accessibilityIdentifier("select-site-b")
                }
                .font(SurveyType(16, .heavy))
                .buttonStyle(.plain)
                .padding(8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.yellow)
            }
        }
        .overlay {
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
        .sheet(isPresented: $field.showsIncidentStats) {
            IncidentStatsSheet(field: field)
        }
        .sheet(isPresented: $field.showsDisaster) {
            DisasterSheet(field: field)
        }
        .sheet(isPresented: $showsPaywall) {
            PaywallView()
        }
        .sheet(isPresented: Binding(
            get: { field.tab == .map && field.mapTargetVisible && !stakeoutFolded },
            set: { presented in
                if !presented && !stakeoutFolded && field.tab == .map { field.dismissMapTarget() }
            }
        )) {
            mapTargetCard
                .presentationDetents([.height(stakeoutCardHeight)])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .height(stakeoutCardHeight)))
                .modifier(StakeoutKeyboardPin())
        }
        .overlay(alignment: .bottom) {
            if field.tab == .map && field.mapTargetVisible && stakeoutFolded {
                stakeoutFoldStrip
            }
        }
        .onChange(of: field.mapTargetVisible) { _, visible in
            if !visible {
                stakeoutFolded = false
                stakeKeepPressed = false
            }
        }
        .onChange(of: field.basicTarget?.name) { _, _ in
            stakeKeepPressed = false
        }
    }

    /// 低い画面ではカードを画面の高さに合わせ、精密のときは中を送る。
    private var stakeoutCardHeight: CGFloat {
        let screen = UIScreen.main.bounds.height
        if field.precisionStakeout {
            return min(800, max(460, screen * 0.88))
        }
        if screen < 700 {
            return min(560, max(440, screen * 0.78))
        }
        return min(620, max(500, screen * 0.68))
    }

    private var stakeoutShortScreen: Bool {
        UIScreen.main.bounds.height < 700
            || (UIDevice.current.userInterfaceIdiom == .pad && UIScreen.main.bounds.width > UIScreen.main.bounds.height)
    }

    private var stakeoutBubbleSize: CGFloat {
        stakeoutShortScreen ? 36 : 56
    }

    private var stakeoutActive: Bool {
        field.basicTarget != nil || field.cadStaking
    }

    private var stakeoutFoldStrip: some View {
        HStack(spacing: 12) {
            Text("測設中　\(targetTitle)")
                .font(SurveyType(16, .heavy))
                .foregroundStyle(SurveyColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("stakeout-folded")
            Spacer(minLength: 8)
            Button("開く") { stakeoutFolded = false }
                .font(SurveyType(16, .heavy))
                .foregroundStyle(SurveyColor.blue)
                .accessibilityIdentifier("stakeout-unfold")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap)
        .background(SurveyColor.background)
        .overlay(alignment: .top) {
            Rectangle().fill(SurveyColor.line).frame(height: SurveyColor.stroke)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stakeout-fold-strip")
    }

    private func openPaid(_ feature: PaidFeature, action: @escaping () -> Void) {
        Task {
            if await billing.confirmAccess(to: feature) {
                action()
            } else {
                showsPaywall = true
            }
        }
    }

    /// FIX に戻ったあとの「記録を止めました」は出さない。
    private var mapCaptureMessage: String? {
        let quality = field.reading.position?.fixQuality ?? .none
        return StageDropNotice.resolve(
            current: field.captureMessage,
            stage: field.stageTransition.stage,
            quality: quality
        )
    }

    /// カードの高さだけ下に残し、空いた分は地図にする。長い列は画面の 46% でスクロールする。
    private func mapChromeBand(in total: CGFloat) -> CGFloat {
        let cap = max(160, total * 0.46)
        let content = chromeHeight > 1 ? chromeHeight : 120
        return min(content, cap)
    }

    private var reachCaption: String {
        let meters = String(format: field.drawing.machinePresetID == nil ? "%.1f" : "%.0f", field.drawing.machineRadiusMeters)
        if let id = field.drawing.machinePresetID, let preset = MachineCatalog.named(id) {
            return "作業半径 \(meters)m（\(preset.label)・目安）"
        }
        return "作業半径 \(meters)m"
    }

    private struct StakeoutGuideBlock: View {
        var lines: StakeoutLines
        var compact = false
        var hideOffsets = false
        var hideDistance = false

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                guideLine(lines.zone, "stakeout-zone")
                guideLine(lines.name, "stakeout-name")
                if !hideDistance {
                    guideLine(lines.distance, "stakeout-distance")
                }
                if !hideOffsets {
                    if !lines.north.isEmpty { guideLine(lines.north, "stakeout-north") }
                    if !lines.east.isEmpty { guideLine(lines.east, "stakeout-east") }
                }
                guideLine(lines.height, "stakeout-height")
            }
            .font(.system(size: compact ? 16 : 28, weight: .bold, design: .monospaced))
            .foregroundStyle(SurveyColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(compact ? 0 : 10)
            .background(compact ? Color.clear : SurveyColor.card)
            .padding(.horizontal, compact ? 0 : 12)
            .padding(.top, compact ? 0 : 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("stakeout-guide")
        }

        private func guideLine(_ text: String, _ identifier: String) -> some View {
            Text(text)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }

    private var mapTargetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(targetTitle)
                    .font(.system(size: 22, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityIdentifier("cad-target-name")
                if let kind = field.cadPick?.snapKind {
                    Text(kind)
                        .font(.system(size: 16, weight: .heavy, design: .monospaced))
                        .foregroundStyle(SurveyColor.amber)
                        .accessibilityIdentifier("cad-snap-kind")
                }
                Spacer(minLength: 4)
                HelpQuestionButton(anchor: .stakeout)
                Button {
                    field.dismissMapTarget()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                        Text("測設をやめる")
                    }
                    .font(SurveyType(15, .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("stakeout-stop")
            }
            if stakeoutActive {
                Button("小さくする") { stakeoutFolded = true }
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(SurveyColor.blue)
                    .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap, alignment: .leading)
                    .accessibilityIdentifier("stakeout-fold")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    stakeoutDistanceRow
                    stakeoutHeightBlock
                    StakeoutPoleHeight(
                        line: field.poleHeightLine,
                        meters: field.instrument.poleMeters,
                        confirmed: field.instrument.poleHeightConfirmed,
                        onCommit: { field.confirmPoleHeight($0) }
                    )
                    if let offset = field.sameNameOffsetLine {
                        Text(offset)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .accessibilityIdentifier("same-name-offset")
                    }
                    if let readout = field.precisionReadout {
                        PrecisionDial(readout: readout.close)
                            .frame(height: stakeoutShortScreen ? 140 : 190)
                            .accessibilityIdentifier("precision-dial")
                        if readout.close.northUp {
                            Text("北基準")
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .foregroundStyle(SurveyColor.amber)
                                .accessibilityIdentifier("precision-basis")
                        }
                        Text(readout.close.deltaXText)
                            .font(.system(size: 22, weight: .bold, design: .monospaced))
                            .accessibilityIdentifier("precision-dx")
                        Text(readout.close.deltaYText)
                            .font(.system(size: 22, weight: .bold, design: .monospaced))
                            .accessibilityIdentifier("precision-dy")
                        Text("\(readout.xText)　\(readout.yText)")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .accessibilityIdentifier("precision-xy")
                        Text(readout.zText)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .accessibilityIdentifier("precision-z")
                    }
                    if field.precisionReadout == nil, let lines = field.basicStakeoutLines, field.basicTarget != nil {
                        StakeoutGuideBlock(lines: lines, compact: true, hideOffsets: true, hideDistance: bigDistance == nil)
                    }
                    if field.cadPick != nil, !field.cadStaking {
                        Button {
                            openPaid(.cadStakeout) { field.stakeCadPick() }
                        } label: {
                            Text("ここへ測設")
                                .font(SurveyType(20, .heavy))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(SurveyColor.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(SurveyColor.onAccent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("cad-stake")
                        if field.cadPick?.fromSheet == true, field.cadPick?.inBook != true {
                            Button {
                                field.addCadToBook()
                            } label: {
                                Text("座標簿に足す")
                                    .font(SurveyType(20, .heavy))
                                    .frame(maxWidth: .infinity, minHeight: 52)
                                    .background(SurveyColor.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(SurveyColor.text)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("cad-add")
                        } else if field.cadPickShowsAddedNote {
                            Text("座標簿に足しました（\(DrawingBookOrigin.label)）")
                                .font(SurveyType(15, .heavy))
                                .foregroundStyle(SurveyColor.muted)
                                .accessibilityIdentifier("cad-added")
                        }
                    } else if field.selectedControlPoint != nil, field.basicTarget == nil, !field.cadStaking {
                        Button {
                            field.stakeSelectedControlPoint()
                        } label: {
                            Text("測設")
                                .font(SurveyType(20, .heavy))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(SurveyColor.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(SurveyColor.onAccent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("stake-selected")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.top)
            if stakeoutActive {
                if stakeKeepPressed, let message = field.captureMessage {
                    Text(message)
                        .font(SurveyType(15, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .accessibilityIdentifier("stakeout-recorded")
                }
                Button {
                    field.recordStake()
                    stakeKeepPressed = true
                } label: {
                    Text("測設を残す")
                        .font(SurveyType(20, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(SurveyColor.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(SurveyColor.onAccent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("stakeout-record")
            }
            HStack(spacing: 16) {
                Button("戻る") { field.dismissMapTarget() }
                    .font(SurveyType(16, .heavy))
                    .accessibilityIdentifier("selection-back")
                if field.precisionReadout != nil {
                    Button("記録") { field.stageMapObservation() }
                        .font(SurveyType(16, .heavy))
                        .accessibilityIdentifier("map-record")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SurveyColor.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-target-card")
        .onAppear {
            if bigDistance == "到達" {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        }
        .onChange(of: bigDistance) { _, next in
            if next == "到達" {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        }
    }

    /// 距離と方角を先に出し、気泡はその右。記録は止めない。
    private var stakeoutDistanceRow: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                if let readout = field.precisionReadout {
                    Text(readout.close.forwardText)
                        .font(.system(size: stakeoutShortScreen ? 28 : 40, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .accessibilityIdentifier("precision-forward")
                    Text(readout.close.rightText)
                        .font(.system(size: stakeoutShortScreen ? 28 : 40, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .accessibilityIdentifier("precision-right")
                } else {
                    if let headline = bigDistance {
                        Text(headline)
                            .font(.system(size: stakeoutShortScreen ? 32 : 44, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.25)
                            .accessibilityIdentifier(field.cadStaking ? "cad-distance" : "stakeout-big")
                    } else if let lines = field.basicStakeoutLines, field.basicTarget != nil, !lines.distance.isEmpty {
                        Text(lines.distance)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .accessibilityIdentifier("stakeout-distance")
                    }
                    if field.cadStaking {
                        Text(field.cadHint)
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .accessibilityIdentifier("cad-hint")
                    }
                    if let lines = field.basicStakeoutLines, field.basicTarget != nil {
                        if !lines.north.isEmpty {
                            Text(lines.north)
                                .font(.system(size: 16, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .accessibilityIdentifier("stakeout-north")
                        }
                        if !lines.east.isEmpty {
                            Text(lines.east)
                                .font(.system(size: 16, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .accessibilityIdentifier("stakeout-east")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RoundBubbleLevel(
                pitchDegrees: field.receiverPitchDegrees,
                rollDegrees: field.receiverRollDegrees,
                diameter: stakeoutBubbleSize
            )
        }
    }

    @ViewBuilder
    private var stakeoutHeightBlock: some View {
        if let readout = field.precisionReadout {
            Text(readout.close.deltaZText)
                .font(.system(size: stakeoutShortScreen ? 28 : 40, weight: .bold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(SurveyColor.amber)
                .accessibilityIdentifier("precision-dz")
        } else if let cutFill = field.stakeoutCutFill {
            Text(cutFill)
                .font(.system(size: stakeoutShortScreen ? 32 : 40, weight: .bold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(SurveyColor.amber)
                .accessibilityIdentifier("stakeout-cutfill")
        }
    }

    private var targetTitle: String {
        field.cadPick?.name ?? field.selectedControlPoint?.mapLabel ?? field.basicTarget.map(field.bookDisplayLabel) ?? "測設"
    }

    private var bigDistance: String? {
        if field.cadStaking { return field.cadHeadline }
        guard let lines = field.basicStakeoutLines, field.basicTarget != nil else { return nil }
        if lines.distance.contains("m") || lines.distance.contains("cm") || lines.distance.contains("km") {
            return "あと \(lines.distance)"
        }
        // 系の警告は詳細行に1回だけ出す。見出しへ重ねない。
        if lines.distance == "奈良の現場は第VI系です。" { return nil }
        return lines.distance
    }

    private var pinnedMapChrome: some View {
        VStack(alignment: .leading, spacing: 2) {
            if SurveyBuild.basicMode {
                if !field.bookZoneChoices.isEmpty {
                    HStack {
                        ForEach(field.bookZoneChoices.prefix(6), id: \.self) { zone in
                            Button(WorldCrsRegistry.label(zone)) { field.acceptBookZone(zone) }
                                .accessibilityIdentifier("coord-zone-\(zone)")
                        }
                    }
                    .font(SurveyType(13, .heavy))
                }
                if let conflict = field.drawing.zoneConflict {
                    Text(conflict)
                        .font(SurveyType(13, .heavy))
                        .foregroundStyle(SurveyColor.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(SurveyColor.amberBackground)
                        .accessibilityIdentifier("zone-conflict")
                    HStack {
                        Button("合わせの系を使う") {
                            if field.sheetZonePending { field.useDeclaredSheetZone() }
                            else { field.drawing.adoptAlignmentZone() }
                        }
                            .accessibilityIdentifier("use-alignment-zone")
                        Button("現場の系のまま") {
                            if field.sheetZonePending { field.declineDeclaredSheetZone() }
                            else { field.drawing.keepSiteZone() }
                        }
                            .accessibilityIdentifier("keep-site-zone")
                    }
                    .font(SurveyType(13, .heavy))
                }
                if let placement = field.drawing.placementReadout {
                    Text(placement)
                        .font(SurveyType(12, .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityIdentifier("placement-readout")
                }
            }
            if let hit = field.crsSuggestion {
                SiteCrsSuggestionButton(field: field, hit: hit)
            }
            // 現場の一行と、気泡・現在地は下部カードのすぐ上の同じ帯に置く（2026-12-26 captain）。
            HStack(alignment: .center, spacing: 6) {
                if SurveyBuild.basicMode, UIDevice.current.userInterfaceIdiom != .pad {
                    siteStatusChip
                }
                Spacer(minLength: 4)
                if !(field.mapTargetVisible && !stakeoutFolded) {
                    RoundBubbleLevel(
                        pitchDegrees: field.receiverPitchDegrees,
                        rollDegrees: field.receiverRollDegrees
                    )
                }
                RecenterButton(following: field.followUser) {
                    field.recenter()
                }
            }
            // 出典は現在地の枠のすぐ上に右寄せ（2026-12-21 captain）。
            AttributionLabel()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
    }

    /// 現場名・系・測点数・測点名を、下部カードの上の一行に収める。
    private var siteStatusChip: some View {
        HStack(spacing: 6) {
            Text(field.switchNote.isEmpty ? (field.drawing.project?.name ?? "現場なし") : field.switchNote)
                .font(SurveyType(12, .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("site-name")
            if !field.drawing.mapPaths.isEmpty || field.drawing.zoneConflict != nil {
                Text(WorldCrsRegistry.label(field.drawing.zone))
                    .font(SurveyType(12, .heavy))
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("map-zone")
            }
            if !field.mapMarks().isEmpty {
                Text("測点 \(field.mapMarks().count)")
                    .font(SurveyType(12, .heavy))
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("survey-points")
                // 測点名の一覧は地図に出し続けず、押した時だけ別の画面で開く（2026-12-21 captain）。
                Button("測点名を見る") { showsSiteNames = true }
                    .font(SurveyType(12, .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityValue(field.siteReadout)
                    .accessibilityIdentifier("site-readout-toggle")
                    .sheet(isPresented: $showsSiteNames) {
                        NavigationStack {
                            ScrollView {
                                Text(field.siteReadout)
                                    .font(SurveyType(16, .heavy))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding()
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("site-readout")
                            }
                            .navigationTitle("測点名")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("閉じる") { showsSiteNames = false }
                                        .accessibilityIdentifier("site-readout-close")
                                }
                            }
                        }
                        .presentationDetents([.medium, .large])
                    }
            }
        }
        .foregroundStyle(SurveyColor.text)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap, alignment: .leading)
        .mapGlassPlate(corner: 12)
    }

    private var scrollingChrome: some View {
        VStack(spacing: 4) {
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
                        levelTilt: field.sightTiltRadians,
                        poleLine: field.poleHeightLine,
                        poleMeters: field.instrument.poleMeters,
                        poleConfirmed: field.instrument.poleHeightConfirmed,
                        onPole: { field.confirmPoleHeight($0) },
                        r10TiltLine: field.r10TiltLine,
                        onR10Tilt: field.r10Tilt?.state == .off ? nil : { field.showsR10Tilt = true },
                        onRecord: { field.stageMapObservation() },
                        onGCP: { field.stageMapGCP() },
                        gcpEnabled: field.canStageGCP,
                        rawStatus: field.rawCaptureStatus == "記録中" ? "記録中" : nil,
                        height: SiteHeightText(field: field),
                        previewNote: field.mapPreviewNote
                    )
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !SurveyBuild.basicMode {
                    Button {
                        field.showsCrosshair = true
                    } label: {
                        Text("水準器")
                            .font(SurveyType(18, .heavy))
                            .frame(maxWidth: 560, minHeight: OutdoorContrast.primaryPoints)
                            .frame(maxWidth: .infinity)
                            .background(SurveyColor.blue)
                            .foregroundStyle(SurveyColor.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button {
                        field.showsBatter = true
                    } label: {
                        Text("丁張")
                            .font(SurveyType(18, .heavy))
                            .frame(maxWidth: 560, minHeight: OutdoorContrast.primaryPoints)
                            .frame(maxWidth: .infinity)
                            .background(SurveyColor.blue)
                            .foregroundStyle(SurveyColor.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button {
                        field.showsARStakeout = true
                    } label: {
                        Text("AR位置出し")
                            .font(SurveyType(18, .heavy))
                            .frame(maxWidth: 560, minHeight: OutdoorContrast.primaryPoints)
                            .frame(maxWidth: .infinity)
                            .background(SurveyColor.blue)
                            .foregroundStyle(SurveyColor.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button {
                        field.showsPace = true
                    } label: {
                        Text("歩測")
                            .font(SurveyType(18, .heavy))
                            .frame(maxWidth: 560, minHeight: OutdoorContrast.primaryPoints)
                            .frame(maxWidth: .infinity)
                            .background(SurveyColor.blue)
                            .foregroundStyle(SurveyColor.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    captureButton
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .frame(maxWidth: 640)
    }

    private var enclosureBanner: some View {
        HStack(spacing: 12) {
            Text("見えている範囲で座標簿を絞る")
                .font(SurveyType(15, .heavy))
                .foregroundStyle(SurveyColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("この範囲") {
                field.confirmBookEnclosure()
            }
            .font(SurveyType(15, .heavy))
            .foregroundStyle(SurveyColor.green)
            .frame(minHeight: OutdoorContrast.primaryPoints)
            Button("やめる") {
                field.cancelBookEnclosure()
            }
            .font(SurveyType(15, .heavy))
            .foregroundStyle(SurveyColor.text)
            .frame(minHeight: OutdoorContrast.primaryPoints)
        }
        .padding(12)
        .background(SurveyColor.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var mapPickBanner: some View {
        HStack(spacing: 12) {
            Text("図面の点に対応する場所をタップ")
                .font(SurveyType(15, .heavy))
                .foregroundStyle(SurveyColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("戻る") {
                field.cancelDrawingMapPick()
            }
            .font(SurveyType(18, .heavy))
            .foregroundStyle(SurveyColor.text)
            .frame(minHeight: OutdoorContrast.primaryPoints)
        }
        .padding(12)
        .background(SurveyColor.amberBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var captureButton: some View {
        OperationBar(field: field, showsSkill: false, compact: true)
    }
}

struct MapLoadMenu: View {
    @ObservedObject var field: FieldModel
    @EnvironmentObject private var billing: BillingController
    @Binding var showsDrawingImport: Bool
    @State private var showsPaywall = false

    var body: some View {
        Menu {
            Button("図面を読む") { openDrawing { showsDrawingImport = true } }
                .accessibilityIdentifier("map-open-draw")
            Button("座標を読み込む") { CoordinateImport.start(field: field) }
                .accessibilityIdentifier("import-coordinates")
            Menu(field.zoneChoiceLabel) {
                ForEach(PlaneZoneLabel.pickerZones(site: field.drawing.zone), id: \.self) { zone in
                    Button(PlaneZoneLabel.button(zone)) {
                        field.chooseCoordinateZone(zone)
                    }
                    .accessibilityIdentifier("coord-zone-\(zone)")
                }
            }
            .accessibilityIdentifier("coord-zone-button")
            Button(field.showDrawing ? "図面を隠す" : "図面を出す") {
                openDrawing { field.showDrawing.toggle() }
            }
            .accessibilityIdentifier("toggle-drawing")
            Button("合わせ直す") { openDrawing { field.drawing.beginRealign() } }
                .accessibilityIdentifier("realign")
            Button(field.showMapTiles ? "地図を隠す" : "地図を出す") {
                field.showMapTiles.toggle()
            }
            .accessibilityIdentifier("toggle-tiles")
            if field.selectedControlPoint == nil, field.cadPick == nil, let point = field.nearestShownMark() {
                Button(point.mapLabel) { field.selectControlPoint(point.id) }
                    .accessibilityIdentifier("pick-imported-point")
            }
            if ProcessInfo.processInfo.arguments.contains("-surveyUITest"), !field.drawing.mapPaths.isEmpty {
                Button("図面の頂点") {
                    Task {
                        if await billing.confirmAccess(to: .cadStakeout) {
                            field.snapDrawingVertex()
                        } else {
                            showsPaywall = true
                        }
                    }
                }
                .accessibilityIdentifier("cad-tap-vertex")
            }
        } label: {
            Image(systemName: "square.and.arrow.down")
                .font(SurveyType(18, .heavy))
                .frame(width: MapChromeMetrics.tap, height: MapChromeMetrics.tap)
                .mapGlassPlate(corner: 10)
                .foregroundStyle(SurveyColor.text)
        }
        .accessibilityLabel("読込")
        .accessibilityIdentifier("map-load")
        .sheet(isPresented: $showsPaywall) {
            PaywallView()
        }
    }

    private func openDrawing(_ action: @escaping () -> Void) {
        Task {
            if await billing.confirmAccess(to: .drawingsOverlay) {
                action()
            } else {
                showsPaywall = true
            }
        }
    }
}

/// 目標を中心に固定し、今の位置を動かす。画面の上は進行方向。向きが無いときは北。
private struct PrecisionDial: View {
    var readout: CloseStakeout.Readout

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = side / 2
            let offset = hypot(Double(readout.deltaXCentimeters), Double(readout.deltaYCentimeters)) / 100
            let scale = CloseStakeout.dialMeters(offsetMeters: offset)
            let pixels = (radius * 0.78) / scale
            ZStack {
                Circle()
                    .stroke(SurveyColor.line, lineWidth: 1)
                ForEach(CloseStakeout.ringsMeters, id: \.self) { ring in
                    if ring <= scale + 0.0001 {
                        ZStack {
                            Circle()
                                .stroke(SurveyColor.muted, lineWidth: ring <= 0.02 ? 2 : 1)
                                .frame(width: ring * 2 * pixels, height: ring * 2 * pixels)
                            Text(CloseStakeout.ringLabel(ring))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(SurveyColor.muted)
                                .rotationEffect(.degrees(readout.facingDegrees))
                                .offset(Self.ringLabelOffset(ring: ring, pixels: pixels))
                        }
                    }
                }
                Rectangle()
                    .fill(SurveyColor.line)
                    .frame(width: 1, height: side)
                Rectangle()
                    .fill(SurveyColor.line)
                    .frame(width: side, height: 1)
                Text("N")
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundStyle(SurveyColor.amber)
                    .rotationEffect(.degrees(readout.facingDegrees))
                    .offset(y: -radius + 16)
                Circle()
                    .fill(SurveyColor.red)
                    .frame(width: 16, height: 16)
                    .offset(
                        x: -Double(readout.deltaYCentimeters) / 100 * pixels,
                        y: Double(readout.deltaXCentimeters) / 100 * pixels
                    )
                Circle()
                    .fill(SurveyColor.amber)
                    .frame(width: 8, height: 8)
            }
            .frame(width: side, height: side)
            .clipShape(Circle())
            .rotationEffect(.degrees(-readout.facingDegrees))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 輪の文字は東側。北の N と同じ場所に置かない。
    private static func ringLabelOffset(ring: Double, pixels: Double) -> CGSize {
        let bearing: Double
        switch ring {
        case ..<0.05: bearing = 150
        case ..<0.2: bearing = 35
        case ..<0.7: bearing = 90
        default: bearing = 115
        }
        let radians = bearing * .pi / 180
        let radius = max(ring * pixels * 0.88, 26)
        return CGSize(width: sin(radians) * radius, height: -cos(radians) * radius)
    }
}

/// iPad の測設シートは、キーボードを閉じても位置を大きく動かさない。
private struct StakeoutKeyboardPin: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.ignoresSafeArea(.keyboard)
        } else {
            content
        }
    }
}

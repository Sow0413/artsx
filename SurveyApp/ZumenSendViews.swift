import SwiftUI
import SurveyCore

/// データ管理の「図面・座標」と「サーバー送信」。
struct ZumenLedgerSection: View {
    @ObservedObject var field: FieldModel
    @ObservedObject var session: ZumenSendSession
    @ObservedObject var align: ZumenAlignSession
    @ObservedObject var child: ZumenChildSession
    @ObservedObject var kui: KuiSession
    @EnvironmentObject private var account: ArtsAccountModel

    var body: some View {
        let plan: ZumenPlan = session.plan
        let isChildDevice: Bool = session.isChild
        VStack(alignment: .leading, spacing: 12) {
            Text("図面・座標")
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("zumen-section")
            if field.drawing.project == nil {
                Text("先に現場を選びます。")
                    .font(SurveyType(16, .semibold))
                    .foregroundStyle(SurveyColor.muted)
            } else {
                fileList(plan)
                sentOnlyList
                if isChildDevice {
                    Text(ZumenCopy.childNotice)
                        .font(SurveyType(18, .heavy))
                        .accessibilityIdentifier("zumen-child-notice")
                    ZumenGuideButton(title: ZumenCopy.childSee, systemImage: "map", identifier: "zumen-child-see", prominent: true) {
                        child.attach(field: field, account: account.account, businessSiteID: businessSiteID)
                        child.show()
                    }
                } else {
                    ZumenGuideButton(title: ZumenCopy.button, systemImage: "arrow.up.doc", identifier: "zumen-send", prominent: true) {
                        session.attach(
                            field: field,
                            account: account.account,
                            businessSiteID: businessSiteID,
                            commanderHint: commanderHint
                        )
                        session.begin()
                    }
                    ZumenGuideButton(title: ZumenCopy.align, systemImage: "map", identifier: "zumen-align", prominent: false) {
                        align.attach(
                            field: field,
                            account: account.account,
                            businessSiteID: businessSiteID,
                            commanderHint: commanderHint
                        )
                        align.open()
                    }
                    ZumenGuideButton(title: ZumenCopy.kui, systemImage: "ruler", identifier: "kui-open", prominent: false) {
                        kui.attach(field: field)
                        kui.open()
                    }
                }
            }
        }
        .onAppear {
            session.attach(
                field: field,
                account: account.account,
                businessSiteID: businessSiteID,
                commanderHint: commanderHint
            )
            align.attach(
                field: field,
                account: account.account,
                businessSiteID: businessSiteID,
                commanderHint: commanderHint
            )
            child.attach(field: field, account: account.account, businessSiteID: businessSiteID)
            kui.attach(field: field)
        }
    }

    private var sentOnlyList: some View {
        let local = Set(session.plan.drawings.map { $0.name.lowercased() })
        let sent = session.sentDrawingNames.filter { !local.contains($0.lowercased()) }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(sent, id: \.self) { name in
                Text("図面 \(name)\(ZumenCopy.sentMark)")
                    .font(SurveyType(15, .semibold))
                    .accessibilityIdentifier("zumen-section-sent")
            }
        }
    }

    private func fileList(_ plan: ZumenPlan) -> some View {
        let drawings: [ZumenFile] = plan.drawings
        let coordinates: [ZumenFile] = plan.coordinates
        let blocked: [ZumenFailure] = plan.blocked
        let empty: Bool = drawings.isEmpty && coordinates.isEmpty && blocked.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            if empty {
                Text("この現場の図面と座標はまだありません。")
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .accessibilityIdentifier("zumen-empty")
            }
            ForEach(drawings) { file in
                Text("図面 \(file.name)")
                    .font(SurveyType(15, .semibold))
                    .accessibilityIdentifier("zumen-drawing-\(file.name)")
            }
            ForEach(coordinates) { file in
                Text("座標 \(file.name)")
                    .font(SurveyType(15, .semibold))
                    .accessibilityIdentifier("zumen-coord-\(file.name)")
            }
        }
    }

    private var commanderHint: Bool {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad && ZumenSurveyorStore.token != nil
        #else
        false
        #endif
    }

    private var businessSiteID: String? {
        #if canImport(ArtsAdvance) && !SURVEY_PLAYGROUND
        let site = CommandTowerConnection.siteID
        return site.isEmpty ? nil : site
        #else
        nil
        #endif
    }
}

/// データ管理の画面そのものから、送信・位置合わせ・子機・杭合わせを出す。
struct ZumenDeskCovers: ViewModifier {
    @ObservedObject var field: FieldModel
    @ObservedObject var session: ZumenSendSession
    @ObservedObject var align: ZumenAlignSession
    @ObservedObject var child: ZumenChildSession
    @ObservedObject var kui: KuiSession

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear
                    .fullScreenCover(isPresented: Binding(
                        get: { session.phase != .idle },
                        set: { presented in
                            if !presented { session.close() }
                        }
                    )) {
                        ZumenSendSheet(session: session, field: field, align: align)
                    }
            }
            .background {
                Color.clear
                    .fullScreenCover(isPresented: Binding(
                        get: { align.isOpen },
                        set: { presented in
                            if !presented { align.close() }
                        }
                    )) {
                        ZumenAlignCover(session: align, field: field)
                    }
            }
            .background {
                Color.clear
                    .fullScreenCover(isPresented: Binding(
                        get: { child.open },
                        set: { presented in
                            if !presented { child.close() }
                        }
                    )) {
                        ZumenChildCover(session: child)
                    }
            }
            .background {
                Color.clear
                    .fullScreenCover(isPresented: Binding(
                        get: { kui.isOpen },
                        set: { presented in
                            if !presented { kui.close() }
                        }
                    )) {
                        KuiCover(session: kui, field: field)
                    }
            }
    }
}

/// `BasicDesk.guideButton` と同じ横並び・中央揃え。DeskTile は変えない。
struct ZumenGuideButton: View {
    var title: String
    var systemImage: String
    var identifier: String
    var prominent: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: .infinity, minHeight: 72)
                .background(
                    prominent ? SurveyColor.blue : SurveyColor.card,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .foregroundStyle(prominent ? SurveyColor.onAccent : SurveyColor.text)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(prominent ? SurveyColor.blue : SurveyColor.line, lineWidth: SurveyColor.stroke)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

struct ZumenSendSheet: View {
    @ObservedObject var session: ZumenSendSession
    @ObservedObject var field: FieldModel
    @ObservedObject var align: ZumenAlignSession

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    phaseContent
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(SurveyColor.background)
            .foregroundStyle(SurveyColor.text)
            .navigationTitle(ZumenCopy.button)
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("zumen-send-sheet")
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        let phase: ZumenSendSession.Phase = session.phase
        switch phase {
        case .idle:
            idleContent
        case .chooseCoordinate:
            chooseContent
        case .confirm:
            confirmContent
        case .sending:
            sendingContent
        case .done:
            doneContent
        case .partial:
            partialContent
        case .offline:
            offlineContent
        case .blocked:
            blockedContent
        }
    }

    private var idleContent: some View {
        EmptyView()
    }

    private var chooseContent: some View {
        let choices: [ZumenFile] = session.plan.coordinateChoices
        return VStack(alignment: .leading, spacing: 16) {
            Text("座標は1現場に1ファイルです。送るファイルを選んでください。")
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("zumen-choose-coord")
            ForEach(choices) { file in
                ZumenGuideButton(title: file.name, systemImage: "doc", identifier: "zumen-pick-\(file.name)", prominent: false) {
                    session.chooseCoordinate(file.name)
                }
            }
            ZumenGuideButton(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel", prominent: false) {
                session.close()
            }
        }
    }

    private var confirmContent: some View {
        let text: String = session.plan.confirmText
        let blocked: [ZumenFailure] = session.plan.blocked
        return VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-confirm-text")
            Text(session.destinationText)
                .font(SurveyType(16, .semibold))
                .accessibilityIdentifier("zumen-destination")
            if session.offersDeviceOnly {
                ZumenGuideButton(title: ZumenCopy.sendDeviceOnly, systemImage: "iphone", identifier: "zumen-device-only", prominent: false) {
                    session.chooseDeviceOnly()
                }
            }
            ForEach(blocked) { failure in
                Text("\(failure.name)  \(failure.reason)")
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-blocked-\(failure.name)")
            }
            ZumenGuideButton(title: ZumenCopy.send, systemImage: "arrow.up", identifier: "zumen-send-confirm", prominent: true) {
                session.send()
            }
            ZumenGuideButton(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel", prominent: false) {
                session.close()
            }
        }
    }

    private var sendingContent: some View {
        let line: String = ZumenCopy.progress(done: session.progressDone, total: session.progressTotal)
        return VStack(alignment: .leading, spacing: 16) {
            Text(line)
                .font(SurveyType(22, .heavy))
                .accessibilityIdentifier("zumen-progress")
            ZumenGuideButton(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel-send", prominent: false) {
                session.cancel()
            }
        }
    }

    private var doneContent: some View {
        let text: String = session.outcome?.doneText ?? session.notice
        let notes: [String] = session.uploadNotes + (session.returnedList?.notes ?? [])
        let list: ZumenReturnedList? = session.returnedList
        let imported: Bool = list.map { session.importedSHA256 == $0.sha256 } ?? false
        let showsImport: Bool = session.showsImportButton
        return VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(SurveyType(22, .heavy))
                .accessibilityIdentifier("zumen-done")
            if let list {
                Text("返ってきた座標 \(list.count)点")
                    .font(SurveyType(18, .heavy))
                    .accessibilityIdentifier("zumen-returned-count")
                Text("高さ \(list.heightKind)")
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-returned-height")
            }
            ForEach(Array(notes.enumerated()), id: \.offset) { index, note in
                Text(note)
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-chui-\(index)")
            }
            if !session.listNotice.isEmpty {
                Text(session.listNotice)
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-list-notice")
            }
            if showsImport {
                ZumenGuideButton(title: ZumenCopy.importBook, systemImage: "tray.and.arrow.down", identifier: "zumen-import-book", prominent: true) {
                    session.importReturnedList()
                }
            }
            if imported {
                ZumenGuideButton(title: ZumenCopy.seeMap, systemImage: "map", identifier: "zumen-see-map", prominent: false) {
                    session.close()
                    field.tab = .map
                }
            }
            if (session.outcome?.drawingsSent ?? 0) > 0 {
                ZumenGuideButton(title: ZumenCopy.align, systemImage: "map", identifier: "zumen-align-after-send", prominent: true) {
                    session.close()
                    DispatchQueue.main.async {
                        align.open()
                    }
                }
            }
            ZumenGuideButton(title: ZumenCopy.close, systemImage: "checkmark", identifier: "zumen-close", prominent: list == nil || imported || !showsImport) {
                session.close()
            }
            if session.pendingReturnedZone, !field.bookZoneChoices.isEmpty {
                Text(ZumenCopy.chooseZone)
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-choose-zone")
                ForEach(field.bookZoneChoices, id: \.self) { zone in
                    ZumenGuideButton(title: WorldCrsRegistry.label(zone), systemImage: "globe", identifier: "zumen-book-zone-\(zone)", prominent: false) {
                        session.importReturnedList(zone: zone)
                    }
                }
            }
        }
    }

    private var partialContent: some View {
        let text: String = session.notice
        let failures: [ZumenFailure] = session.outcome?.failures ?? []
        return VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-partial")
            ForEach(failures) { failure in
                Text("\(failure.name)  \(failure.reason)")
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-fail-\(failure.name)")
            }
            ZumenGuideButton(title: ZumenCopy.retryRest, systemImage: "arrow.clockwise", identifier: "zumen-retry", prominent: true) {
                session.sendRest()
            }
            ZumenGuideButton(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close", prominent: false) {
                session.close()
            }
        }
    }

    private var offlineContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(ZumenCopy.offline)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-offline")
            ZumenGuideButton(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close", prominent: false) {
                session.close()
            }
        }
    }

    private var blockedContent: some View {
        let text: String = session.notice
        return VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("zumen-blocked")
            ZumenGuideButton(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close", prominent: false) {
                session.close()
            }
        }
    }
}

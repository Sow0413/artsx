import SwiftUI
import SurveyCore

/// データ管理の「図面・座標」と「サーバー送信」。
struct ZumenLedgerSection: View {
    @ObservedObject var field: FieldModel
    @ObservedObject var session: ZumenSendSession
    @EnvironmentObject private var account: ArtsAccountModel

    var body: some View {
        let plan: ZumenPlan = session.plan
        let child: Bool = session.isChild
        let showingSheet: Bool = session.phase != .idle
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
                if child {
                    Text(ZumenCopy.childNotice)
                        .font(SurveyType(18, .heavy))
                        .accessibilityIdentifier("zumen-child-notice")
                } else {
                    DeskTile(title: ZumenCopy.button, systemImage: "arrow.up.doc", identifier: "zumen-send", prominent: true) {
                        session.attach(
                            field: field,
                            account: account.account,
                            businessSiteID: businessSiteID,
                            commanderHint: commanderHint
                        )
                        session.begin()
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
        }
        .sheet(isPresented: Binding(
            get: { showingSheet },
            set: { presented in
                if !presented { session.close() }
            }
        )) {
            ZumenSendSheet(session: session)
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

struct ZumenSendSheet: View {
    @ObservedObject var session: ZumenSendSession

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
                DeskTile(title: file.name, systemImage: "doc", identifier: "zumen-pick-\(file.name)") {
                    session.chooseCoordinate(file.name)
                }
            }
            Button(ZumenCopy.cancel) { session.close() }
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: .infinity, minHeight: 56)
                .accessibilityIdentifier("zumen-cancel")
        }
    }

    private var confirmContent: some View {
        let text: String = session.plan.confirmText
        let blocked: [ZumenFailure] = session.plan.blocked
        return VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-confirm-text")
            ForEach(blocked) { failure in
                Text("\(failure.name)  \(failure.reason)")
                    .font(SurveyType(16, .semibold))
                    .accessibilityIdentifier("zumen-blocked-\(failure.name)")
            }
            DeskTile(title: ZumenCopy.send, systemImage: "arrow.up", identifier: "zumen-send-confirm", prominent: true) {
                session.send()
            }
            DeskTile(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel") {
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
            DeskTile(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel-send") {
                session.cancel()
            }
        }
    }

    private var doneContent: some View {
        let text: String = session.outcome?.doneText ?? session.notice
        return VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(SurveyType(22, .heavy))
                .accessibilityIdentifier("zumen-done")
            DeskTile(title: ZumenCopy.close, systemImage: "checkmark", identifier: "zumen-close", prominent: true) {
                session.close()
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
            DeskTile(title: ZumenCopy.retryRest, systemImage: "arrow.clockwise", identifier: "zumen-retry", prominent: true) {
                session.sendRest()
            }
            DeskTile(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close") {
                session.close()
            }
        }
    }

    private var offlineContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(ZumenCopy.offline)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-offline")
            DeskTile(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close") {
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
            DeskTile(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close") {
                session.close()
            }
        }
    }
}

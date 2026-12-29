import SwiftUI
import SurveyCore

/// データ管理の「図面・座標」と「サーバー送信」。
struct ZumenLedgerSection: View {
    @ObservedObject var field: FieldModel
    @ObservedObject var session: ZumenSendSession
    @EnvironmentObject private var account: ArtsAccountModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("図面・座標")
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("zumen-section")
            if field.drawing.project == nil {
                Text("先に現場を選びます。")
                    .font(SurveyType(16, .semibold))
                    .foregroundStyle(SurveyColor.muted)
            } else {
                fileList
                if session.isChild {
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
            get: { session.phase != .idle },
            set: { if !$0 { session.close() } }
        )) {
            ZumenSendSheet(session: session)
        }
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.plan.drawings.isEmpty && session.plan.coordinates.isEmpty && session.plan.blocked.isEmpty {
                Text("この現場の図面と座標はまだありません。")
                    .font(SurveyType(15, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .accessibilityIdentifier("zumen-empty")
            }
            ForEach(session.plan.drawings) { file in
                Text("図面 \(file.name)")
                    .font(SurveyType(15, .semibold))
                    .accessibilityIdentifier("zumen-drawing-\(file.name)")
            }
            ForEach(session.plan.coordinates) { file in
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
                    content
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
    private var content: some View {
        switch session.phase {
        case .idle:
            EmptyView()
        case .chooseCoordinate:
            Text("座標は1現場に1ファイルです。送るファイルを選んでください。")
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("zumen-choose-coord")
            ForEach(session.plan.coordinateChoices) { file in
                DeskTile(title: file.name, systemImage: "doc", identifier: "zumen-pick-\(file.name)") {
                    session.chooseCoordinate(file.name)
                }
            }
            Button(ZumenCopy.cancel) { session.close() }
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: .infinity, minHeight: 56)
                .accessibilityIdentifier("zumen-cancel")
        case .confirm:
            Text(session.plan.confirmText)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-confirm-text")
            if !session.plan.blocked.isEmpty {
                ForEach(session.plan.blocked) { failure in
                    Text("\(failure.name)  \(failure.reason)")
                        .font(SurveyType(16, .semibold))
                        .accessibilityIdentifier("zumen-blocked-\(failure.name)")
                }
            }
            DeskTile(title: ZumenCopy.send, systemImage: "arrow.up", identifier: "zumen-send-confirm", prominent: true) {
                session.send()
            }
            DeskTile(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel") {
                session.close()
            }
        case .sending:
            Text(ZumenCopy.progress(done: session.progressDone, total: session.progressTotal))
                .font(SurveyType(22, .heavy))
                .accessibilityIdentifier("zumen-progress")
            DeskTile(title: ZumenCopy.cancel, systemImage: "xmark", identifier: "zumen-cancel-send") {
                session.cancel()
            }
        case .done:
            Text(session.outcome?.doneText ?? session.notice)
                .font(SurveyType(22, .heavy))
                .accessibilityIdentifier("zumen-done")
            DeskTile(title: ZumenCopy.close, systemImage: "checkmark", identifier: "zumen-close", prominent: true) {
                session.close()
            }
        case .partial:
            Text(session.notice)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-partial")
            ForEach(session.outcome?.failures ?? []) { failure in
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
        case .offline:
            Text(ZumenCopy.offline)
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("zumen-offline")
            DeskTile(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close") {
                session.close()
            }
        case .blocked:
            Text(session.notice)
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("zumen-blocked")
            DeskTile(title: ZumenCopy.close, systemImage: "xmark", identifier: "zumen-close") {
                session.close()
            }
        }
    }
}

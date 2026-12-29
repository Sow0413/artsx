import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import SurveyCore

// アーツXの接続・QR・権限の画面（2026-12-20 仕様 §7）。
// 立場と「できること」はサーバーの値だけで出す。QR は「つなぐ」だけで、有料機能を開ける QR・コード欄は置かない（Apple 3.1.1）。

// MARK: - 立場の帯と「この立場でできること」（RTK 画面の一番上）

struct ArtsRoleSections: View {
    @EnvironmentObject private var account: ArtsAccountModel
    @State private var issuing: ArtsIssueKind?
    @State private var showsPaywall = false

    var body: some View {
        Section {
            band
                .sheet(item: $issuing) { kind in
                    ArtsIssueSheet(kind: kind)
                        .environmentObject(account)
                }
                .sheet(isPresented: $showsPaywall) {
                    PaywallView()
                }
                .task { await account.refresh() }
            if account.role == .free {
                Button {
                    showsPaywall = true
                } label: {
                    Text("購読して使う（App Store）")
                        .font(SurveyType(17, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("role-band-subscribe")
            }
            if let me = account.account.identity {
                // 問い合わせ用の番号（会員番号＝契約者番号・端末番号）。長押しで写せる。
                VStack(alignment: .leading, spacing: 2) {
                    Text("会員番号 \(me.tenantId.isEmpty ? "—" : me.tenantId)")
                    Text("端末番号 \(me.deviceId)")
                }
                .font(SurveyType(14, .heavy))
                .foregroundStyle(SurveyColor.muted)
                .textSelection(.enabled)
                .accessibilityIdentifier("role-member-number")
            }
            if !account.lastMessage.isEmpty {
                Text(account.lastMessage)
                    .font(SurveyType(13, .semibold))
                    .foregroundStyle(SurveyColor.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Section {
            // 短い名前の格子（○ できる・— できない）。できない項目は小さく「どこで使えるか」。
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                      alignment: .leading, spacing: 6) {
                ForEach(ArtsAbilities.list(ticket: account.ticket)) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(row.ok ? "○" : "—")
                            .font(SurveyType(14, .heavy))
                            .foregroundStyle(row.ok ? SurveyColor.green : SurveyColor.muted)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.short)
                                .font(SurveyType(14, .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            if let place = row.whereAvailable {
                                Text(place)
                                    .font(SurveyType(10, .semibold))
                                    .foregroundStyle(SurveyColor.muted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(row.label)、\(row.ok ? "できます" : (row.whereAvailable ?? "できません"))")
                }
            }
            .accessibilityIdentifier("role-abilities")
        } header: {
            Text("この立場でできること")
        }
        let kinds = ArtsIssueKind.allCases.filter { account.ticket?.may($0.action) ?? false }
        if !kinds.isEmpty {
            Section {
                ForEach(kinds) { kind in
                    Button {
                        issuing = kind
                    } label: {
                        Label(kind.title, systemImage: "qrcode")
                            .font(SurveyType(16, .heavy))
                    }
                    .accessibilityIdentifier("issue-\(kind.rawValue)")
                }
            } header: {
                Text("QR を出す")
            }
        }
    }

    private var band: some View {
        let role = account.role
        let days = account.ticket?.daysLeft(at: Date())
        return HStack(spacing: 10) {
            Image(systemName: role.symbol)
                .font(.system(size: 20, weight: .bold))
            Text(role.bandText(daysLeft: role == .trial ? days : nil))
                .font(SurveyType(18, .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(role.color)
        .foregroundStyle(role.textColor)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("role-band")
    }
}

// MARK: - QR を出す（管理者・社員・お客様の1台目）

enum ArtsIssueKind: String, CaseIterable, Identifiable {
    case staff, demoSingle, demoPoster, trial, addDevice, transfer

    var id: String { rawValue }

    /// サーバーの perms の名前。
    var action: String {
        switch self {
        case .staff: return "staff_qr"
        case .demoSingle: return "demo_single"
        case .demoPoster: return "demo_poster"
        case .trial: return "trial_qr"
        case .addDevice: return "add_device"
        case .transfer: return "transfer"
        }
    }

    var title: String {
        switch self {
        case .staff: return "社員登録 QR"
        case .demoSingle: return "デモ QR（1人用・7日）"
        case .demoPoster: return "デモ QR（展示会の掲示用）"
        case .trial: return "お試し QR（14日）"
        case .addDevice: return "端末を足す QR"
        case .transfer: return "機種変更の QR"
        }
    }

    var note: String {
        switch self {
        case .staff: return "社員の端末のアプリで「QRを読む」。申し込みが来たら、この画面で承認します。10分・1回きり。"
        case .demoSingle: return "その場の1人に見せます。30分・最初に開いた1人だけ。"
        case .demoPoster: return "展示会に掲示します。期限まで何人でも。"
        case .trial: return "App Store の14日お試しへ案内します。お試しは1年に1回です。"
        case .addDevice: return "2台目のアプリで「QRを読む」。申し込みが来たら、この画面で承認します。10分・1回きり。"
        case .transfer: return "新しい端末のアプリで「QRを読む」。この端末の席は新しい端末へ移り、この端末では使えなくなります。10分・1回きり。"
        }
    }

    /// 承認の要る QR（申し込みの様子を見て、この画面で承認する）。
    var needsApproval: Bool { self == .staff || self == .addDevice }
}

struct ArtsIssueSheet: View {
    let kind: ArtsIssueKind
    @EnvironmentObject private var account: ArtsAccountModel
    @Environment(\.dismiss) private var dismiss
    @State private var qrText = ""
    @State private var eid = ""
    @State private var expires = ""
    @State private var status = ""
    @State private var requester = ""
    @State private var message = ""
    @State private var label = ""
    @State private var days = 3
    @State private var issued = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(kind.note)
                        .font(SurveyType(14, .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if kind == .demoPoster || kind == .demoSingle {
                    Section {
                        TextField("紹介元（展示会名など・任意）", text: $label)
                            .font(SurveyType(16, .semibold))
                        if kind == .demoPoster {
                            Stepper("掲示の期限 \(days)日", value: $days, in: 1...14)
                                .font(SurveyType(16, .heavy))
                        }
                    }
                    .disabled(issued)
                }
                if !issued {
                    Section {
                        Button {
                            Task { await issue() }
                        } label: {
                            Text(account.busy ? "発行中" : "QR を出す")
                                .frame(maxWidth: .infinity)
                                .font(SurveyType(18, .heavy))
                        }
                        .disabled(account.busy)
                        .accessibilityIdentifier("issue-go")
                    }
                }
                if !qrText.isEmpty {
                    Section {
                        ArtsQRImage(text: qrText)
                            .frame(maxWidth: .infinity)
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                        if !expires.isEmpty {
                            Text("期限 \(expires)")
                                .font(SurveyType(14, .semibold))
                                .foregroundStyle(SurveyColor.muted)
                        }
                        if qrText.hasPrefix("http") {
                            ShareLink(item: qrText) {
                                Label("共有・印刷", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
                if kind.needsApproval, !eid.isEmpty {
                    Section {
                        Text(statusLine)
                            .font(SurveyType(16, .heavy))
                        if !requester.isEmpty {
                            Text(requester)
                                .font(SurveyType(14, .semibold))
                        }
                        if status == "requested" {
                            Button("承認する") { Task { await decide(true) } }
                                .font(SurveyType(18, .heavy))
                                .accessibilityIdentifier("issue-approve")
                            Button("断る", role: .destructive) { Task { await decide(false) } }
                                .font(SurveyType(16, .heavy))
                        } else if !["approved", "delivered", "denied", "expired"].contains(status) {
                            Button("申し込みを確かめる") { Task { await poll() } }
                                .font(SurveyType(16, .heavy))
                        }
                    } header: {
                        Text("申し込み")
                    }
                }
                if !message.isEmpty {
                    Section {
                        Text(message)
                            .font(SurveyType(14, .heavy))
                            .foregroundStyle(SurveyColor.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                        .font(SurveyType(17, .heavy))
                }
            }
            .task(id: eid) {
                // 承認の要る QR は、申し込みが来るまで 3 秒ごとに見る（10 分で QR が切れる）。
                guard kind.needsApproval, !eid.isEmpty else { return }
                for _ in 0..<200 {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if Task.isCancelled || ["requested", "approved", "delivered", "denied", "expired"].contains(status) { break }
                    await poll()
                }
            }
        }
        .modifier(SurveyScheme())
    }

    private var statusLine: String {
        switch status {
        case "requested": return "申し込みが来ました"
        case "approved", "delivered": return "承認しました"
        case "denied": return "断りました"
        case "expired": return "期限が切れました"
        default: return "申し込みを待っています"
        }
    }

    private func issue() async {
        let a = account.account
        let r = await account.run { () async -> ServerReply in
            switch kind {
            case .staff: return await a.newStaffQR()
            case .demoSingle: return await a.newDemoQR(poster: false, label: label)
            case .demoPoster: return await a.newDemoQR(poster: true, label: label, days: days)
            case .trial: return await a.newTrialQR()
            case .addDevice: return await a.newAddQR()
            case .transfer: return await a.newTransferQR()
            }
        }
        guard r.ok else {
            message = ArtsAccount.message(r)
            return
        }
        issued = true
        message = ""
        qrText = r.s("qr") ?? r.s("url") ?? ""
        eid = r.s("eid") ?? qrText.split(separator: ":").dropFirst(2).first.map(String.init) ?? ""
        if let at = r.s("expires_at"), let date = ArtsTime.parse(at) {
            expires = date.formatted(date: .abbreviated, time: .shortened)
        } else if let seconds = r.body["expires_in"] as? Int {
            expires = "\(seconds / 60)分"
        }
    }

    private func poll() async {
        guard !eid.isEmpty else { return }
        let a = account.account
        let r = await (kind == .staff ? a.staffStatus(eid: eid) : a.addStatus(eid: eid))
        guard r.ok else {
            message = ArtsAccount.message(r)
            return
        }
        status = r.s("status") ?? status
        let who = [r.s("kind"), r.s("name")].compactMap { $0 }.joined(separator: "・")
        requester = who.isEmpty ? "" : "申し込んだ端末: \(who)"
    }

    private func decide(_ approve: Bool) async {
        let a = account.account
        let r = await account.run { () async -> ServerReply in
            if kind == .staff { return await a.staffDecide(eid: eid, approve: approve) }
            return await a.addDecide(eid: eid, approve: approve)
        }
        if r.ok {
            status = approve ? "approved" : "denied"
            message = ""
        } else {
            message = ArtsAccount.message(r)
        }
    }
}

struct ArtsQRImage: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 280, maxHeight: 280)
                .accessibilityLabel("QR コード")
        } else {
            Text("QR を描けませんでした")
        }
    }

    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - 「QRを読む」（「データ」画面のボタン1つ。種類で自動に振り分ける）

struct ArtsQRReadButton: View {
    @EnvironmentObject private var account: ArtsAccountModel
    @State private var showsReader = false

    var body: some View {
        Button {
            showsReader = true
        } label: {
            Label("QRを読む", systemImage: "qrcode.viewfinder")
                .font(SurveyType(18, .heavy))
                .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints)
                .background(SurveyColor.blue)
                .foregroundStyle(SurveyColor.onAccent)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("read-qr")
        .sheet(isPresented: $showsReader) {
            ArtsQRReadSheet()
                .environmentObject(account)
        }
    }
}

struct ArtsQRReadSheet: View {
    @EnvironmentObject private var account: ArtsAccountModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var qr: ArtsQR?
    @State private var detail = ""
    @State private var message = ""
    @State private var done = false
    @State private var loginReady = false
    @State private var cameraDenied = false
    @State private var surveyorLogin = false

    init() {
        if LoginApprovePreview.kind != nil {
            _qr = State(initialValue: .login(payload: LoginApprovePreview.payload, isLink: false))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let qr {
                    confirm(qr)
                } else if cameraDenied {
                    Text("カメラが使えません。設定アプリで「アーツX」のカメラを許可してください。")
                        .font(SurveyType(16, .heavy))
                        .padding(24)
                } else {
                    QRCameraView { text in
                        let found = ArtsQR.classify(text)
                        qr = found
                        Task { await prepare(found) }
                    } denied: {
                        cameraDenied = true
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .bottom) {
                        Text("QR を枠に入れてください")
                            .font(SurveyType(16, .heavy))
                            .padding(10)
                            .background(.black.opacity(0.6))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                            .padding(.bottom, 30)
                    }
                }
            }
            .navigationTitle("QRを読む")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                        .font(SurveyType(17, .heavy))
                }
            }
        }
        .modifier(SurveyScheme())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("qr-read-sheet")
        .task {
            await openPreviewIfNeeded()
        }
    }

    private func confirm(_ qr: ArtsQR) -> some View {
        Form {
            Section {
                Text(title(qr))
                    .font(SurveyType(20, .heavy))
                    .accessibilityIdentifier("qr-login-title")
                Text(explain(qr))
                    .font(SurveyType(14, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("qr-login-explain")
                if !detail.isEmpty {
                    Text(detail)
                        .font(SurveyType(14, .semibold))
                        .foregroundStyle(SurveyColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !done, qr != .unknown {
                Section {
                    if case .login = qr {
                        Button("承認する") { Task { await act(qr, approve: true) } }
                            .font(SurveyType(18, .heavy))
                            .disabled(!loginReady || account.busy)
                            .accessibilityIdentifier("qr-login-approve")
                        Button("断る", role: .destructive) { Task { await act(qr, approve: false) } }
                            .font(SurveyType(16, .heavy))
                            .disabled(!loginReady || account.busy)
                            .accessibilityIdentifier("qr-login-deny")
                    } else {
                        Button(actionTitle(qr)) { Task { await act(qr, approve: true) } }
                            .font(SurveyType(18, .heavy))
                            .disabled(account.busy)
                            .accessibilityIdentifier("qr-act")
                    }
                }
            }
            if account.account.enrollWaiting, case .enroll = qr {
                Section {
                    Button("承認されたか確かめる") { Task { await pickup() } }
                        .font(SurveyType(16, .heavy))
                }
            }
            if !message.isEmpty {
                Section {
                    Text(message)
                        .font(SurveyType(15, .heavy))
                        .foregroundStyle(done ? SurveyColor.green : SurveyColor.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("qr-login-message")
                }
            }
            Section {
                Button("もう一度読む") {
                    self.qr = nil
                    detail = ""
                    message = ""
                    done = false
                    loginReady = false
                    surveyorLogin = false
                }
                .font(SurveyType(16, .heavy))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("qr-login-confirm")
    }

    private func title(_ qr: ArtsQR) -> String {
        switch qr {
        case .login: return LoginApproveCopy.title(surveyor: surveyorLogin)
        case .enroll: return "端末の登録（端末を足す・社員登録）"
        case .recover: return "なくした端末の代わりに登録"
        case .transfer: return "機種変更の引き継ぎ"
        case .join(_, let site): return "現場 \(site) への参加"
        case .storeLink: return "お試し・デモの案内"
        case .unknown: return "アーツXの QR ではありません"
        }
    }

    private func explain(_ qr: ArtsQR) -> String {
        switch qr {
        case .login: return LoginApproveCopy.explain(surveyor: surveyorLogin)
        case .enroll: return "この端末を、QR を出した人の契約（または社内）の端末として申し込みます。QR を出した端末で承認されると切り替わります。"
        case .recover: return "管理者が出した復旧の QR です。この端末を本人の端末として申し出ます。"
        case .transfer: return "前の端末の席をこの端末へ移します。前の端末では使えなくなります（30日に3回まで）。"
        case .join: return "現場に参加を申し込みます。司令塔で1台ずつ承認されます。"
        case .storeLink: return "ブラウザで開き、App Store の案内へ進みます。購入は App Store で行います。"
        case .unknown: return "このアプリで扱う QR ではありません。中身は開きません。"
        }
    }

    private func actionTitle(_ qr: ArtsQR) -> String {
        switch qr {
        case .enroll, .recover: return "申し込む"
        case .transfer: return "この端末へ移す"
        case .join: return "参加を申し込む"
        case .storeLink: return "ブラウザで開く"
        default: return "進む"
        }
    }

    /// 画面試験ではカメラも本番も使わず、承認画面だけ出す。
    private func openPreviewIfNeeded() async {
        guard let kind = LoginApprovePreview.kind else { return }
        qr = .login(payload: LoginApprovePreview.payload, isLink: false)
        applyScan(LoginApprovePreview.scanBody(surveyor: kind == "surveyor"))
    }

    /// ログインの QR は、読んだ時点で要求の中身（ブラウザ・場所・時刻）を受け取ってから承認させる。
    private func prepare(_ qr: ArtsQR) async {
        guard case .login(let payload, _) = qr else { return }
        if LoginApprovePreview.kind != nil {
            applyScan(LoginApprovePreview.scanBody(surveyor: LoginApprovePreview.isSurveyor))
            return
        }
        let a = account.account
        let r = await account.run { () async -> ServerReply in await a.loginScan(payload) }
        guard r.ok else {
            message = ArtsAccount.message(r)
            done = true
            return
        }
        applyScan(r.body)
    }

    private func applyScan(_ body: [String: Any]) {
        guard let req = body["request"] as? [String: Any] else {
            message = ArtsAccount.message(ServerReply(code: 400, body: body))
            done = true
            return
        }
        surveyorLogin = LoginApproveCopy.isSurveyor(mode: req["mode"] as? String, target: req["target"] as? String)
        var lines: [String] = []
        if let ua = req["ua"] as? String { lines.append(LoginApproveCopy.deviceLine(surveyor: surveyorLogin, ua: ua)) }
        if let ip = req["ip"] as? String { lines.append("場所（IP）: \(ip)") }
        if let at = (req["at"] as? String).flatMap(ArtsTime.parse) { lines.append("時刻: \(at.formatted(date: .omitted, time: .standard))") }
        if let target = req["target"] as? String { lines.append(LoginApproveCopy.targetLine(target)) }
        detail = lines.joined(separator: "\n")
        loginReady = (body["can_approve"] as? Bool) ?? true
        if !loginReady { message = LoginApproveCopy.locationMismatch(surveyor: surveyorLogin) }
    }

    private func act(_ qr: ArtsQR, approve: Bool) async {
        let a = account.account
        if case .storeLink(let url) = qr {
            openURL(url)
            done = true
            return
        }
        if LoginApprovePreview.kind != nil, case .login = qr {
            done = true
            message = approve ? LoginApproveCopy.approved(surveyor: surveyorLogin) : LoginApproveCopy.denied()
            return
        }
        let r = await account.run { () async -> ServerReply in
            switch qr {
            case .login(let p, _): return await a.loginDecide(p, approve: approve)
            case .enroll(let p): return await a.enrollRequest(p, name: account.deviceName)
            case .recover(let p): return await a.recoveryRedeem(p)
            case .transfer(let p): return await a.transferByQR(p)
            case .join(let p, _): return await a.join(p)
            case .storeLink, .unknown: return ServerReply(code: 400, body: ["error": "unknown"])
            }
        }
        account.adopt()
        guard r.ok else {
            message = ArtsAccount.message(r)
            // 押し直しても変わらない断り（立場・期限・使用済み）は、ボタンを下げて答えだけ見せる。
            if ArtsAccount.isFinalRefusal(r) { done = true }
            return
        }
        done = true
        switch qr {
        case .login: message = approve ? LoginApproveCopy.approved(surveyor: surveyorLogin) : LoginApproveCopy.denied()
        case .enroll: message = "申し込みました。QR を出した端末で承認されるのを待っています。"
        case .recover: message = "申し出ました。管理者の承認を待っています。"
        case .transfer: message = "この端末へ移しました。"
        case .join:
            UserDefaults.standard.set(true, forKey: ChildGuideModel.joinedKey)
            message = "参加を申し込みました。司令塔の承認を待っています。「データ」の「現場グループ（子機）」から誘導の画面を開けます。"
        default: break
        }
    }

    private func pickup() async {
        let a = account.account
        let r = await account.run { () async -> ServerReply? in await a.enrollPickup() }
        account.adopt()
        if let r, r.ok, r.s("status") == "delivered" {
            message = "登録が済みました。この端末は新しい契約の端末になりました。"
        } else if let r, r.ok {
            message = "まだ承認されていません。"
        } else if let r {
            message = ArtsAccount.message(r)
        }
    }
}

/// カメラで QR を1つ読む（AVFoundation）。読めたら止める。
struct QRCameraView: UIViewControllerRepresentable {
    let found: (String) -> Void
    let denied: () -> Void

    func makeUIViewController(context: Context) -> QRCameraController {
        let controller = QRCameraController()
        controller.found = found
        controller.denied = denied
        return controller
    }

    func updateUIViewController(_ controller: QRCameraController, context: Context) {}
}

final class QRCameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var found: ((String) -> Void)?
    var denied: (() -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { granted ? self.configure() : self.denied?() }
            }
        default:
            denied?()
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            denied?()
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning { DispatchQueue.global(qos: .userInitiated).async { self.session.stopRunning() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !delivered,
              let code = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
              let text = code.stringValue else { return }
        delivered = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.global(qos: .userInitiated).async { self.session.stopRunning() }
        found?(text)
    }
}

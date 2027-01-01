import Foundation
import SurveyCore
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Security)
import Security
#endif

/// 図面送信の長い待ち。業務口の 20 秒では足りない。
struct ZumenURLSessionHTTP: ZumenHTTP {
    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = ZumenLimits.uploadTimeout
        config.timeoutIntervalForResource = ZumenLimits.uploadTimeout
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: target)
        request.httpMethod = method
        request.timeoutInterval = ZumenLimits.uploadTimeout
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = body
        let (data, response) = try await Self.session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// 画面試験ではサーバーへ送らない。
struct ZumenMockHTTP: ZumenHTTP {
    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        if url.contains("/v1/me") {
            return (200, Data(#"{"mode":"solo","device_id":"ui"}"#.utf8))
        }
        if url.contains("/zahyo?") {
            if method == "GET" {
                return (200, ZumenMockHTTP.listBody)
            }
            return (200, Data(#"{"ten":2,"takasa_ari":0,"takasa_shurui":"不明","chui":["途中で切れた図面があります"]}"#.utf8))
        }
        if url.contains("/zumen?") {
            return (200, Data(#"{"zumen":1,"atarashii_ban":true}"#.utf8))
        }
        return (404, Data(#"{"ayamari":"その口はありません"}"#.utf8))
    }

    static var fixtureCSV: Data { Data("点名,北,東\nT1,0,0\nT2,1,1\n".utf8) }

    static var listBody: Data {
        let sha = ZumenDigest.sha256Hex(fixtureCSV)
        let json = """
        {"na":"試験座標.csv","sha256":"\(sha)","kazu":2,"takasa_shurui":"不明","kei":null,"chui":["高さは不明です"],"kara":0,"tsugi":null,"ten":[{"na":"T1","x":0,"y":0,"z":null},{"na":"T2","x":1,"y":1,"z":null}]}
        """
        return Data(json.utf8)
    }
}

enum ZumenLaunch {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }
    static var uiTest: Bool { arguments.contains("-surveyUITest") }
    static var mock: Bool { uiTest || arguments.contains("-zumenSendMock") }
    static var childPreview: Bool { arguments.contains("-zumenChildPreview") }
    static var fixture: Bool { arguments.contains("-zumenSendFixture") }
    static var sharedSitePreview: Bool { arguments.contains("-zumenSharedSitePreview") }
    static var mockSlow: Bool { arguments.contains("-zumenSendMockSlow") }
    static var mockPartial: Bool { arguments.contains("-zumenSendMockPartial") }
    static var mockOffline: Bool { arguments.contains("-zumenSendMockOffline") }
    static var mockNoList: Bool { arguments.contains("-zumenSendMockNoList") }
}

/// 測量士の印。司令塔と同じ Keychain に置き、UserDefaults には残さない。ログにも出さない。
enum ZumenSurveyorStore {
    static let leftoverKey = "arts.zumen.surveyor"
    private static let service = "arts.survey.command-tower"
    private static let account = "surveyor"

    static var token: String? {
        get {
            migrateLeftover()
            let stored = load()
            return stored.isEmpty ? nil : stored
        }
        set {
            UserDefaults.standard.removeObject(forKey: leftoverKey)
            save(newValue ?? "")
        }
    }

    static func clear() {
        token = nil
    }

    private static func migrateLeftover() {
        guard let leftover = UserDefaults.standard.string(forKey: leftoverKey), !leftover.isEmpty else {
            UserDefaults.standard.removeObject(forKey: leftoverKey)
            return
        }
        if load().isEmpty {
            save(leftover)
        }
        UserDefaults.standard.removeObject(forKey: leftoverKey)
    }

    private static func save(_ token: String) {
        #if canImport(Security)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !token.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
        #endif
    }

    private static func load() -> String {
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
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
        #else
        return ""
        #endif
    }
}

/// 送信の途中止め。MainActor の外からも読める。
final class ZumenCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set(_ next: Bool) {
        lock.lock()
        value = next
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@MainActor
final class ZumenSendSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case chooseCoordinate
        case confirm
        case sending
        case done
        case partial
        case offline
        case blocked
    }

    @Published var phase: Phase = .idle
    @Published var plan = ZumenPlan(drawings: [], coordinates: [], chosenCoordinate: nil, blocked: [])
    @Published var progressDone = 0
    @Published var progressTotal = 0
    @Published var outcome: ZumenSendOutcome?
    @Published var notice = ""
    @Published var chosenCoordinateName = ""
    @Published var returnedList: ZumenReturnedList?
    @Published var uploadNotes: [String] = []
    @Published var listNotice = ""
    @Published var importedSHA256 = ""
    @Published var uploadedSHA256 = ""
    @Published var destinationText = ""
    @Published var allowDeviceOnly = false
    @Published var offersDeviceOnly = false
    @Published var pendingReturnedZone = false
    @Published var sentDrawingNames: [String] = []
    private var sentGeneratedCoordinates = false

    private var files: [ZumenFile] = []
    private var sendTask: Task<Void, Never>?
    private let cancelFlag = ZumenCancelFlag()
    private weak var field: FieldModel?
    private var account: ArtsAccount?
    private var businessSiteID: String?
    private var commanderHint = false
    /// 確認画面と記憶に使う共有現場。端末側が空でも `/v1/me` の `S-…` を入れる。
    private var confirmSharedSiteID: String?

    var isChild: Bool {
        ZumenLaunch.childPreview || UserDefaults.standard.bool(forKey: "arts.child.joined")
    }

    func attach(field: FieldModel, account: ArtsAccount, businessSiteID: String?, commanderHint: Bool) {
        self.field = field
        self.account = account
        self.businessSiteID = businessSiteID
        self.commanderHint = commanderHint
        reload()
    }

    func reload() {
        guard let field, let project = field.drawing.project else {
            files = []
            plan = ZumenPlanBuilder.plan(files: [])
            return
        }
        if ZumenLaunch.fixture {
            seedFixture(field: field, project: project)
        }
        let zone = field.drawing.project?.zone ?? field.drawing.zone
        try? ZumenSiteFiles.refreshGeneratedCoordinates(
            points: field.basicPoints(),
            zone: zone,
            projectName: project.name,
            at: field.drawing.projectsRoot
        )
        files = ZumenSiteFiles.collect(projectName: project.name, at: field.drawing.projectsRoot)
        plan = ZumenPlanBuilder.plan(files: files, chosenCoordinateName: chosenCoordinateName.isEmpty ? nil : chosenCoordinateName)
        sentDrawingNames = ZumenSentStore.load(projectName: project.name, at: field.drawing.projectsRoot)
    }

    func begin() {
        reload()
        notice = ""
        outcome = nil
        returnedList = nil
        uploadNotes = []
        listNotice = ""
        importedSHA256 = ""
        uploadedSHA256 = ""
        allowDeviceOnly = false
        confirmSharedSiteID = sharedSiteID(from: businessSiteID)
        pendingReturnedZone = false
        refreshDestinationPreview()
        if plan.needsCoordinateChoice {
            phase = .chooseCoordinate
            return
        }
        if plan.sendItems.isEmpty {
            notice = plan.blocked.first?.reason ?? "送る図面も座標もありません。"
            phase = .blocked
            return
        }
        phase = .confirm
    }

    func chooseCoordinate(_ name: String) {
        chosenCoordinateName = name
        plan = ZumenPlanBuilder.plan(files: files, chosenCoordinateName: name)
        refreshDestinationPreview()
        phase = .confirm
    }

    func chooseDeviceOnly() {
        allowDeviceOnly = true
        destinationText = ZumenCopy.deviceDestination
        offersDeviceOnly = false
    }

    private func refreshDestinationPreview() {
        let shared = confirmSharedSiteID != nil
        offersDeviceOnly = shared
        if shared, !allowDeviceOnly {
            destinationText = ZumenCopy.sharedDestination
        } else {
            destinationText = ZumenCopy.deviceDestination
        }
    }

    private func sharedSiteID(from raw: String?) -> String? {
        let site = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard ZumenSite.isShared(site), ZumenSite.isAllowed(site) else { return nil }
        return site
    }

    func cancel() {
        cancelFlag.set(true)
        sendTask?.cancel()
        if phase == .sending {
            phase = .partial
        } else {
            phase = .idle
        }
    }

    func close() {
        cancelFlag.set(true)
        sendTask?.cancel()
        phase = .idle
        outcome = nil
        notice = ""
        returnedList = nil
        uploadNotes = []
        listNotice = ""
    }

    func send() {
        cancelFlag.set(false)
        phase = .sending
        progressDone = 0
        progressTotal = max(plan.sendItems.count, 1)
        sendTask = Task { await runSend(items: plan.sendItems) }
    }

    func sendRest() {
        let rest: [ZumenFile]
        if let remaining = outcome?.remaining, !remaining.isEmpty {
            rest = remaining
        } else {
            rest = failedItems()
        }
        guard !rest.isEmpty else { return }
        cancelFlag.set(false)
        phase = .sending
        progressDone = 0
        progressTotal = rest.count
        sendTask = Task { await runSend(items: rest) }
    }

    private func failedItems() -> [ZumenFile] {
        let names = Set((outcome?.failures ?? []).map(\.name))
        return plan.sendItems.filter { names.contains($0.name) }
    }

    private func runSend(items: [ZumenFile]) async {
        guard let account else {
            phase = .offline
            notice = ZumenCopy.offline
            return
        }
        if ZumenLaunch.mock {
            await finishMock(items: items)
            return
        }
        sentGeneratedCoordinates = false
        if let field, let project = field.drawing.project, let chosen = items.first(where: { $0.kind == .coordinate }) {
            sentGeneratedCoordinates = ZumenSiteFiles.isGeneratedCoordinate(
                fileName: chosen.name,
                projectName: project.name,
                at: field.drawing.projectsRoot
            )
        }
        guard let identity = account.identity else {
            phase = .blocked
            notice = "この端末の登録が確かめられません。アプリを開き直してください。"
            return
        }
        let surveyor = ZumenSurveyorStore.token
        let client = ZumenClient(
            base: account.base,
            identity: ZumenIdentity(deviceId: identity.deviceId, token: identity.token, surveyorToken: surveyor),
            http: ZumenURLSessionHTTP()
        )
        let previewShared = destinationText == ZumenCopy.sharedDestination
        let me = await client.me(includeSurveyor: surveyor != nil || commanderHint)
        if case let .success(info) = me, info.isCommander, let site = sharedSiteID(from: info.siteID) {
            confirmSharedSiteID = site
        }
        let sharedConnected = confirmSharedSiteID != nil || businessSiteID?.hasPrefix("S-") == true
        let choice = ZumenSite.decide(
            me: me,
            surveyorToken: surveyor,
            deviceSiteID: field?.drawing.project?.id ?? "local",
            sharedSiteConnected: sharedConnected,
            allowDeviceOnly: allowDeviceOnly
        )
        let site: String
        let includeSurveyor: Bool
        switch choice {
        case .child:
            phase = .blocked
            notice = ZumenCopy.childNotice
            return
        case let .stop(reason, offline):
            phase = offline ? .offline : .blocked
            notice = reason
            return
        case let .send(resolved, surveyorHeader):
            site = resolved
            includeSurveyor = surveyorHeader
            if ZumenSite.shouldRedisplaySharedConfirm(
                previewShared: previewShared,
                allowDeviceOnly: allowDeviceOnly,
                resolvedSite: resolved
            ) {
                destinationText = ZumenCopy.sharedDestination
                offersDeviceOnly = true
                allowDeviceOnly = false
                phase = .confirm
                return
            }
            destinationText = ZumenSite.isShared(resolved) ? ZumenCopy.sharedDestination : ZumenCopy.deviceDestination
        }
        if cancelFlag.get() { return }
        let flag = cancelFlag
        let outcome = await ZumenSender.send(
            items: items,
            site: site,
            client: client,
            includeSurveyor: includeSurveyor,
            read: { file in
                guard let url = file.url else { throw CocoaError(.fileReadNoSuchFile) }
                return try Data(contentsOf: url)
            },
            isCancelled: { flag.get() },
            onProgress: { done, total in
                Task { @MainActor [weak self] in
                    self?.progressDone = done
                    self?.progressTotal = total
                }
            }
        )
        // 送り終わりは一覧の取得を待たない。取得が遅くても閉じられる。
        apply(outcome)
        rememberDrawingDestination(items: items, succeeded: outcome.allSucceeded)
        if outcome.allSucceeded, !isChild, outcome.uploadedCoordinateSHA256 != nil {
            await fetchReturnedList(client: client, site: site, includeSurveyor: includeSurveyor, outcome: outcome)
        }
    }

    private func fetchReturnedList(client: ZumenClient, site: String, includeSurveyor: Bool, outcome: ZumenSendOutcome) async {
        uploadedSHA256 = outcome.uploadedCoordinateSHA256 ?? ""
        uploadNotes = outcome.uploadNotes
        switch await ZumenCoordinateFetch.fetchAll(
            site: site,
            client: client,
            includeSurveyor: includeSurveyor,
            uploadedSHA256: outcome.uploadedCoordinateSHA256
        ) {
        case let .list(list):
            guard phase == .done else { return }
            returnedList = list
            listNotice = ""
        case .unavailable:
            guard phase == .done else { return }
            returnedList = nil
            listNotice = ""
        case let .failed(failure):
            guard phase == .done else { return }
            returnedList = nil
            listNotice = failure.reason
        }
    }

    func importReturnedList() {
        guard let list = returnedList else { return }
        if importedSHA256 == list.sha256 {
            listNotice = ZumenCopy.alreadyImported
            return
        }
        if !uploadedSHA256.isEmpty, uploadedSHA256.lowercased() != list.sha256 {
            listNotice = ZumenCopy.hashMismatch
            return
        }
        guard let field else { return }
        applyImport(field.importReturnedCoordinates(list), list: list)
    }

    func importReturnedList(zone: Int) {
        guard let list = returnedList, let field else { return }
        applyImport(field.importReturnedCoordinates(list, chosenZone: zone), list: list)
    }

    private func applyImport(_ result: FieldModel.ReturnedImport, list: ZumenReturnedList) {
        switch result {
        case let .imported(note):
            importedSHA256 = list.sha256
            pendingReturnedZone = false
            listNotice = note
        case .needsZone:
            pendingReturnedZone = true
            listNotice = ZumenCopy.chooseZone
        case let .failed(reason):
            pendingReturnedZone = false
            listNotice = reason
        }
    }

    var showsImportButton: Bool {
        returnedList != nil && importedSHA256 != returnedList?.sha256 && !sentGeneratedCoordinates
    }

    private func finishMock(items: [ZumenFile]) async {
        sentGeneratedCoordinates = false
        if let field, let project = field.drawing.project, let chosen = items.first(where: { $0.kind == .coordinate }) {
            sentGeneratedCoordinates = ZumenSiteFiles.isGeneratedCoordinate(
                fileName: chosen.name,
                projectName: project.name,
                at: field.drawing.projectsRoot
            )
        }
        if ZumenLaunch.mockOffline {
            apply(ZumenSendOutcome(
                drawingsSent: 0,
                coordinatePoints: 0,
                failures: [],
                remaining: items,
                offline: true,
                cancelled: false
            ))
            return
        }
        progressTotal = items.count
        progressDone = 1
        if ZumenLaunch.mockSlow {
            // 画面試験の撮影用。本番の送信経路では使わない。
            try? await Task.sleep(nanoseconds: 40_000_000_000)
        } else {
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        progressDone = items.count
        if cancelFlag.get() {
            apply(ZumenSendOutcome(
                drawingsSent: 0,
                coordinatePoints: 0,
                failures: [],
                remaining: items,
                offline: false,
                cancelled: true
            ))
            return
        }
        if ZumenLaunch.mockPartial {
            let failed = items.first
            let rest = Array(items.dropFirst())
            let failures: [ZumenFailure]
            if let failed {
                failures = [ZumenFailure(name: failed.name, reason: "ファイルが空です")]
            } else {
                failures = []
            }
            apply(ZumenSendOutcome(
                drawingsSent: rest.filter { $0.kind == .drawing }.count,
                coordinatePoints: rest.contains { $0.kind == .coordinate } ? 2 : 0,
                failures: failures,
                remaining: failed.map { [$0] } ?? [],
                offline: false,
                cancelled: false
            ))
            return
        }
        let drawings = items.filter { $0.kind == .drawing }.count
        let hasCoordinate = items.contains { $0.kind == .coordinate }
        let points = hasCoordinate ? 2 : 0
        let sha = hasCoordinate ? ZumenDigest.sha256Hex(ZumenMockHTTP.fixtureCSV) : nil
        let outcome = ZumenSendOutcome(
            drawingsSent: drawings,
            coordinatePoints: points,
            failures: [],
            remaining: [],
            offline: false,
            cancelled: false,
            uploadNotes: hasCoordinate ? ["途中で切れた図面があります"] : [],
            uploadedCoordinateSHA256: sha,
            uploadedCoordinateName: hasCoordinate ? "試験座標.csv" : nil
        )
        uploadNotes = outcome.uploadNotes
        uploadedSHA256 = sha ?? ""
        if hasCoordinate, !isChild, !ZumenLaunch.mockNoList,
           let page = ZumenCoordinatePage.parse(ZumenMockHTTP.listBody) {
            returnedList = ZumenReturnedList(
                name: page.name,
                sha256: page.sha256,
                count: page.count,
                heightKind: page.heightKind,
                zone: page.zone,
                notes: page.notes,
                points: page.points
            )
        } else {
            returnedList = nil
        }
        apply(outcome)
        rememberDrawingDestination(items: items, succeeded: outcome.allSucceeded)
    }

    private func rememberDrawingDestination(items: [ZumenFile], succeeded: Bool) {
        guard let field, let project = field.drawing.project else { return }
        switch ZumenDrawingSendMemory.afterSend(
            sentDrawings: items.contains { $0.kind == .drawing },
            succeeded: succeeded,
            explicitDeviceOnly: allowDeviceOnly,
            sharedSiteID: confirmSharedSiteID ?? businessSiteID
        ) {
        case .unchanged:
            return
        case .clear:
            try? ZumenSentStore.clearDeviceOnly(projectName: project.name, at: field.drawing.projectsRoot)
        case let .deviceOnly(sharedSiteID):
            try? ZumenSentStore.saveDeviceOnly(
                sharedSiteID: sharedSiteID,
                projectName: project.name,
                at: field.drawing.projectsRoot
            )
        }
    }

    private func apply(_ outcome: ZumenSendOutcome) {
        self.outcome = outcome
        if outcome.offline {
            phase = .offline
            notice = ZumenCopy.offline
        } else if outcome.cancelled {
            phase = .partial
            notice = "やめました。"
        } else if !outcome.failures.isEmpty {
            phase = .partial
            notice = outcome.partialText
        } else {
            phase = .done
            notice = outcome.doneText
            rememberSentDrawings()
        }
    }

    private func rememberSentDrawings() {
        guard let field, let project = field.drawing.project else { return }
        let names = plan.drawings.map(\.name)
        let merged = Array(Set(sentDrawingNames + names)).sorted()
        sentDrawingNames = merged
        try? ZumenSentStore.save(merged, projectName: project.name, at: field.drawing.projectsRoot)
    }

    private func seedFixture(field: FieldModel, project: SurveyProject) {
        let root = field.drawing.projectsRoot
        guard let directory = try? ProjectStore.projectDirectory(project.name, at: root) else { return }
        let dxf = directory.appendingPathComponent("設計/試験図面.dxf")
        if !FileManager.default.fileExists(atPath: dxf.path) {
            try? Data("0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n".utf8).write(to: dxf)
        }
        let csv = directory.appendingPathComponent("座標簿/試験座標.csv")
        if !FileManager.default.fileExists(atPath: csv.path) {
            try? ZumenMockHTTP.fixtureCSV.write(to: csv)
        }
    }
}

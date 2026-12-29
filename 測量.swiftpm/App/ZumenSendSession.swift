import Foundation
import SurveyCore
#if canImport(UIKit)
import UIKit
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
            return (200, Data(#"{"ten":2,"takasa_ari":0,"takasa_shurui":"不明","chui":[]}"#.utf8))
        }
        if url.contains("/zumen?") {
            return (200, Data(#"{"zumen":1,"atarashii_ban":true}"#.utf8))
        }
        return (404, Data(#"{"ayamari":"その口はありません"}"#.utf8))
    }
}

enum ZumenLaunch {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }
    static var uiTest: Bool { arguments.contains("-surveyUITest") }
    static var mock: Bool { uiTest || arguments.contains("-zumenSendMock") }
    static var childPreview: Bool { arguments.contains("-zumenChildPreview") }
    static var fixture: Bool { arguments.contains("-zumenSendFixture") }
    static var mockSlow: Bool { arguments.contains("-zumenSendMockSlow") }
    static var mockPartial: Bool { arguments.contains("-zumenSendMockPartial") }
    static var mockOffline: Bool { arguments.contains("-zumenSendMockOffline") }
}

enum ZumenSurveyorStore {
    static let key = "arts.zumen.surveyor"

    static var token: String? {
        get { UserDefaults.standard.string(forKey: key) }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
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

    private var files: [ZumenFile] = []
    private var sendTask: Task<Void, Never>?
    private let cancelFlag = ZumenCancelFlag()
    private weak var field: FieldModel?
    private var account: ArtsAccount?
    private var businessSiteID: String?
    private var commanderHint = false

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
        files = ZumenSiteFiles.collect(projectName: project.name, at: field.drawing.projectsRoot)
        if files.filter({ $0.kind == .coordinate }).isEmpty {
            let points = field.basicPoints()
            if !points.isEmpty {
                let zone = field.drawing.project?.zone ?? field.drawing.zone
                let data = CoordinateDelivery.data(points, format: .csv, zone: zone)
                try? ZumenSiteFiles.saveCoordinateOriginal(
                    data: data,
                    fileName: "座標一覧.csv",
                    projectName: project.name,
                    at: field.drawing.projectsRoot
                )
                files = ZumenSiteFiles.collect(projectName: project.name, at: field.drawing.projectsRoot)
            }
        }
        plan = ZumenPlanBuilder.plan(files: files, chosenCoordinateName: chosenCoordinateName.isEmpty ? nil : chosenCoordinateName)
    }

    func begin() {
        reload()
        notice = ""
        outcome = nil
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
        phase = .confirm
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
        guard let identity = account.identity else {
            phase = .blocked
            notice = "この端末の登録が確かめられません。アプリを開き直してください。"
            return
        }
        let surveyor = commanderHint ? ZumenSurveyorStore.token : nil
        let client = ZumenClient(
            base: account.base,
            identity: ZumenIdentity(deviceId: identity.deviceId, token: identity.token, surveyorToken: surveyor),
            http: ZumenURLSessionHTTP()
        )
        var site = ZumenSite.number(businessSiteID: businessSiteID, deviceSiteID: field?.drawing.project?.id ?? "local")
        var includeSurveyor = commanderHint && surveyor != nil
        switch await client.me(includeSurveyor: includeSurveyor || commanderHint) {
        case let .success(me):
            if me.isChild {
                phase = .blocked
                notice = ZumenCopy.childNotice
                return
            }
            includeSurveyor = me.isCommander
            if me.isCommander, surveyor == nil {
                includeSurveyor = false
            }
            site = ZumenSite.number(
                businessSiteID: me.siteID ?? businessSiteID,
                deviceSiteID: field?.drawing.project?.id ?? "local"
            )
        case let .failure(failure):
            if failure.reason == ZumenCopy.offline {
                phase = .offline
                notice = ZumenCopy.offline
                return
            }
            notice = failure.reason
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
        apply(outcome)
    }

    private func finishMock(items: [ZumenFile]) async {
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
        let pause: UInt64 = ZumenLaunch.mockSlow ? 1_200_000_000 : 80_000_000
        for (index, _) in items.enumerated() {
            if cancelFlag.get() { break }
            progressDone = index + 1
            try? await Task.sleep(nanoseconds: pause)
        }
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
        let points = items.contains { $0.kind == .coordinate } ? 2 : 0
        apply(ZumenSendOutcome(
            drawingsSent: drawings,
            coordinatePoints: points,
            failures: [],
            remaining: [],
            offline: false,
            cancelled: false
        ))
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
        }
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
            try? Data("点名,北,東\nT1,0,0\nT2,1,1\n".utf8).write(to: csv)
        }
    }
}

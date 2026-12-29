import Foundation
import ArtsAdvance
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 画面試験用の合成の業務口。`command-tower.invalid` 以外には出さない。鍵もトークンも仮。
enum CommandTowerConnectMock {
    static let host = "command-tower.invalid"
    static let deviceID = "ui-ipad"
    static let deviceToken = "ui-device-token"
    static let surveyorToken = "ui-surveyor-token"
    static let siteID = "MOCKSITE"
    static let qr = "login:v1:0123456789abcdef0123456789abcdef:UiSurveyorLoginTok0001"
    static let qid = "0123456789abcdef0123456789abcdef"

    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerConnectMock")
    }

    static var approve: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerConnectMockApprove")
    }

    static var expired: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerConnectMockExpired")
    }

    static var noSite: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerConnectMockNoSite")
    }

    static var restore: Bool {
        ProcessInfo.processInfo.arguments.contains("-commandTowerConnectMockRestore")
    }

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommandTowerConnectGateway.self]
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }

    static func reset() {
        CommandTowerConnectGateway.reset()
    }
}

final class CommandTowerConnectGateway: URLProtocol {
    private static let lock = NSLock()
    private static var polls = 0
    private static var issued = 0
    private static var approved = false

    static func reset() {
        lock.lock()
        polls = 0
        issued = 0
        approved = CommandTowerConnectMock.restore
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == CommandTowerConnectMock.host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = Self.normalized(request.url?.path ?? "")
        let method = request.httpMethod ?? "GET"
        let (code, body) = Self.reply(method: method, path: path)
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://command-tower.invalid/")!,
            statusCode: code,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func normalized(_ path: String) -> String {
        if path.hasPrefix("/field/") { return String(path.dropFirst("/field".count)) }
        if path == "/field" { return "/" }
        return path
    }

    private static func reply(method: String, path: String) -> (Int, [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        switch (method, path) {
        case ("POST", "/v1/login/qr"):
            issued += 1
            polls = 0
            approved = false
            return (200, [
                "qid": CommandTowerConnectMock.qid,
                "expires_in": 60,
                "qr": CommandTowerConnectMock.qr,
            ])
        case ("GET", "/v1/login/qr/\(CommandTowerConnectMock.qid)"):
            polls += 1
            if CommandTowerConnectMock.expired && issued <= 1 {
                return (410, ["status": "expired"])
            }
            if CommandTowerConnectMock.approve {
                approved = true
                return (200, ["status": "approved", "surveyor_token": CommandTowerConnectMock.surveyorToken, "expires_in": 28800])
            }
            return (200, ["status": polls > 1 ? "scanned" : "pending"])
        case ("GET", "/v1/me"):
            if !approved && !CommandTowerConnectMock.restore {
                return (200, ["device_id": CommandTowerConnectMock.deviceID, "kind": "ipad", "mode": "standalone"])
            }
            if CommandTowerConnectMock.noSite {
                return (200, ["device_id": CommandTowerConnectMock.deviceID, "kind": "ipad", "mode": "commander"])
            }
            return (200, [
                "device_id": CommandTowerConnectMock.deviceID,
                "kind": "ipad",
                "mode": "commander",
                "site_id": CommandTowerConnectMock.siteID,
                "site_no": "000001",
                "crs": "JGD2011/9",
            ])
        case ("GET", "/v1/sites/\(CommandTowerConnectMock.siteID)/board"):
            return (200, board())
        case ("GET", "/v1/sites/\(CommandTowerConnectMock.siteID)/points"):
            return (200, [
                "assign_version": 1,
                "points": [
                    ["pid": "P1", "name": "P1", "rover_no": "R01"],
                    ["pid": "P2", "name": "P2", "rover_no": "R01"],
                    ["pid": "P3", "name": "P3", "rover_no": "R02"],
                    ["pid": "P4", "name": "P4", "rover_no": "R02"],
                ],
            ])
        case ("GET", "/v1/sites/\(CommandTowerConnectMock.siteID)/requests"):
            return (200, ["children": 0, "cap": 10, "requests": []])
        case ("GET", "/v1/sites/\(CommandTowerConnectMock.siteID)/manifest"):
            return (200, manifestReply())
        default:
            return (200, ["ok": true])
        }
    }

    private static func board() -> [String: Any] {
        [
            "site_id": CommandTowerConnectMock.siteID,
            "site_no": "000001",
            "site_name": "接続試験の現場",
            "crs": "JGD2011/9",
            "assign_version": 1,
            "rovers": [
                rover("R01", device: "dev-r01", lat: 35.67105, lon: 139.69455, heading: 10),
                rover("R02", device: "dev-r02", lat: 35.67185, lon: 139.69585, heading: 80),
            ],
        ]
    }

    /// 代々木公園の中央広場付近。約200m四方で、一点だけに寄らない縮尺にする。
    private static func manifestReply() -> [String: Any] {
        let body: [String: Any] = [
            "format": "artsx-pack/1",
            "site_id": CommandTowerConnectMock.siteID,
            "version": 1,
            "crs": "JGD2011/9",
            "points": [
                ["pid": "P1", "name": "P1", "work_class": "stakeout", "lat": 35.67085, "lon": 139.69435],
                ["pid": "P2", "name": "P2", "work_class": "stakeout", "lat": 35.67085, "lon": 139.69615],
                ["pid": "P3", "name": "P3", "work_class": "stakeout", "lat": 35.67215, "lon": 139.69435],
                ["pid": "P4", "name": "P4", "work_class": "stakeout", "lat": 35.67215, "lon": 139.69615],
            ],
            "files": [],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return ["version": 1, "manifest_json": json, "manifest_sha256": SHA256Hex.of(Data(json.utf8))]
    }

    private static func rover(_ no: String, device: String, lat: Double, lon: Double, heading: Double) -> [String: Any] {
        [
            "rover_no": no,
            "device_id": device,
            "stale": false,
            "at": "2026-12-29T00:00:00Z",
            "assigned": 2,
            "done": 0,
            "adopted": 0,
            "status": [
                "fix": "FIX",
                "lat": lat,
                "lon": lon,
                "heading": heading,
                "hacc": 0.02,
                "battery": 80,
                "correction": ["ok": true, "source": "NTRIP", "age_s": 1.0],
            ],
        ]
    }
}

/// iPhone の承認画面を、カメラなしで出す画面試験用。
enum LoginApprovePreview {
    static var kind: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-loginApprovePreview"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static var isSurveyor: Bool { kind == "surveyor" }

    static let payload = "login:v1:0123456789abcdef0123456789abcdef:UiSurveyorLoginTok0001"

    static func scanBody(surveyor: Bool) -> [String: Any] {
        if surveyor {
            return [
                "ok": true,
                "can_approve": true,
                "request": [
                    "ua": "iPad",
                    "ip": "127.0.0.1",
                    "at": "2026-12-29T00:00:00Z",
                    "mode": "surveyor",
                    "same_device": false,
                    "target": "ipad:ui-ipad",
                ],
            ]
        }
        return [
            "ok": true,
            "can_approve": true,
            "request": [
                "ua": "Safari",
                "ip": "127.0.0.1",
                "at": "2026-12-29T00:00:00Z",
                "mode": "admin",
                "same_device": true,
                "target": "portal",
            ],
        ]
    }
}

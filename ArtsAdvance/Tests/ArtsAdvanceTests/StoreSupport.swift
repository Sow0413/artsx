import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ArtsAdvance

/// 手で進める時計。sleep は待たずに時刻を進める。limit 回目の sleep で止める（run() の試験）。
final class ManualClock: AdvanceClock, @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    private(set) var sleeps = 0
    var limit: Int?
    init(_ t: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.t = t }
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return t }
    func advance(_ s: TimeInterval) { lock.lock(); t = t.addingTimeInterval(s); lock.unlock() }
    func sleep(seconds: TimeInterval) async throws { if step(seconds) { throw CancellationError() } }
    private func step(_ seconds: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        sleeps += 1; let stop = limit.map { sleeps > $0 } ?? false
        if !stop { t = t.addingTimeInterval(seconds) }
        return stop
    }
}

/// 手元の偽サーバ（URLProtocol。外へは出ない）。試験ごとに handler を差し替える。
final class StubServer: URLProtocol {
    typealias Handler = (_ method: String, _ path: String, _ body: [String: Any]?) -> (Int, Any)
    struct Hit { let method: String; let path: String; let query: String?; let body: [String: Any]? }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: Handler = { _, _, _ in (404, ["error": "no_route"]) }
    nonisolated(unsafe) private static var _hits: [Hit] = []
    static func set(_ h: @escaping Handler) { lock.lock(); _handler = h; _hits = []; lock.unlock() }
    static var hits: [Hit] { lock.lock(); defer { lock.unlock() }; return _hits }
    static func count(_ method: String, _ path: String) -> Int { hits.filter { $0.method == method && $0.path == path }.count }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let path = request.url?.path ?? "", method = request.httpMethod ?? "GET"
        var body = request.httpBody
        if body == nil, let s = request.httpBodyStream {
            s.open(); var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
            s.close(); body = d
        }
        let j = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        Self.lock.lock(); Self._hits.append(Hit(method: method, path: path, query: request.url?.query, body: j)); let h = Self._handler; Self.lock.unlock()
        let (code, out) = h(method, path, j)
        if code == -1 { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let data = (out as? Data) ?? (try! JSONSerialization.data(withJSONObject: out))   // Data はそのまま（パックのファイル）
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    static func commander(surveyor: String? = "sv-token") -> Commander {
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubServer.self]
        let c = GatewayClient(config: .init(baseURL: URL(string: "http://stub.invalid/")!, deviceID: "iA", token: { "t" }), session: URLSession(configuration: cfg))
        c.surveyorToken = surveyor
        return Commander(client: c)
    }
}

/// 合成の現場（座標・案件は架空）。
enum Synth {
    static func rover(_ no: String, fix: String? = "FIX", at: String? = "2026-12-15T00:00:00Z", stale: Bool = false, lat: Double = 30.0,
                      assigned: Int = 0, done: Int = 0) -> [String: Any] {
        var r: [String: Any] = ["rover_no": no, "device_id": "dev-\(no)", "stale": stale, "assigned": assigned, "done": done, "adopted": 0]
        if let fix { r["status"] = ["lat": lat, "lon": 135.0, "fix": fix, "hacc": 0.01, "battery": 77, "heading": 90,
                                    "correction": ["source": "NTRIP", "age_s": 1.2, "ok": true]]; r["at"] = at ?? NSNull() }
        else { r["status"] = NSNull(); r["at"] = NSNull() }
        return r
    }
    static func board(_ rs: [[String: Any]], version: Int = 1) -> [String: Any] {
        ["site_id": "S-1", "site_no": "123456", "crs": "JGD2011/6", "cap": 10, "assign_version": version, "rovers": rs]
    }
    static func plan(_ n: Int) -> [PlannedPoint] { (1...n).map { PlannedPoint(name: "P\($0)", northing: Double($0), easting: 0) } }
    static func obs(_ name: String) -> ObservedMark { ObservedMark(name: name, workID: "w", solution: .fix, northing: 0, easting: 0) }
}

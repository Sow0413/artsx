import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 業務口（VPS）への接続先と、この端末の鍵。鍵は端末のキーチェーンから渡す（ここには保存しない）。
public struct GatewayConfig: Sendable {
    public var baseURL: URL
    public var deviceID: String
    public var token: @Sendable () -> String
    public init(baseURL: URL, deviceID: String, token: @escaping @Sendable () -> String) {
        self.baseURL = baseURL; self.deviceID = deviceID; self.token = token
    }
}

/// 業務口の返事の種類。画面はこれで出し分ける（どこで落ちたかをサーバは言わないので、言える範囲だけ）。
public enum GatewayError: Error, Equatable, Sendable {
    case unauthorized                 // 401 鍵が無いか止められた → 単独に落として鍵の確認へ
    case forbidden(String)            // 403 役割・契約・席・メンバーでない
    case notFound(String)             // 404
    case conflict(String)             // 409 使用済み・上限・版の食い違い・他の現場に参加中
    case expired                      // 410 札・QR の期限切れ
    case tooLarge                     // 413
    case rateLimited                  // 429
    case upstreamDown                 // 503 艦（P510）につながらない → 貯めて後で再送
    case badResponse(Int)
    case transport(String)            // 圏外など
    public var isRetryable: Bool {
        switch self { case .upstreamDown, .rateLimited, .transport: return true; default: return false }
    }
}

/// 業務口の呼び出し。端末の鍵は `Authorization: Device <id> <鍵>`、測量士のセッションは `X-Arts-Surveyor`。
public final class GatewayClient: @unchecked Sendable {
    public let config: GatewayConfig
    let session: URLSession
    /// 司令塔の時だけ入る（QR 承認で受け取る）。端末の外には出さない。
    public var surveyorToken: String?

    public init(config: GatewayConfig, session: URLSession = .shared) {
        self.config = config; self.session = session
    }

    func makeRequest(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:]) -> URLRequest {
        // 業務口は base の後ろ（例 https://…/field）。"/v1/…" を relativeTo で付けると base の道（/field）が消えるので、つないで作る。
        var base = config.baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let joined = path.hasPrefix("/") ? base + path : base + "/" + path
        var r = URLRequest(url: URL(string: joined)!)
        r.httpMethod = method
        r.setValue("Device \(config.deviceID) \(config.token())", forHTTPHeaderField: "Authorization")
        if let s = surveyorToken { r.setValue(s, forHTTPHeaderField: "X-Arts-Surveyor") }
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.timeoutInterval = 30
        return r
    }

    /// 1回呼ぶ。JSON を辞書で返す（形の検査は呼び手の型で）。配列の返事は空の辞書にする。
    @discardableResult
    public func call(_ method: String, _ path: String, json: Any? = nil, headers: [String: String] = [:]) async throws -> [String: Any] {
        let any = try await callAny(method, path, json: json, headers: headers)
        return any as? [String: Any] ?? [:]
    }

    /// 辞書でも配列でも返す。差異の一覧は配列。
    public func callAny(_ method: String, _ path: String, json: Any? = nil, headers: [String: String] = [:]) async throws -> Any {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: makeRequest(method, path, body: body, headers: headers)) }
        catch { throw GatewayError.transport(String(describing: type(of: error))) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let parsed = try? JSONSerialization.jsonObject(with: data)
        let obj = parsed as? [String: Any] ?? [:]
        let reason = obj["error"] as? String ?? ""
        switch code {
        case 200..<300: return parsed ?? [:]
        case 401: throw GatewayError.unauthorized
        case 403: throw GatewayError.forbidden(reason)
        case 404: throw GatewayError.notFound(reason)
        case 409: throw GatewayError.conflict(reason)
        case 410: throw GatewayError.expired
        case 413: throw GatewayError.tooLarge
        case 429: throw GatewayError.rateLimited
        case 503: throw GatewayError.upstreamDown
        default: throw GatewayError.badResponse(code)
        }
    }

    /// 生のバイト（パックのファイル）。X-SHA256 と中身が合わなければ捨てる。
    public func download(_ path: String) async throws -> Data {
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: makeRequest("GET", path)) }
        catch { throw GatewayError.transport(String(describing: type(of: error))) }
        guard let h = resp as? HTTPURLResponse else { throw GatewayError.badResponse(0) }
        guard h.statusCode == 200 else {
            if h.statusCode == 403 { throw GatewayError.forbidden("") }
            throw GatewayError.badResponse(h.statusCode)
        }
        if let want = h.value(forHTTPHeaderField: "X-SHA256"), want.lowercased() != SHA256Hex.of(data) { throw GatewayError.badResponse(-1) }
        return data
    }

    /// 状態コードと本文。座標系の切り出しは 503（準備中）を聞き直すので、失敗でもコードを返す。
    public func downloadReply(_ path: String) async -> (Int, Data) {
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: makeRequest("GET", path)) }
        catch { return (0, Data()) }
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 艦（ローカル側）への口。現場で書いた座標一覧と生データをそのまま送り、艦が出した標高と判定を受け取る。
/// 標高は艦が国土地理院の公式計算（ジオイド2024＋基準面補正）で出す。アプリは受け取った値を出すだけ。
public enum ShipLink {
    /// 艦の住所はコードに持たない。鍵と一緒に QR（https://<艦>/m?home=1#k=<鍵>）から受け取る。
    public static func base(fromQR text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), components.scheme == "https", let host = components.host, !host.isEmpty else { return nil }
        var base = URLComponents()
        base.scheme = "https"
        base.host = host
        base.port = components.port
        return base.url
    }

    /// QR の中身（…#k=鍵）から鍵だけ取り出す。鍵だけを貼られた時はそのまま。
    public static func key(fromQR text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "k=") {
            return String(trimmed[range.upperBound...]).components(separatedBy: CharacterSet(charactersIn: "&# ")).first ?? ""
        }
        return trimmed
    }
    /// 艦の口が受ける大きさの上限。座標一覧は 5MB、生データは 95MB。
    public static let maxObservationBytes = 5 * 1024 * 1024
    public static let maxRawBytes = 95 * 1024 * 1024

    public typealias Transport = @Sendable (URLRequest) async throws -> (status: Int, data: Data)

    public static let liveTransport: Transport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? -1, data)
    }

    /// 艦の QR か（https の住所と k= の鍵が両方ある）。違う QR を読んだ時は鍵にしない。
    public static func isShipQR(_ text: String) -> Bool {
        base(fromQR: text) != nil && text.contains("k=") && !key(fromQR: text).isEmpty
    }

    /// 案件番号は英数字とハイフンだけ。それ以外は道に入れない。
    public static func validCode(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...24).contains(trimmed.count), let first = trimmed.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first) else { return false }
        return trimmed.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }

    public static func casesRequest(base: URL, key: String) -> URLRequest {
        authorized(URLRequest(url: base.appendingPathComponent("v1/cases")), key: key)
    }

    public static func observationsRequest(base: URL, key: String, code: String, body: Data) throws -> URLRequest {
        guard validCode(code) else { throw ShipLinkError.badCode(code) }
        guard body.count <= maxObservationBytes else { throw ShipLinkError.tooLarge(body.count) }
        var request = URLRequest(url: base.appendingPathComponent("v1/cases/\(code)/observations"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("text/csv; charset=utf-8", forHTTPHeaderField: "Content-Type")
        return authorized(request, key: key)
    }

    public static func rawRequest(base: URL, key: String, code: String, filename: String, body: Data) throws -> URLRequest {
        guard validCode(code) else { throw ShipLinkError.badCode(code) }
        guard body.count <= maxRawBytes else { throw ShipLinkError.tooLarge(body.count) }
        var components = URLComponents(url: base.appendingPathComponent("v1/cases/\(code)/raw"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "name", value: filename)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return authorized(request, key: key)
    }

    private static func authorized(_ request: URLRequest, key: String) -> URLRequest {
        var request = request
        request.setValue("Bearer \(key.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60
        return request
    }

    /// 返事の本文を読む。ok:false は艦の言葉のまま失敗にする。
    static func check(status: Int, data: Data) throws {
        if status == 401 { throw ShipLinkError.unauthorized }
        let message = (try? JSONDecoder().decode(ShipFailure.self, from: data))?.error
        guard (200..<300).contains(status) else { throw ShipLinkError.server(status: status, message: message) }
        if let failure = try? JSONDecoder().decode(ShipFailure.self, from: data), failure.ok == false {
            throw ShipLinkError.server(status: status, message: failure.error)
        }
    }

    public static func decodeCases(status: Int, data: Data) throws -> [ShipCase] {
        try check(status: status, data: data)
        do { return try JSONDecoder().decode(ShipCaseList.self, from: data).cases }
        catch { throw ShipLinkError.unreadable }
    }

    public static func decodeReply(status: Int, data: Data) throws -> ShipObservationReply {
        try check(status: status, data: data)
        do { return try JSONDecoder().decode(ShipObservationReply.self, from: data) }
        catch { throw ShipLinkError.unreadable }
    }

    public static func decodeRaw(status: Int, data: Data) throws -> ShipRawReply {
        try check(status: status, data: data)
        do { return try JSONDecoder().decode(ShipRawReply.self, from: data) }
        catch { throw ShipLinkError.unreadable }
    }
}

public enum ShipLinkError: Error, Equatable, Sendable {
    case noKey
    case badCode(String)
    case tooLarge(Int)
    case unauthorized
    case server(status: Int, message: String?)
    case unreadable
    case transport(String)

    /// 現場の人に出す言葉。
    public var message: String {
        switch self {
        case .noKey: return "艦の鍵が入っていません。鍵を入れてください。"
        case .badCode(let code): return "案件番号が正しくありません（\(code)）。"
        case .tooLarge(let bytes): return "大きすぎて送れません（\(bytes / 1024 / 1024)MB）。"
        case .unauthorized: return "艦の鍵が使えません。鍵を入れ直してください（QR）。"
        case .server(_, let message): return message.map { "艦の返事: \($0)" } ?? "艦が受け取れませんでした。"
        case .unreadable: return "艦の返事が読めませんでした。"
        case .transport: return "艦につながりません。電波の良い所でもう一度送ってください。"
        }
    }
}

struct ShipFailure: Decodable {
    var ok: Bool?
    var error: String?
}

public struct ShipCase: Decodable, Equatable, Sendable, Identifiable {
    public var code: String
    public var created: String?
    public var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code
        case created = "作成"
    }
}

struct ShipCaseList: Decodable {
    var cases: [ShipCase]
}

public struct ShipRawReply: Decodable, Equatable, Sendable {
    public var saved: String?
    public var duplicate: Bool?

    enum CodingKeys: String, CodingKey {
        case saved
        case duplicate = "重複"
    }
}

/// 艦の返事。標高は艦が出した値で、アプリの楕円体高とは別に持つ。
public struct ShipObservationReply: Decodable, Equatable, Sendable {
    public var zone: Int?
    /// 送った物に書かれていた系（SIMA の時だけ艦が当てる）。zone と違えば、アプリの系の設定が違っていた合図。
    public var writtenZone: Int?
    public var planarLimitMillimeters: Double?
    public var heightLimitMillimeters: Double?
    public var count: Int?
    public var passed: Int?
    public var warnings: Int?
    public var note: String?
    public var rows: [ShipObservationRow]

    enum CodingKeys: String, CodingKey {
        case zone = "系"
        case writtenZone = "書き出しの系"
        case planarLimitMillimeters = "基準mm"
        case heightLimitMillimeters = "高さ基準mm"
        case count = "点数"
        case passed = "合"
        case warnings = "警告"
        case note = "error"
        case rows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        zone = try c.decodeIfPresent(Int.self, forKey: .zone)
        writtenZone = try c.decodeIfPresent(Int.self, forKey: .writtenZone)
        planarLimitMillimeters = try c.decodeIfPresent(Double.self, forKey: .planarLimitMillimeters)
        heightLimitMillimeters = try c.decodeIfPresent(Double.self, forKey: .heightLimitMillimeters)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        passed = try c.decodeIfPresent(Int.self, forKey: .passed)
        warnings = try c.decodeIfPresent(Int.self, forKey: .warnings)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        rows = try c.decodeIfPresent([ShipObservationRow].self, forKey: .rows) ?? []
    }

    /// 送った系と艦の系が違う時の注意。
    public var zoneWarning: String? {
        guard let written = writtenZone, let zone, written != zone else { return nil }
        return "第\(written)系で書かれていたので、艦が第\(zone)系に直しました。アプリの系の設定を確かめてください。"
    }
}

public struct ShipObservationRow: Decodable, Equatable, Sendable, Identifiable {
    public var name: String
    public var bookName: String?
    public var solution: String?
    public var northing: Double?
    public var easting: Double?
    public var planarMillimeters: Double?
    public var verdict: String?
    public var ellipsoidalHeight: Double?
    public var geoidHeight: Double?
    public var orthometricHeight: Double?
    public var bookHeight: Double?
    public var heightMillimeters: Double?
    public var heightVerdict: String?
    public var heightMethod: String?
    public var caution: String?
    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name = "点名"
        case bookName = "座標簿の点名"
        case solution = "解"
        case northing = "北"
        case easting = "東"
        case planarMillimeters = "平面差mm"
        case verdict = "判定"
        case ellipsoidalHeight = "楕円体高"
        case geoidHeight = "ジオイド高"
        case orthometricHeight = "標高"
        case bookHeight = "座標簿の標高"
        case heightMillimeters = "dH_mm"
        case heightVerdict = "高さ判定"
        case heightMethod = "標高の出し方"
        case caution = "注意"
    }
}

/// 艦へ送る係。通信は差し替えられる（試験では偽の艦を使う）。
public struct ShipClient: Sendable {
    public var base: URL
    public var key: String
    public var transport: ShipLink.Transport

    public init(base: URL, key: String, transport: @escaping ShipLink.Transport = ShipLink.liveTransport) {
        self.base = base
        self.key = key
        self.transport = transport
    }

    private func send(_ request: URLRequest) async throws -> (Int, Data) {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ShipLinkError.noKey }
        do { return try await transport(request) }
        catch let error as ShipLinkError { throw error }
        catch { throw ShipLinkError.transport(String(describing: error)) }
    }

    public func cases() async throws -> [ShipCase] {
        let (status, data) = try await send(ShipLink.casesRequest(base: base, key: key))
        return try ShipLink.decodeCases(status: status, data: data)
    }

    public func sendObservations(code: String, csv: Data) async throws -> ShipObservationReply {
        let (status, data) = try await send(ShipLink.observationsRequest(base: base, key: key, code: code, body: csv))
        return try ShipLink.decodeReply(status: status, data: data)
    }

    public func sendRaw(code: String, filename: String, data body: Data) async throws -> ShipRawReply {
        let (status, data) = try await send(ShipLink.rawRequest(base: base, key: key, code: code, filename: filename, body: body))
        return try ShipLink.decodeRaw(status: status, data: data)
    }
}

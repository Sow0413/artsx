import Foundation

/// 図面合わせの口。業務口と同じ端末の鍵を使う。本文はファイルの中身そのもの。
public protocol ZumenHTTP: Sendable {
    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data)
}

public struct ZumenIdentity: Equatable, Sendable {
    public var deviceId: String
    public var token: String
    public var surveyorToken: String?

    public init(deviceId: String, token: String, surveyorToken: String? = nil) {
        self.deviceId = deviceId
        self.token = token
        self.surveyorToken = surveyorToken
    }
}

public struct ZumenMe: Equatable, Sendable {
    public var mode: String
    public var siteID: String?

    public init(mode: String, siteID: String?) {
        self.mode = mode
        self.siteID = siteID
    }

    public var isChild: Bool { mode == "child" }
    public var isCommander: Bool { mode == "commander" }
}

public final class ZumenClient: @unchecked Sendable {
    public var base: String
    public var identity: ZumenIdentity?
    public let http: ZumenHTTP

    public init(base: String = ArtsServer.production, identity: ZumenIdentity?, http: ZumenHTTP) {
        self.base = base
        self.identity = identity
        self.http = http
    }

    public func headers(includeSurveyor: Bool) -> [String: String] {
        var headers: [String: String] = [:]
        if let me = identity {
            headers["Authorization"] = "Device \(me.deviceId) \(me.token)"
            if includeSurveyor, let surveyor = me.surveyorToken, !surveyor.isEmpty {
                headers["X-Arts-Surveyor"] = surveyor
            }
        }
        return headers
    }

    public func me(includeSurveyor: Bool) async -> Result<ZumenMe, ZumenFailure> {
        let url = root + "\(ArtsServer.fieldPath)/v1/me"
        do {
            let (code, body) = try await http.exchange(method: "GET", url: url, headers: headers(includeSurveyor: includeSurveyor), body: nil)
            if code == 0 { return .failure(ZumenFailure(name: "", reason: ZumenCopy.offline)) }
            guard (200..<300).contains(code),
                  let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                return .failure(ZumenFailure(name: "", reason: ZumenReply.ayamari(code: code, body: body) ?? ZumenCopy.unreadableReply))
            }
            return .success(ZumenMe(mode: obj["mode"] as? String ?? "", siteID: obj["site_id"] as? String))
        } catch {
            return .failure(ZumenFailure(name: "", reason: ZumenCopy.offline))
        }
    }

    public func put(site: String, file: ZumenFile, data: Data, includeSurveyor: Bool) async -> Result<Data, ZumenFailure> {
        let leaf = file.kind == .drawing ? "zumen" : "zahyo"
        guard let encodedSite = site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedName = file.name.addingPercentEncoding(withAllowedCharacters: Self.queryValue) else {
            return .failure(ZumenFailure(name: file.name, reason: "ファイル名がありません"))
        }
        let url = root + "/zumen/v1/genba/\(encodedSite)/\(leaf)?na=\(encodedName)"
        var headers = headers(includeSurveyor: includeSurveyor)
        headers["Content-Type"] = "application/octet-stream"
        headers["Content-Length"] = String(data.count)
        do {
            let (code, body) = try await http.exchange(method: "PUT", url: url, headers: headers, body: data)
            if let reason = ZumenReply.ayamari(code: code, body: body) {
                return .failure(ZumenFailure(name: file.name, reason: reason))
            }
            return .success(body)
        } catch is CancellationError {
            return .failure(ZumenFailure(name: file.name, reason: "やめました"))
        } catch {
            return .failure(ZumenFailure(name: file.name, reason: ZumenCopy.offline))
        }
    }

    /// 最後に送った座標の一覧。子機では呼ばない。
    public func getCoordinates(site: String, start: Int, count: Int, includeSurveyor: Bool) async -> Result<(Int, Data), ZumenFailure> {
        guard let encodedSite = site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(ZumenFailure(name: "", reason: "現場の番号がありません"))
        }
        let url = root + "/zumen/v1/genba/\(encodedSite)/zahyo?kara=\(start)&kazu=\(count)"
        do {
            let (code, body) = try await http.exchange(method: "GET", url: url, headers: headers(includeSurveyor: includeSurveyor), body: nil)
            return .success((code, body))
        } catch is CancellationError {
            return .failure(ZumenFailure(name: "", reason: "やめました"))
        } catch {
            return .failure(ZumenFailure(name: "", reason: ZumenCopy.offline))
        }
    }

    public func towns(includeSurveyor: Bool) async -> Result<[String: [String]], ZumenFailure> {
        switch await call(method: "GET", path: "/zumen/v1/shichouson", includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(body):
            guard let towns = ZumenAlignParse.towns(body) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(towns)
        }
    }

    public func nearTowns(latitude: Double, longitude: Double, includeSurveyor: Bool) async -> [String] {
        switch await call(method: "GET", path: "/zumen/v1/chikai?ido=\(latitude)&keido=\(longitude)", includeSurveyor: includeSurveyor) {
        case .failure: return []
        case let .success(body): return ZumenAlignParse.nearTowns(body)
        }
    }

    public func align(site: String, town: String, includeSurveyor: Bool) async -> Result<ZumenFrames, ZumenFailure> {
        let payload = try? JSONSerialization.data(withJSONObject: ["shichouson": town])
        switch await genba(site: site, leaf: "awaseru", method: "POST", body: payload, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(body):
            guard let frames = ZumenAlignParse.frames(body) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(frames)
        }
    }

    public func lines(site: String, ichi: Int, layers: [String], includeSurveyor: Bool) async -> Result<(ZumenLines, Data), ZumenFailure> {
        var query = "ichi=\(ichi)"
        if !layers.isEmpty, let encoded = layers.joined(separator: "\t").addingPercentEncoding(withAllowedCharacters: Self.queryValue) {
            query += "&sou=\(encoded)"
        }
        switch await genba(site: site, leaf: "sen", method: "GET", query: query, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(body):
            guard let lines = ZumenAlignParse.lines(body) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success((lines, body))
        }
    }

    public func sheet(site: String, zumen: Int, waku: String, includeSurveyor: Bool) async -> Result<ZumenLines, ZumenFailure> {
        let encoded = waku.addingPercentEncoding(withAllowedCharacters: Self.queryValue) ?? waku
        switch await genba(site: site, leaf: "zu", method: "GET", query: "zumen=\(zumen)&waku=\(encoded)", includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(body):
            guard let lines = ZumenAlignParse.lines(body) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(lines)
        }
    }

    public func measured(site: String, zumen: Int, waku: String?, kei: Int, pairs: [[Double]], includeSurveyor: Bool) async -> Result<ZumenFit, ZumenFailure> {
        var payload: [String: Any] = ["zumen": zumen, "kei": kei, "kumi": pairs]
        if let waku { payload["waku"] = waku }
        let body = try? JSONSerialization.data(withJSONObject: payload)
        switch await genba(site: site, leaf: "genchi", method: "POST", body: body, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(data):
            guard let fit = ZumenAlignParse.fit(data) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(fit)
        }
    }

    public func confirm(site: String, ichi: Int, seen: Int?, datum: String?, layers: [String], reason: String, includeSurveyor: Bool) async -> Result<Int?, ZumenFailure> {
        var payload: [String: Any] = ["ichi": ichi, "riyuu": reason]
        payload["mita"] = seen ?? NSNull()
        // Android と同じく、確定できる時は世界測地系を渡す。日本測地系と「分からない」は画面で止める。
        payload["sokuchi"] = (datum?.isEmpty == false ? datum : nil) ?? ZumenAlignCopy.worldDatum
        if !layers.isEmpty { payload["sou"] = layers }
        let body = try? JSONSerialization.data(withJSONObject: payload)
        switch await genba(site: site, leaf: "kakutei", method: "POST", body: body, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(data): return .success(ZumenAlignParse.confirmIma(data))
        }
    }

    public func check(site: String, ichi: Int, includeSurveyor: Bool) async -> Result<(ZumenCheck, [ZumenVerdict]), ZumenFailure> {
        switch await genba(site: site, leaf: "kakunin", method: "GET", query: "ichi=\(ichi)", includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(body):
            guard let parsed = ZumenAlignParse.checkReply(body) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(parsed)
        }
    }

    public func aims(site: String, ichi: Int, latitude: Double, longitude: Double, includeSurveyor: Bool) async -> [ZumenAim] {
        switch await genba(site: site, leaf: "sokuru", method: "GET", query: "ichi=\(ichi)&ido=\(latitude)&keido=\(longitude)", includeSurveyor: includeSurveyor) {
        case .failure: return []
        case let .success(body): return ZumenAlignParse.aimsReply(body)
        }
    }

    public func tried(site: String, ichi: Int, pairs: [[Double]], includeSurveyor: Bool) async -> Result<ZumenVerdict, ZumenFailure> {
        let body = try? JSONSerialization.data(withJSONObject: ["ichi": ichi, "kumi": pairs])
        switch await genba(site: site, leaf: "tashikameru", method: "POST", body: body, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(data):
            guard let verdict = ZumenAlignParse.verdict(data) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(verdict)
        }
    }

    public func pack(site: String, held: String?, includeSurveyor: Bool) async -> Result<ZumenPack, ZumenFailure> {
        switch await packBody(site: site, held: held, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(found): return .success(found.0)
        }
    }

    public func packBody(site: String, held: String?, includeSurveyor: Bool) async -> Result<(ZumenPack, Data), ZumenFailure> {
        var query = ""
        if let held, let encoded = held.addingPercentEncoding(withAllowedCharacters: Self.queryValue) {
            query = "han=\(encoded)"
        }
        switch await genba(site: site, leaf: "ichi", method: "GET", query: query, includeSurveyor: includeSurveyor) {
        case let .failure(failure): return .failure(failure)
        case let .success(body):
            guard let pack = ZumenAlignParse.pack(body) else {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success((pack, body))
        }
    }

    public func placedCopy(site: String, ichi: Int, includeSurveyor: Bool, candidate: Bool = false) async -> Result<Data, ZumenFailure> {
        let query = candidate ? "ichi=\(ichi)&kouho=1" : "ichi=\(ichi)"
        return await genba(site: site, leaf: "oita", method: "GET", query: query, includeSurveyor: includeSurveyor, json: false)
    }

    private func genba(
        site: String,
        leaf: String,
        method: String,
        query: String = "",
        body: Data? = nil,
        includeSurveyor: Bool,
        json: Bool = true
    ) async -> Result<Data, ZumenFailure> {
        guard let encodedSite = site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(ZumenFailure(name: "", reason: "現場の番号がありません"))
        }
        var path = "/zumen/v1/genba/\(encodedSite)/\(leaf)"
        if !query.isEmpty { path += "?\(query)" }
        return await call(method: method, path: path, body: body, includeSurveyor: includeSurveyor, json: json)
    }

    private func call(
        method: String,
        path: String,
        body: Data? = nil,
        includeSurveyor: Bool,
        json: Bool = true
    ) async -> Result<Data, ZumenFailure> {
        var headers = headers(includeSurveyor: includeSurveyor)
        if let body {
            headers["Content-Type"] = "application/json; charset=utf-8"
            headers["Content-Length"] = String(body.count)
        }
        do {
            let (code, data) = try await http.exchange(method: method, url: root + path, headers: headers, body: body)
            if let reason = ZumenReply.ayamari(code: code, body: data) {
                return .failure(ZumenFailure(name: "", reason: reason))
            }
            if json, (try? JSONSerialization.jsonObject(with: data)) == nil, !data.isEmpty {
                return .failure(ZumenFailure(name: "", reason: ZumenCopy.unreadableReply))
            }
            return .success(data)
        } catch is CancellationError {
            return .failure(ZumenFailure(name: "", reason: "やめました"))
        } catch {
            return .failure(ZumenFailure(name: "", reason: ZumenCopy.offline))
        }
    }

    private var root: String {
        base.hasSuffix("/") ? String(base.dropLast()) : base
    }

    private static let queryValue: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=?+")
        return set
    }()
}

public enum ZumenSender {
    public static func send(
        items: [ZumenFile],
        site: String,
        client: ZumenClient,
        includeSurveyor: Bool,
        read: (ZumenFile) throws -> Data,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onProgress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) async -> ZumenSendOutcome {
        var drawingsSent = 0
        var points = 0
        var failures: [ZumenFailure] = []
        var remaining: [ZumenFile] = []
        var uploadNotes: [String] = []
        var uploadedSHA: String?
        var uploadedName: String?
        let total = items.count
        for (index, file) in items.enumerated() {
            if isCancelled() {
                remaining.append(contentsOf: items[index...])
                return ZumenSendOutcome(
                    drawingsSent: drawingsSent,
                    coordinatePoints: points,
                    failures: failures,
                    remaining: remaining,
                    offline: false,
                    cancelled: true,
                    uploadNotes: uploadNotes,
                    uploadedCoordinateSHA256: uploadedSHA,
                    uploadedCoordinateName: uploadedName
                )
            }
            onProgress(index + 1, total)
            let data: Data
            do {
                data = try read(file)
            } catch {
                failures.append(ZumenFailure(name: file.name, reason: "ファイルを開けませんでした。"))
                continue
            }
            switch await client.put(site: site, file: file, data: data, includeSurveyor: includeSurveyor) {
            case let .success(body):
                if file.kind == .drawing {
                    drawingsSent += 1
                } else {
                    points = ZumenReply.coordinatePoints(from: body)
                    uploadNotes.append(contentsOf: ZumenReply.notes(from: body))
                    uploadedSHA = ZumenDigest.sha256Hex(data)
                    uploadedName = file.name
                }
            case let .failure(failure):
                if failure.reason == ZumenCopy.offline {
                    remaining.append(contentsOf: items[index...])
                    return ZumenSendOutcome(
                        drawingsSent: drawingsSent,
                        coordinatePoints: points,
                        failures: failures,
                        remaining: remaining,
                        offline: true,
                        cancelled: false,
                        uploadNotes: uploadNotes,
                        uploadedCoordinateSHA256: uploadedSHA,
                        uploadedCoordinateName: uploadedName
                    )
                }
                failures.append(failure)
            }
        }
        return ZumenSendOutcome(
            drawingsSent: drawingsSent,
            coordinatePoints: points,
            failures: failures,
            remaining: remaining,
            offline: false,
            cancelled: false,
            uploadNotes: uploadNotes,
            uploadedCoordinateSHA256: uploadedSHA,
            uploadedCoordinateName: uploadedName
        )
    }
}

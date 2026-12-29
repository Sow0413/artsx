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

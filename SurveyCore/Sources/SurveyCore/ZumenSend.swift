import Foundation

/// 図面・座標のサーバー送信（F-53）。位置合わせは F-54。
public enum ZumenLimits {
    public static let drawingBytes = 50 * 1_024 * 1_024
    public static let coordinateBytes = 10 * 1_024 * 1_024
    public static let siteDrawings = 60
    public static let siteBytes = 400 * 1_024 * 1_024
    /// 送信と合わせの待ち。順番待ち 540 秒より長くする。
    public static let uploadTimeout: TimeInterval = 900
    public static let drawingExtensions: Set<String> = ["dxf", "dwg", "sfc", "p21", "jww", "pdf"]
    public static let coordinateExtensions: Set<String> = ["sima", "sim", "csv", "xlsx", "xls", "txt"]
}

public enum ZumenFileKind: String, Equatable, Sendable {
    case drawing
    case coordinate
}

public struct ZumenFile: Equatable, Sendable, Identifiable {
    public var id: String { "\(kind.rawValue):\(name)" }
    public var name: String
    public var kind: ZumenFileKind
    public var byteCount: Int
    public var url: URL?

    public init(name: String, kind: ZumenFileKind, byteCount: Int, url: URL? = nil) {
        self.name = name
        self.kind = kind
        self.byteCount = byteCount
        self.url = url
    }
}

public struct ZumenPlan: Equatable, Sendable {
    public var drawings: [ZumenFile]
    public var coordinates: [ZumenFile]
    public var chosenCoordinate: ZumenFile?
    public var blocked: [ZumenFailure]

    public init(drawings: [ZumenFile], coordinates: [ZumenFile], chosenCoordinate: ZumenFile?, blocked: [ZumenFailure]) {
        self.drawings = drawings
        self.coordinates = coordinates
        self.chosenCoordinate = chosenCoordinate
        self.blocked = blocked
    }

    public var coordinateChoices: [ZumenFile] { coordinates }

    public var needsCoordinateChoice: Bool { coordinates.count > 1 && chosenCoordinate == nil }

    public var sendItems: [ZumenFile] {
        var items = drawings
        if let chosenCoordinate { items.append(chosenCoordinate) }
        else if coordinates.count == 1 { items.append(coordinates[0]) }
        return items
    }

    public var drawingCount: Int { drawings.count }
    public var coordinateCount: Int { chosenCoordinate != nil || coordinates.count == 1 ? 1 : 0 }
    public var totalBytes: Int { sendItems.reduce(0) { $0 + $1.byteCount } }

    public var confirmText: String {
        "図面 \(drawingCount)枚、座標 \(coordinateCount)件（合わせて \(ZumenCopy.megabytes(totalBytes))）をサーバーへ送ります。"
    }
}

public struct ZumenFailure: Error, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var reason: String

    public init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }
}

public struct ZumenSendOutcome: Equatable, Sendable {
    public var drawingsSent: Int
    public var coordinatePoints: Int
    public var failures: [ZumenFailure]
    public var remaining: [ZumenFile]
    public var offline: Bool
    public var cancelled: Bool
    /// 座標の送信の返事に付いた `chui`。途中で切れた SFC など。
    public var uploadNotes: [String]
    /// 送れた座標ファイルの SHA-256。受け取りの照合に使う。
    public var uploadedCoordinateSHA256: String?
    public var uploadedCoordinateName: String?

    public init(
        drawingsSent: Int,
        coordinatePoints: Int,
        failures: [ZumenFailure],
        remaining: [ZumenFile],
        offline: Bool,
        cancelled: Bool,
        uploadNotes: [String] = [],
        uploadedCoordinateSHA256: String? = nil,
        uploadedCoordinateName: String? = nil
    ) {
        self.drawingsSent = drawingsSent
        self.coordinatePoints = coordinatePoints
        self.failures = failures
        self.remaining = remaining
        self.offline = offline
        self.cancelled = cancelled
        self.uploadNotes = uploadNotes
        self.uploadedCoordinateSHA256 = uploadedCoordinateSHA256
        self.uploadedCoordinateName = uploadedCoordinateName
    }

    public var allSucceeded: Bool { failures.isEmpty && remaining.isEmpty && !offline && !cancelled }

    public var doneText: String {
        "送りました。図面 \(drawingsSent)枚、座標 \(coordinatePoints)点"
    }

    public var partialText: String {
        "\(failures.count)枚は送れませんでした。"
    }
}

public enum ZumenCopy {
    public static let childNotice = "図面は司令塔が送ります"
    public static let offline = "電波がありません。つながってから、もう一度押してください。"
    public static let unreadableReply = "サーバーの返事を読めませんでした。"
    public static let send = "送る"
    public static let cancel = "やめる"
    public static let close = "閉じる"
    public static let retryRest = "残りを送る"
    public static let button = "サーバー送信"
    public static let align = "図面の位置を合わせる"
    public static let importBook = "座標簿に入れる"
    public static let missingSurveyor = "司令塔の測量士の印がありません。司令塔に入り直してから送ってください。"
    public static let hashMismatch = "送った座標と、返ってきた一覧が違います。取り込みません。"
    public static let alreadyImported = "この一覧は座標簿に入れてあります。"
    public static let chooseZone = "系を選んでください。"
    public static let sharedDestination = "共有の現場へ送ります。"
    public static let deviceDestination = "サーバーの、この端末専用の置き場に送ります。"
    public static let sendDeviceOnly = "サーバーの、この端末専用の置き場に送る"
    public static let sharedSiteStandalone = "司令塔の現場につながっていますが、共有の現場としては送れません。サーバーの、この端末専用の置き場に送る場合は、確認画面で選んでください。"
    public static let childSee = "司令塔の図面を見る"
    public static let sentMark = "（サーバーに送ってあります）"
    public static let seeMap = "地図で見る"
    public static let kui = "測ってある杭に合わせる"
    public static let emptyReturnedList = "返ってきた座標が0点です。取り込みません。"
    public static let countMismatch = "返ってきた点数が合いません。取り込みません。"
    public static let nothingAdded = "新しく入れた点はありません。"

    public static func skippedNames(_ names: [String]) -> String {
        "同じ点のため入れなかった点 \(names.count)件: \(names.joined(separator: "、"))"
    }

    public static func addedPoints(_ entries: [CoordinateBookEntry], among existing: [CoordinateBookEntry]) -> String {
        let labels = entries.map { CoordinateBookIdentity.displayLabel($0, among: existing + entries) }
        return "座標簿へ \(entries.count) 点入れました: \(labels.joined(separator: "、"))"
    }

    public static func zoneMismatch(returned: Int, site: Int) -> String {
        "返った系は \(returned)系、現場の系は \(site)系です。取り込みません。"
    }

    public static func progress(done: Int, total: Int) -> String {
        "送っています（\(done)/\(total)）"
    }

    public static func megabytes(_ bytes: Int) -> String {
        let mb = Double(bytes) / 1_024.0 / 1_024.0
        if bytes == 0 { return "0MB" }
        if mb < 0.1 { return "0.1MB" }
        if mb >= 10 { return "\(Int(mb.rounded()))MB" }
        return String(format: "%.1fMB", mb)
    }
}

public enum ZumenSiteChoice: Equatable, Sendable {
    case send(site: String, includeSurveyor: Bool)
    case stop(reason: String, offline: Bool)
    case child
}

public enum ZumenSite {
    /// 業務口で開いた現場は `S-…` をそのまま使う。それ以外は端末の現場番号。
    public static func number(businessSiteID: String?, deviceSiteID: String) -> String {
        if let business = businessSiteID?.trimmingCharacters(in: .whitespacesAndNewlines),
           business.hasPrefix("S-"),
           isAllowed(business) {
            return business
        }
        return deviceNumber(deviceSiteID)
    }

    public static func deviceNumber(_ deviceSiteID: String) -> String {
        let cleaned = sanitize(deviceSiteID)
        return cleaned.isEmpty ? "local" : cleaned
    }

    /// `/v1/me` の結果だけで送り先を決める。古い `S-…` は使わない。
    /// `S-…` は commander で site_id がある時だけ。司令塔なのに測量士の印が無い時は止め、端末だけの置き場へは送らない。
    /// 子機は端末専用を選んでも子機のまま。測量士の印がある司令塔が端末専用を選んだ時だけ、端末の番号へ送り、測量士の印は付けない。
    public static func decide(
        me: Result<ZumenMe, ZumenFailure>,
        surveyorToken: String?,
        deviceSiteID: String,
        sharedSiteConnected: Bool = false,
        allowDeviceOnly: Bool = false
    ) -> ZumenSiteChoice {
        switch me {
        case let .failure(failure):
            let offline = failure.reason == ZumenCopy.offline
            return .stop(reason: failure.reason, offline: offline)
        case let .success(info):
            if info.isChild { return .child }
            let token = surveyorToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let commanderSite: String?
            if info.isCommander,
               let site = info.siteID?.trimmingCharacters(in: .whitespacesAndNewlines),
               isShared(site),
               isAllowed(site) {
                commanderSite = site
            } else {
                commanderSite = nil
            }
            if commanderSite != nil, token.isEmpty {
                return .stop(reason: ZumenCopy.missingSurveyor, offline: false)
            }
            if allowDeviceOnly {
                return .send(site: deviceNumber(deviceSiteID), includeSurveyor: false)
            }
            if let site = commanderSite {
                return .send(site: site, includeSurveyor: true)
            }
            if sharedSiteConnected {
                return .stop(reason: ZumenCopy.sharedSiteStandalone, offline: false)
            }
            return .send(site: deviceNumber(deviceSiteID), includeSurveyor: false)
        }
    }

    /// 確認画面が端末専用と出したのに、送り先が共有の現場になる時は、送る前に確認へ戻す。
    public static func shouldRedisplaySharedConfirm(
        previewShared: Bool,
        allowDeviceOnly: Bool,
        resolvedSite: String
    ) -> Bool {
        !allowDeviceOnly && !previewShared && isShared(resolvedSite)
    }

    public static func isShared(_ site: String) -> Bool {
        site.hasPrefix("S-")
    }

    public static func isAllowed(_ raw: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return (1...64).contains(raw.count) && raw.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    public static func sanitize(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let filtered = String(raw.unicodeScalars.filter { allowed.contains($0) }.map(Character.init))
        if filtered.isEmpty { return "" }
        return String(filtered.prefix(64))
    }
}

public enum ZumenClassify {
    public static func kind(fileName: String) -> ZumenFileKind? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ZumenLimits.drawingExtensions.contains(ext) { return .drawing }
        if ZumenLimits.coordinateExtensions.contains(ext) { return .coordinate }
        return nil
    }
}

public enum ZumenPlanBuilder {
    public static func plan(files: [ZumenFile], chosenCoordinateName: String? = nil) -> ZumenPlan {
        var drawings: [ZumenFile] = []
        var coordinates: [ZumenFile] = []
        var blocked: [ZumenFailure] = []
        var seen = Set<String>()
        for file in files {
            let key = "\(file.kind.rawValue):\(file.name.lowercased())"
            if seen.contains(key) { continue }
            seen.insert(key)
            switch file.kind {
            case .drawing:
                if file.byteCount > ZumenLimits.drawingBytes {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが大きすぎます。50MBまでです。"))
                } else if file.byteCount < 1 {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが空です"))
                } else {
                    drawings.append(file)
                }
            case .coordinate:
                if file.byteCount > ZumenLimits.coordinateBytes {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが大きすぎます。10MBまでです。"))
                } else if file.byteCount < 1 {
                    blocked.append(ZumenFailure(name: file.name, reason: "ファイルが空です"))
                } else {
                    coordinates.append(file)
                }
            }
        }
        drawings.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        coordinates.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if drawings.count > ZumenLimits.siteDrawings {
            let extra = drawings.suffix(from: ZumenLimits.siteDrawings)
            for file in extra {
                blocked.append(ZumenFailure(name: file.name, reason: "1つの現場に置ける図面は、60枚・合わせて400MBまでです"))
            }
            drawings = Array(drawings.prefix(ZumenLimits.siteDrawings))
        }
        var chosen: ZumenFile?
        if let chosenCoordinateName {
            chosen = coordinates.first { $0.name == chosenCoordinateName }
        } else if coordinates.count == 1 {
            chosen = coordinates[0]
        }
        var plan = ZumenPlan(drawings: drawings, coordinates: coordinates, chosenCoordinate: chosen, blocked: blocked)
        if plan.totalBytes > ZumenLimits.siteBytes {
            plan.blocked.append(ZumenFailure(name: "この現場", reason: "1つの現場に置ける図面は、60枚・合わせて400MBまでです"))
        }
        return plan
    }
}

public enum ZumenReply {
    /// 失敗の理由はサーバーの `ayamari` をそのまま出す。JSON でない時だけ端末の文。
    public static func ayamari(code: Int, body: Data) -> String? {
        if (200..<300).contains(code) { return nil }
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let text = obj["ayamari"] as? String,
           !text.isEmpty {
            return text
        }
        if code == 0 { return ZumenCopy.offline }
        return ZumenCopy.unreadableReply
    }

    public static func coordinatePoints(from body: Data) -> Int {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return 0 }
        if let n = obj["ten"] as? Int { return n }
        if let n = obj["ten"] as? Double { return Int(n) }
        return 0
    }

    public static func notes(from body: Data) -> [String] {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return [] }
        return stringList(obj["chui"])
    }

    public static func heightKind(from body: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return obj["takasa_shurui"] as? String
    }

    static func stringList(_ raw: Any?) -> [String] {
        guard let items = raw as? [Any] else { return [] }
        return items.compactMap { item in
            guard let text = item as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}

public enum ZumenDigest {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hex(data)
    }
}

/// 図面を送った置き場。位置合わせは、明示して端末専用へ送った共有現場のあいだだけ端末専用を使う。
public enum ZumenDrawingSendMemory: Equatable, Sendable {
    case unchanged
    case clear
    case deviceOnly(sharedSiteID: String)

    public static func afterSend(
        sentDrawings: Bool,
        succeeded: Bool,
        explicitDeviceOnly: Bool,
        sharedSiteID: String?
    ) -> ZumenDrawingSendMemory {
        guard succeeded, sentDrawings else { return .unchanged }
        let site = sharedSiteID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if explicitDeviceOnly, ZumenSite.isShared(site), ZumenSite.isAllowed(site) {
            return .deviceOnly(sharedSiteID: site)
        }
        return .clear
    }

    public static func allowDeviceOnly(rememberedSharedSiteID: String?, currentSharedSiteID: String?) -> Bool {
        let remembered = rememberedSharedSiteID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let current = currentSharedSiteID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard ZumenSite.isShared(remembered), ZumenSite.isAllowed(remembered) else { return false }
        return remembered == current
    }
}

public enum ZumenSiteFiles {
    public static let generatedCoordinateName = "座標一覧.csv"
    public static let generatedMarkerName = ".zumen-generated-coordinates"

    /// 設計・下敷きの図面と、座標簿の座標ファイルを集める。
    public static func collect(projectName: String, at root: URL) -> [ZumenFile] {
        guard let directory = try? ProjectStore.projectDirectory(projectName, at: root) else { return [] }
        var files: [ZumenFile] = []
        files.append(contentsOf: scan(directory.appendingPathComponent("設計", isDirectory: true), kind: .drawing))
        files.append(contentsOf: scan(directory.appendingPathComponent("下敷き", isDirectory: true), kind: .drawing))
        files.append(contentsOf: scan(directory.appendingPathComponent("座標簿", isDirectory: true), kind: .coordinate))
        return files
    }

    public static func saveCoordinateOriginal(data: Data, fileName: String, projectName: String, at root: URL) throws {
        guard ZumenClassify.kind(fileName: fileName) == .coordinate else { return }
        let url = try ProjectStore.controlCatalogURL(projectName: projectName, at: root, fileName: fileName)
        try data.write(to: url, options: .atomic)
        if fileName == generatedCoordinateName {
            let marker = url.deletingLastPathComponent().appendingPathComponent(generatedMarkerName)
            try? FileManager.default.removeItem(at: marker)
        }
    }

    /// 自動で作った「座標一覧.csv」だけを、今の座標簿から作り直す。利用者が入れた同名ファイルは触らない。
    @discardableResult
    public static func refreshGeneratedCoordinates(
        points: [CoordinateBookEntry],
        zone: Int,
        projectName: String,
        at root: URL
    ) throws -> Bool {
        let directory = try ProjectStore.projectDirectory(projectName, at: root)
        let folder = directory.appendingPathComponent("座標簿", isDirectory: true)
        let marker = folder.appendingPathComponent(generatedMarkerName)
        let file = folder.appendingPathComponent(generatedCoordinateName)
        let generated = FileManager.default.fileExists(atPath: marker.path)
        let others = collect(projectName: projectName, at: root).filter {
            $0.kind == .coordinate && $0.name != generatedCoordinateName
        }
        if !generated {
            let userFile = FileManager.default.fileExists(atPath: file.path)
            if userFile || !others.isEmpty || points.isEmpty { return false }
        }
        if points.isEmpty { return generated }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = Data(CoordinateDelivery.csv(points, zone: zone).utf8)
        try data.write(to: file, options: .atomic)
        try Data("generated".utf8).write(to: marker, options: .atomic)
        return true
    }

    public static func isGeneratedCoordinate(fileName: String, projectName: String, at root: URL) -> Bool {
        guard fileName == generatedCoordinateName,
              let directory = try? ProjectStore.projectDirectory(projectName, at: root) else { return false }
        let marker = directory.appendingPathComponent("座標簿", isDirectory: true).appendingPathComponent(generatedMarkerName)
        return FileManager.default.fileExists(atPath: marker.path)
    }

    private static func scan(_ folder: URL, kind: ZumenFileKind) -> [ZumenFile] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return urls.compactMap { url in
            let name = url.lastPathComponent
            if name == "sheet.json" || name.hasSuffix(".json") && kind == .drawing { return nil }
            guard ZumenClassify.kind(fileName: name) == kind else { return nil }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile != false else { return nil }
            let size = values?.fileSize ?? ((try? Data(contentsOf: url))?.count ?? 0)
            return ZumenFile(name: name, kind: kind, byteCount: size, url: url)
        }
    }
}

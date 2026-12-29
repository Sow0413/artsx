import Foundation

// 計画 段5 F：集約ボードの中身（画面は持たない）。
// 業務口 `GET /v1/sites/<id>/board` の返事（rovers[].status・at・stale・assigned・done・adopted）から、
// 画面に出す1台ずつの札（RoverTile）を組み立てる。数秒ごとに取り直す前提。

/// 解の種類。業務口の文字（"FIX" 等）と SurveyCore の FixQuality.rawValue（"rtkFix" 等）の両方を読む。
public enum SolutionKind: String, Codable, Sendable, Equatable, CaseIterable {
    case fix, float, standalone
    /// CLAS・DGPS・知らない文字・無し
    // 判断待ち: CLAS・DGPS を FIX と同じに扱うか（SurveyCore は「CLAS の収束は Fix ではない」としている）。今は「その他」＝採用には理由が要る側。
    case other

    public static func parse(_ raw: String?) -> SolutionKind {
        guard let raw else { return .other }
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "")
        switch k {
        case "FIX", "RTKFIX", "FIXED": return .fix
        case "FLOAT", "RTKFLOAT": return .float
        case "単独", "STANDALONE", "SINGLE", "AUTONOMOUS", "NONE": return .standalone
        default: return .other
        }
    }
    /// 画面の文字（artsx 本体の FixQualityLabel と同じ言い方）。
    public var label: String {
        switch self { case .fix: return "FIX"; case .float: return "FLOAT"; case .standalone: return "単独"; case .other: return "その他" }
    }
}

/// 札の色。灰色は解より優先（30秒受信が無い・状態がまだ無い）。
public enum BoardTone: String, Sendable, Equatable { case fix, float, standalone, other, gray }

/// 子機の具合（箱166-5）。灰色（30秒・表示用）とは別の、再割当の候補を出すための状態。
/// 最終の判断（実際の再割当・点の排他）はサーバ。iPad は候補を出すだけ。
public enum RoverHealth: String, Sendable, Equatable {
    case ok
    /// FIX でない状態が、最後に FIX を見てから fixLossLimit 秒続いた（状態は届いている）。
    case fixLost
    /// 新しい状態が commLossLimit 秒届かない（FIX 喪失より先に出す）。
    case commLost
}

/// 子機1台の札。
public struct RoverTile: Equatable, Sendable, Identifiable {
    public var roverNo: String
    public var deviceID: String?
    public var latitude: Double?
    public var longitude: Double?
    public var heading: Double?
    public var solution: SolutionKind
    public var horizontalAccuracyMeters: Double?
    public var battery: Int?
    /// 補正の出どころ（NTRIP のマウント名・基地局名など）。補正データ本体は扱わない。
    public var correctionSource: String?
    public var correctionAgeSeconds: Double?
    /// 補正が届いているか（子機が送る ok。無ければ遅れ 10 秒未満で判断＝Child.sendStatus と同じ）。
    public var correctionOK: Bool
    /// サーバが最後に状態を受けた時刻（サーバの時計の文字のまま）。
    public var lastReceivedAt: String?
    /// iPad の時計で数えた、最後に新しい状態が来てからの秒。
    public var silentSeconds: Double
    public var isGray: Bool
    public var tone: BoardTone
    /// 最後に FIX を見てから（一度も見ていなければ最初に見えてから）の秒。
    public var secondsSinceFix: Double = 0
    public var health: RoverHealth = .ok
    public var assigned: Int
    public var done: Int
    public var adopted: Int
    public var remaining: Int { max(0, assigned - done) }
    public var id: String { roverNo }

    /// 例「NTRIP 1.2秒」「補正なし」「NTRIP 遅れ 14.0秒」
    public var correctionLabel: String {
        guard let s = correctionSource, !s.isEmpty else { return "補正なし" }
        guard let a = correctionAgeSeconds else { return s }
        return correctionOK ? "\(s) \(Self.sec(a))" : "\(s) 遅れ \(Self.sec(a))"
    }
    /// 例「3 / 10 点済み（残り 7）」
    public var progressLabel: String { "\(done) / \(assigned) 点済み（残り \(remaining)）" }
    static func sec(_ v: Double) -> String { String(format: "%.1f秒", v) }
}

/// ボード全体。
public struct BoardState: Equatable, Sendable {
    public var siteID: String?
    public var siteNo: String?
    /// 画面に出す現場の名前。無ければ番号だけを出す。
    public var siteName: String?
    public var crs: String?
    public var assignVersion: Int
    public var rovers: [RoverTile]
    /// 最後にボードを取れた時刻（iPad の時計）。
    public var fetchedAt: Date
    public var assignedTotal: Int { rovers.reduce(0) { $0 + $1.assigned } }
    public var doneTotal: Int { rovers.reduce(0) { $0 + $1.done } }
    public var grayCount: Int { rovers.filter(\.isGray).count }
    /// 再割当の候補（FIX 喪失・通信断で、まだ残りの点がある子機の R番号）。実際に移すのはサーバ（または人の割り振り）。
    public var reassignCandidates: [String] { rovers.filter { $0.health != .ok && $0.remaining > 0 }.map(\.roverNo) }
    /// 例「全体 30 点のうち 4 点済み」（PointProgress と同じ言い方）。
    public var summaryText: String { "全体 \(assignedTotal) 点のうち \(doneTotal) 点済み" }
}

/// ボードを取るたびに渡す。子機ごとに「最後に状態が変わった時刻」を iPad の時計で覚えて、30秒変わらなければ灰色にする。
/// サーバの stale（サーバの時計で 30 秒）も見る。どちらかで灰色。iPad 自身が圏外でボードが取れない間も、
/// `view(now:)` で時間だけ進めれば灰色になる（古い札を緑のまま見せない）。
/// 灰色（30秒・表示用）とは別に、FIX 喪失（60秒）・通信断（180秒）を別の定数・別の状態（RoverHealth）で出す（箱166-5）。
// 判断待ち: 通信断は iPad の時計で「新しい状態が来ない秒」を数える。iPad 自身が圏外の間も進む（サーバの health が正）。
public struct BoardTracker: Sendable {
    public static let silentLimit: TimeInterval = 30
    public static let fixLossLimit: TimeInterval = 60
    public static let commLossLimit: TimeInterval = 180
    public let fixLossLimit: TimeInterval
    public let commLossLimit: TimeInterval
    private struct Seen: Sendable { var at: String?; var changedAt: Date; var lastFixAt: Date; var serverStale: Bool; var tile: RoverTile }
    private var seen: [String: Seen] = [:]
    private var head: (siteID: String?, siteNo: String?, siteName: String?, crs: String?, version: Int, fetchedAt: Date)?
    /// 秒は現場パックの設定（PackManifest.fixLossS・commLossS）で変えられる。
    public init(fixLossLimit: TimeInterval = BoardTracker.fixLossLimit, commLossLimit: TimeInterval = BoardTracker.commLossLimit) {
        self.fixLossLimit = fixLossLimit; self.commLossLimit = commLossLimit
    }

    @discardableResult
    public mutating func ingest(_ j: [String: Any], now: Date = Date()) -> BoardState {
        var next: [String: Seen] = [:]
        for r in j["rovers"] as? [[String: Any]] ?? [] {
            guard let no = r["rover_no"] as? String else { continue }
            let st = r["status"] as? [String: Any]
            let cor = st?["correction"] as? [String: Any]
            let at = st == nil ? nil : r["at"] as? String
            let prev = seen[no]
            let changedAt: Date = (prev != nil && prev!.at == at) ? prev!.changedAt : now
            let age = Self.num(cor?["age_s"])
            let tile = RoverTile(
                roverNo: no, deviceID: r["device_id"] as? String,
                latitude: Self.num(st?["lat"]), longitude: Self.num(st?["lon"]), heading: Self.num(st?["heading"]),
                solution: st == nil ? .other : SolutionKind.parse(st?["fix"] as? String),
                horizontalAccuracyMeters: Self.num(st?["hacc"]), battery: Self.num(st?["battery"]).map { Int($0) },
                correctionSource: cor?["source"] as? String, correctionAgeSeconds: age,
                correctionOK: (cor?["ok"] as? Bool) ?? (age.map { $0 < 10 } ?? false),
                lastReceivedAt: at, silentSeconds: 0, isGray: true, tone: .gray,
                assigned: Self.int(r["assigned"]), done: Self.int(r["done"]), adopted: Self.int(r["adopted"]))
            // 最後に FIX を見た時刻＝FIX の状態が届いた時刻。FIX でなければ前の値（一度も無ければ最初に見えた時）。
            let lastFixAt: Date = (st != nil && tile.solution == .fix) ? changedAt : (prev?.lastFixAt ?? now)
            next[no] = Seen(at: at, changedAt: changedAt, lastFixAt: lastFixAt, serverStale: (r["stale"] as? Bool) ?? true, tile: tile)
        }
        seen = next
        head = (j["site_id"] as? String, j["site_no"] as? String, j["site_name"] as? String, j["crs"] as? String, Self.int(j["assign_version"]), now)
        return view(now: now)!
    }

    /// 取り直さずに時間だけ進めた時の見え方。まだ一度も取れていなければ nil。
    public func view(now: Date = Date()) -> BoardState? {
        guard let head else { return nil }
        let tiles = seen.values.map { s -> RoverTile in
            var t = s.tile
            t.silentSeconds = max(0, now.timeIntervalSince(s.changedAt))
            t.isGray = s.at == nil || s.serverStale || t.silentSeconds >= Self.silentLimit
            t.tone = t.isGray ? .gray : BoardTone(rawValue: t.solution.rawValue)!
            t.secondsSinceFix = max(0, now.timeIntervalSince(s.lastFixAt))
            if t.silentSeconds >= commLossLimit { t.health = .commLost }
            else if (s.at == nil || t.solution != .fix) && t.secondsSinceFix >= fixLossLimit { t.health = .fixLost }
            else { t.health = .ok }
            return t
        }.sorted { PointName.areInIncreasingOrder($0.roverNo, $1.roverNo) }
        return BoardState(siteID: head.siteID, siteNo: head.siteNo, siteName: head.siteName, crs: head.crs, assignVersion: head.version, rovers: tiles, fetchedAt: head.fetchedAt)
    }

    static func num(_ v: Any?) -> Double? {
        switch v {
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let n as NSNumber: return n.doubleValue
        default: return nil
        }
    }
    static func int(_ v: Any?) -> Int { num(v).map { Int($0) } ?? 0 }
}

import Foundation

// 第1段 残タスク2：点の「済み判定」・「全体 n 点のうち m 点済み」・点名検索。
// 形は artsx 本体の SurveyCore に合わせてある（取り込む時の写し方は docs/iPad画面設計.md §5）。
//   PlannedPoint  ← CoordinateBookEntry（座標簿の1点。名前が id）
//   ObservedMark  ← FieldObservation（id・name・workID・captured.fixQuality・needsResurvey）

/// 点名の照合。座標簿（CoordinateBookStore の name_key）と同じく「前後の空白を除いて大文字」で比べる。
// 判断待ち: 全角と半角（「Ｐ１」と「P1」）を同じ点とみなすか。座標簿は同一視していないので、ここでも同一視しない。
public enum PointName {
    public static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
    /// 一覧の並べ方。数字の所は数として比べる（P2 が P10 より前）。
    // 判断待ち: 座標簿の一覧は ORDER BY name（文字の順＝P10 が P2 より前）。iPad の点一覧は数の順にしたが、揃えるかは少佐と相談。
    public static func areInIncreasingOrder(_ a: String, _ b: String) -> Bool {
        let ka = key(a), kb = key(b)
        let c = ka.compare(kb, options: [.numeric])
        return c == .orderedSame ? a < b : c == .orderedAscending
    }
}

/// 出す（測る）予定の点。座標簿の1点から作る。平面直角の座標は較差を見る時だけ使う（無くてよい）。
/// 目録の pid・画面の名前・座標簿の uuid は別物。照合と割り振りは pid、表示は名前。
public struct PlannedPoint: Equatable, Sendable, Codable, Identifiable {
    /// 目録の pid。空なら名前を pid として扱う（これまでの計画点）。
    public var pid: String
    public var name: String
    /// 座標簿の uuid。全現場で一意の本当の UUID。pid や短い名前は入れない。
    public var bookUUID: String?
    /// 平面直角座標 X（北, m）・Y（東, m）。現場の系で。
    public var northing: Double?
    public var easting: Double?
    /// 高さ（m）。無ければ nil。
    public var height: Double?
    public var kind: String?
    public var workClass: String?
    /// 新点の仮の位置。実測で置き換えても消さない。
    public var provisionalNorthing: Double?
    public var provisionalEasting: Double?
    public var provisionalHeight: Double?
    /// `provisional`＝新点・仮、`measured`＝新点・実測。普通の計画点は nil。
    public var newPointPhase: String?
    public var id: String { PointName.key(pid.isEmpty ? name : pid) }
    public var isNewPoint: Bool { newPointPhase != nil }
    public var newPointLabel: String? {
        switch newPointPhase {
        case "provisional": return "新点・仮"
        case "measured": return "新点・実測"
        default: return nil
        }
    }
    public init(name: String, northing: Double? = nil, easting: Double? = nil, kind: String? = nil,
                pid: String? = nil, bookUUID: String? = nil, height: Double? = nil, workClass: String? = nil,
                provisionalNorthing: Double? = nil, provisionalEasting: Double? = nil, provisionalHeight: Double? = nil,
                newPointPhase: String? = nil) {
        self.pid = pid ?? name
        self.name = name
        self.bookUUID = bookUUID
        self.northing = northing
        self.easting = easting
        self.height = height
        self.kind = kind
        self.workClass = workClass
        self.provisionalNorthing = provisionalNorthing
        self.provisionalEasting = provisionalEasting
        self.provisionalHeight = provisionalHeight
        self.newPointPhase = newPointPhase
    }

    enum CodingKeys: String, CodingKey {
        case pid, name, bookUUID, northing, easting, height, kind, workClass
        case provisionalNorthing, provisionalEasting, provisionalHeight, newPointPhase
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        pid = try c.decodeIfPresent(String.self, forKey: .pid) ?? name
        bookUUID = try c.decodeIfPresent(String.self, forKey: .bookUUID)
        northing = try c.decodeIfPresent(Double.self, forKey: .northing)
        easting = try c.decodeIfPresent(Double.self, forKey: .easting)
        height = try c.decodeIfPresent(Double.self, forKey: .height)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        workClass = try c.decodeIfPresent(String.self, forKey: .workClass)
        provisionalNorthing = try c.decodeIfPresent(Double.self, forKey: .provisionalNorthing)
        provisionalEasting = try c.decodeIfPresent(Double.self, forKey: .provisionalEasting)
        provisionalHeight = try c.decodeIfPresent(Double.self, forKey: .provisionalHeight)
        newPointPhase = try c.decodeIfPresent(String.self, forKey: .newPointPhase)
    }
}

/// 取った観測1件（FieldObservation の要る所だけ）。
public struct ObservedMark: Equatable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var workID: String
    public var solution: SolutionKind
    public var northing: Double?
    public var easting: Double?
    /// 戻り点検で付いた要再測。座標は消さないが「済み」には数えない。
    public var needsResurvey: Bool
    public var recordedAt: Date
    /// 観測の記録の［開始］［終了］を押した時刻。前からの記録には無い（nil）。
    public var startedAt: Date?
    public var endedAt: Date?
    public init(id: UUID = UUID(), name: String, workID: String, solution: SolutionKind, northing: Double? = nil, easting: Double? = nil,
                needsResurvey: Bool = false, recordedAt: Date = Date(), startedAt: Date? = nil, endedAt: Date? = nil) {
        self.id = id; self.name = name; self.workID = workID; self.solution = solution
        self.northing = northing; self.easting = easting; self.needsResurvey = needsResurvey; self.recordedAt = recordedAt
        self.startedAt = startedAt; self.endedAt = endedAt
    }
}

/// 点の詳しい所に出す観測の開始・終了・秒。
public struct PointTiming: Equatable, Sendable {
    public let startedAt: Date
    public let endedAt: Date
    /// 秒に切った時刻どうしの差（共通観測形式の duration_s と同じ式）。
    public var seconds: Double? { QATiming.seconds(start: startedAt, end: endedAt) }
    public var startedText: String { Self.text(startedAt) }
    public var endedText: String { Self.text(endedAt) }
    /// 例「30秒」。終了が開始より前なら「—」。
    public var secondsText: String { seconds.map { "\(Int($0))秒" } ?? "—" }

    /// 一番新しい観測（終了が後の物）の開始・終了。開始・終了の両方がある観測だけを見る。
    public static func latest(named name: String, in observations: [ObservedMark]) -> PointTiming? {
        let k = PointName.key(name)
        return observations.filter { PointName.key($0.name) == k }
            .compactMap { o -> PointTiming? in guard let s = o.startedAt, let e = o.endedAt else { return nil }; return PointTiming(startedAt: s, endedAt: e) }
            .max { $0.endedAt < $1.endedAt }
    }
    /// 日本時間の `yyyy-MM-dd HH:mm:ss`（座標一覧の観測時刻と同じ書き方）。
    static func text(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Asia/Tokyo")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }
}

/// 「済み」の決め方。
// 判断待ち: captain 確認（第1段 結果の確認1）。既定は「同名の観測が1件でもあれば済み」。較差が許容内のものだけにするなら withinTolerance を使う。
// 判断待ち: FLOAT・単独の観測でも「済み」に数えるか。今は解の種類を問わず数える（採否は別＝ReviewPolicy）。
public enum DoneRule: Equatable, Sendable {
    case anyObservation
    case withinTolerance(meters: Double)
}

public enum PointFilter: Sendable { case all, done, remaining }

/// 点ごとの進み。
public struct PointRow: Equatable, Sendable, Identifiable {
    public let point: PlannedPoint
    public let isDone: Bool
    /// 済みの判定に使った観測の数（要再測・別の作業の物は入れない）。
    public let observationCount: Int
    /// 計画の座標との一番小さい較差（m）。座標が無ければ nil。
    public let bestDeltaMeters: Double?
    public var id: String { point.id }
}

/// 全体の進み。画面は summaryText と rows・search を使う。
public struct PointProgress: Sendable {
    public let rule: DoneRule
    public let rows: [PointRow]
    /// 同じ名前（照合キーが同じ）で2回以上あった計画点。数は1点として数える。
    public let duplicatePlanNames: [String]
    /// 計画に無い名前の観測（数えない）。
    public let unplannedObservationNames: [String]

    /// - workID: 指定すると、その作業の観測だけで判定する（別の日・別の現場の観測で「済み」にしない＝BUG-B3b と同じ考え）。
    public init(plan: [PlannedPoint], observations: [ObservedMark], rule: DoneRule = .anyObservation, workID: String? = nil) {
        self.rule = rule
        var seen = Set<String>(), dup = [String](), points = [PlannedPoint]()
        for p in plan {
            let k = p.id
            guard !k.isEmpty else { continue }
            if seen.insert(k).inserted { points.append(p) } else { dup.append(p.name) }
        }
        let usable = observations.filter { !$0.needsResurvey && (workID == nil || $0.workID == workID) }
        var byKey: [String: [ObservedMark]] = [:]
        for o in usable { byKey[PointName.key(o.name), default: []].append(o) }
        var built: [PointRow] = []
        for p in points {
            var os = byKey[p.id] ?? []
            let nameKey = PointName.key(p.name)
            if nameKey != p.id { os += byKey[nameKey] ?? [] }
            var best: Double?
            if let pn = p.northing, let pe = p.easting {
                for o in os { if let on = o.northing, let oe = o.easting { let d = ((on - pn) * (on - pn) + (oe - pe) * (oe - pe)).squareRoot(); best = min(best ?? d, d) } }
            }
            let done: Bool
            switch rule {
            case .anyObservation: done = !os.isEmpty
            case .withinTolerance(let t): done = best.map { $0 <= t } ?? false
            }
            built.append(PointRow(point: p, isDone: done, observationCount: os.count, bestDeltaMeters: best))
        }
        rows = built.sorted { PointName.areInIncreasingOrder($0.point.name, $1.point.name) }
        duplicatePlanNames = dup
        let plannedKeys = Set(points.flatMap { [$0.id, PointName.key($0.name)] })
        unplannedObservationNames = Array(Set(usable.map { PointName.key($0.name) }).subtracting(plannedKeys)).sorted { PointName.areInIncreasingOrder($0, $1) }
    }

    public var total: Int { rows.count }
    public var done: Int { rows.filter(\.isDone).count }
    public var remaining: Int { total - done }
    /// 画面の見出し。例「全体 100 点のうち 3 点済み」。
    public var summaryText: String { "全体 \(total) 点のうち \(done) 点済み" }

    public func row(named name: String) -> PointRow? {
        let k = PointName.key(name)
        return rows.first { $0.id == k || PointName.key($0.point.name) == k }
    }

    /// 点名検索。前方一致（座標簿の絞り込みと同じ）を先に、続けて途中一致を並べる。空なら全部。
    public func search(_ query: String, filter: PointFilter = .all) -> [PointRow] {
        let pool = rows.filter { r in
            switch filter { case .all: return true; case .done: return r.isDone; case .remaining: return !r.isDone }
        }
        let q = PointName.key(query)
        guard !q.isEmpty else { return pool }
        func keys(_ r: PointRow) -> [String] { [r.id, PointName.key(r.point.name)] }
        let head = pool.filter { keys($0).contains { $0.hasPrefix(q) } }
        let middle = pool.filter { r in !keys(r).contains { $0.hasPrefix(q) } && keys(r).contains { $0.contains(q) } }
        return head + middle
    }
}

import Foundation

// 計画 段5 G：観測の採否（画面は持たない）。
// ・FIX はそのまま採用できる。FLOAT・単独・その他は理由を書かないと採用できない。
// ・採否は追記のみの帳面（ReviewLedger）に残す。理由・誰が・いつ・解の種類も残す。
// ・同じ観測の再送（同じ obs_id）は受け箱（ObservationInbox）で1件にまとめる。中身が違えば上書きせず別に残す。
// ・採用の送信は obs_id から決まる冪等キーで送る（送り直しても二重にならない）。

/// 採否にかける観測1件。
public struct ReviewCandidate: Codable, Equatable, Sendable, Identifiable {
    public var obsID: String
    public var pointUUID: String
    public var pointName: String
    public var roverNo: String
    public var solution: SolutionKind
    public var horizontalAccuracyMeters: Double?
    public var northing: Double
    public var easting: Double
    /// 座標簿（計画）との較差（m）。計画座標が無ければ nil。
    public var deltaMeters: Double?
    /// どの現場パックの版で測ったか（版番号・全体ハッシュ。箱166-4）。無ければ nil（今の版と確かめられない）。
    public var packVersion: Int?
    public var packSHA256: String?
    public var id: String { obsID }
    public init(obsID: String, pointUUID: String, pointName: String, roverNo: String, solution: SolutionKind,
                horizontalAccuracyMeters: Double? = nil, northing: Double, easting: Double, deltaMeters: Double? = nil,
                packVersion: Int? = nil, packSHA256: String? = nil) {
        self.obsID = obsID; self.pointUUID = pointUUID; self.pointName = pointName; self.roverNo = roverNo; self.solution = solution
        self.horizontalAccuracyMeters = horizontalAccuracyMeters; self.northing = northing; self.easting = easting; self.deltaMeters = deltaMeters
        self.packVersion = packVersion; self.packSHA256 = packSHA256
    }
    /// 今の版（pack）で測った観測か。版番号と全体ハッシュの両方が合う時だけ true。
    public func matches(_ pack: PackRef) -> Bool { packVersion == pack.version && packSHA256?.lowercased() == pack.sha256.lowercased() }
}

/// 現場パックの版（版番号と目録の全体ハッシュ）。
public struct PackRef: Codable, Equatable, Sendable {
    public var version: Int
    public var sha256: String
    public init(version: Int, sha256: String) { self.version = version; self.sha256 = sha256.lowercased() }
}

public enum ReviewDecision: String, Codable, Sendable, CaseIterable { case adopt, hold, reject
    public var label: String { switch self { case .adopt: return "採用"; case .hold: return "保留"; case .reject: return "却下" } }
}

/// 採否のボタンの目安。
public enum ReviewGate: Equatable, Sendable {
    case ok
    /// 理由を書けば押せる。文字は画面にそのまま出す。
    case needsReason(String)
}

public enum ReviewError: Error, Equatable, Sendable {
    case reasonRequired(String)
    case surveyorRequired
}

public enum ReviewPolicy {
    /// 押してよいか。
    // 判断待ち: 却下にも理由を必須にした（計画 §2 G「理由つき」）。保留は理由なしで押せる。
    // 判断待ち: FIX でも較差（deltaMeters）や精度（hacc）が大きい時に理由を求めるか。閾値は WorkAccuracy（作業の要求精度）から取るのが筋だが、今は見ていない。
    public static func gate(_ c: ReviewCandidate, decision: ReviewDecision, reason: String?) -> ReviewGate {
        let has = !(reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch decision {
        case .adopt:
            if c.solution == .fix || has { return .ok }
            return .needsReason("\(c.solution.label) の観測は、理由を書かないと採用できません")
        case .reject:
            return has ? .ok : .needsReason("却下には理由が要ります")
        case .hold:
            return .ok
        }
    }
    /// 採用の送信の冪等キー。同じ観測なら何度送っても同じ（サーバの changeset が1件にまとめる）。
    public static func adoptIdemKey(obsID: String) -> String { "adopt-\(obsID)" }
    /// `Commander.adopt(points:)` に渡す1点（計画点に観測の値を採用値として入れる）。
    public static func adoptPoint(_ c: ReviewCandidate) -> [String: Any] {
        ["uuid": c.pointUUID, "name": c.pointName, "observations": [Any](), "adopt": ["N": c.northing, "E": c.easting]]
    }
}

/// 採否の記録1行。消さない・書き換えない。
public struct ReviewRecord: Codable, Equatable, Sendable {
    public var obsID: String
    public var pointName: String
    public var roverNo: String
    public var solution: SolutionKind
    public var decision: ReviewDecision
    public var reason: String?
    /// 決めた測量士（業務口の測量士の id）。
    public var by: String
    public var at: Date
}

/// 採否の帳面（追記のみ）。今の決定は観測ごとの最後の行。
// 判断待ち: 業務口の changeset の採用（adopt）には理由の欄が無い（理由を受けるのは差異の resolve だけ）。
//          理由は今はこの帳面（iPad の中・ファイル）にだけ残る。サーバにも残すなら adopt に reason を足す（サーバ側の変更）。
public struct ReviewLedger: Codable, Equatable, Sendable {
    public private(set) var records: [ReviewRecord] = []
    public init() {}

    public enum Outcome: Equatable, Sendable { case recorded, unchanged }

    /// 決める。目安を満たさなければ投げる（記録しない）。同じ観測に同じ決定・同じ理由なら記録を増やさない（再送・二度押し）。
    @discardableResult
    public mutating func decide(_ c: ReviewCandidate, _ d: ReviewDecision, reason: String?, by: String, at: Date = Date()) throws -> Outcome {
        guard !by.trimmingCharacters(in: .whitespaces).isEmpty else { throw ReviewError.surveyorRequired }
        if case .needsReason(let why) = ReviewPolicy.gate(c, decision: d, reason: reason) { throw ReviewError.reasonRequired(why) }
        let r = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = (r?.isEmpty ?? true) ? nil : r
        if let cur = current(c.obsID), cur.decision == d, cur.reason == clean { return .unchanged }
        records.append(ReviewRecord(obsID: c.obsID, pointName: c.pointName, roverNo: c.roverNo, solution: c.solution, decision: d, reason: clean, by: by, at: at))
        return .recorded
    }
    public func current(_ obsID: String) -> ReviewRecord? { records.last { $0.obsID == obsID } }
    public func history(_ obsID: String) -> [ReviewRecord] { records.filter { $0.obsID == obsID } }

    public static func load(_ file: URL) -> ReviewLedger {
        guard let d = try? Data(contentsOf: file), let v = try? Self.decoder.decode(ReviewLedger.self, from: d) else { return ReviewLedger() }
        return v
    }
    public func save(_ file: URL) throws { try Self.encoder.encode(self).write(to: file, options: .atomic) }
    static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }
    static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

/// 届いた観測の受け箱。同じ obs_id は1件にまとめる。
public struct ObservationInbox: Codable, Equatable, Sendable {
    public private(set) var items: [ReviewCandidate] = []
    /// 同じ obs_id・同じ中身の再送を捨てた数。
    public private(set) var duplicateCount = 0
    /// 同じ obs_id なのに中身が違った物（先に来た方を残し、後の方はここに残す＝人が見る）。
    public private(set) var mismatched: [ReviewCandidate] = []
    /// 今の現場パックの版と違う版で測った物（版番号か全体ハッシュが違う・版が無い）。採否の列に出さず、ここに残す（人が見る）。
    public private(set) var packMismatched: [ReviewCandidate] = []
    public init() {}

    public enum Outcome: Equatable, Sendable { case added, duplicate, mismatch, packMismatch }

    /// pack が分かっていれば、その版で測った観測だけ受ける（箱166-4）。pack が nil なら版は見ない。
    // 判断待ち: 今の版が分からない（目録を出していない・取れていない）時も受けるか。今は受ける（版の確かめは無し）。
    @discardableResult
    public mutating func receive(_ c: ReviewCandidate, pack: PackRef? = nil) -> Outcome {
        if let pack, !c.matches(pack) {
            if !packMismatched.contains(c) { packMismatched.append(c) }
            return .packMismatch
        }
        guard let old = items.first(where: { $0.obsID == c.obsID }) else { items.append(c); return .added }
        if old == c { duplicateCount += 1; return .duplicate }
        if !mismatched.contains(c) { mismatched.append(c) }
        return .mismatch
    }
    /// まだ決めていない物と保留の物（採否の列に出す）。
    public func pending(_ ledger: ReviewLedger) -> [ReviewCandidate] {
        items.filter { c in
            guard let cur = ledger.current(c.obsID) else { return true }
            return cur.decision == .hold
        }
    }
}

import Foundation

// 現場パックの版・判定基準・共通観測形式・精度の換算（設計：docs/設計_アーツX_版管理と自動再割当_2026-12-15.md）。
// 合否の正はサーバ。端末の判定は「送る前の見込み」と「再観測の条件を守る」ために使う。
// 答えは Swift・Kotlin・Python で同じ（試験データ artsx_qa_vectors.json）。

// MARK: - 精度の換算（artsx-acc/1）

/// 受信機の機種ごとの換算規則（機種プロファイルの `accuracy` の欄）。
public struct AccuracyRule: Codable, Equatable, Sendable {
    public var ruleVersion: Int
    /// 受信機が出す水平精度の定義：drms・sigma_axis・cep50・r95・2drms
    public var hDef: String
    /// 受信機が出す高さ精度の定義：sigma・p95
    public var vDef: String
    public var hScale: Double
    public var vScale: Double
    /// 水平精度が無い時の HDOP の係数（解の種類ごと。fix・float・other）
    public var hdopUERE: [String: Double]
    /// 高さ精度が無い時の水平精度の倍率
    public var vFromH: Double
    enum CodingKeys: String, CodingKey {
        case ruleVersion = "rule_version", hDef = "h_def", vDef = "v_def", hScale = "h_scale", vScale = "v_scale", hdopUERE = "hdop_uere", vFromH = "v_from_h"
    }
    public static let defaultUERE: [String: Double] = ["fix": 0.01, "float": 0.3, "other": 1.5]
    /// 台帳に無い機種に使う汎用の規則（今の NMEA の読み手と同じ答え）。
    public static let generic = AccuracyRule(ruleVersion: 1, hDef: "drms", vDef: "sigma", hScale: 1, vScale: 1, hdopUERE: defaultUERE, vFromH: 1.8)
    public init(ruleVersion: Int = 1, hDef: String = "drms", vDef: String = "sigma", hScale: Double = 1, vScale: Double = 1,
                hdopUERE: [String: Double] = AccuracyRule.defaultUERE, vFromH: Double = 1.8) {
        self.ruleVersion = ruleVersion; self.hDef = hDef; self.vDef = vDef; self.hScale = hScale; self.vScale = vScale; self.hdopUERE = hdopUERE; self.vFromH = vFromH
    }
    /// 欠けた欄は汎用の値で埋める（プロファイルの JSON から）。
    public init(json: [String: Any]) {
        self.init(ruleVersion: json["rule_version"] as? Int ?? 1, hDef: json["h_def"] as? String ?? "drms", vDef: json["v_def"] as? String ?? "sigma",
                  hScale: (json["h_scale"] as? NSNumber)?.doubleValue ?? 1, vScale: (json["v_scale"] as? NSNumber)?.doubleValue ?? 1,
                  hdopUERE: (json["hdop_uere"] as? [String: Any])?.compactMapValues { ($0 as? NSNumber)?.doubleValue } ?? AccuracyRule.defaultUERE,
                  vFromH: (json["v_from_h"] as? NSNumber)?.doubleValue ?? 1.8)
    }
}

public enum AccuracyNormalizerError: Error, Equatable { case unknownDefinition(String), noInput }

/// 精度の推定値を共通の定義（水平＝1σ 合成半径 DRMS、高さ＝1σ、メートル）に換算する。
public enum AccuracyNormalizer {
    public static let basis = "artsx-acc/1"
    /// 水平の定義 → DRMS への係数（円形の正規分布を仮定）。
    public static let horizontalFactor: [String: Double] = [
        "drms": 1.0, "sigma_axis": 2.0.squareRoot(), "cep50": 2.0.squareRoot() / 1.177410, "r95": 2.0.squareRoot() / 2.447747, "2drms": 0.5,
    ]
    /// 高さの定義 → 1σ への係数。
    public static let verticalFactor: [String: Double] = ["sigma": 1.0, "p95": 1 / 1.959964]
    /// 0.1mm に丸める（3つの言語で同じ式）。
    public static func round4(_ x: Double) -> Double { (x * 10000 + 0.5).rounded(.down) / 10000 }

    /// - Parameters: rawH・rawV は受信機が出した精度（定義は rule のとおり）、solution は fix・float・dgnss・single・none。
    public static func normalize(rawH: Double?, rawV: Double?, solution: String, hdop: Double?, rule: AccuracyRule) throws -> (h: Double, v: Double) {
        let h: Double
        if let rawH {
            guard let f = horizontalFactor[rule.hDef] else { throw AccuracyNormalizerError.unknownDefinition(rule.hDef) }
            h = rawH * f * rule.hScale
        } else if let hdop {
            let u = rule.hdopUERE[solution] ?? rule.hdopUERE["other"] ?? AccuracyRule.defaultUERE["other"]!
            h = hdop * u * rule.hScale
        } else { throw AccuracyNormalizerError.noInput }
        let v: Double
        if let rawV {
            guard let f = verticalFactor[rule.vDef] else { throw AccuracyNormalizerError.unknownDefinition(rule.vDef) }
            v = rawV * f * rule.vScale
        } else { v = h * rule.vFromH }
        return (round4(h), round4(v))
    }
}

// MARK: - 共通観測形式（artsx-obs/1）

/// 観測結果を機種によらない形で持つ。サーバへはこの形で送る。
public struct CommonObservation: Equatable, Sendable {
    public var obsID: String
    public var siteID: String
    public var pointID: String
    public var packVersion: Int
    public var workClass: String
    public var observedAt: Date
    public var durationS: Double
    /// fix・float・dgnss・single・none
    public var solution: String
    public var fixRatio: Double?
    public var pdop: Double?
    public var sats: Int?
    /// 共通の定義（artsx-acc/1）の水平・高さ精度（m）
    public var hAccM: Double?
    public var vAccM: Double?
    public var n: Double?
    public var e: Double?
    public var crs: String?
    public var lat: Double?
    public var lon: Double?
    public var ellH: Double?
    /// 現場の座標系で出した高さ。世界の座標系の現場だけ入れる。
    public var h: Double?
    public var receiverModel: String?
    public var profileVersion: Int?
    /// 換算前の値（記録用）
    public var rawAcc: RawAccuracy?
    /// どの割当で測ったか（割当ID・割り振りの版）。担当が移った後の遅れた結果をサーバが採用しないため。
    public var assignmentID: String?
    public var assignVersion: Int?
    /// 測った時の現場パックの全体ハッシュ（目録の指紋。版番号と組で版を決める。箱166-4）。
    public var packSHA256: String?
    /// 端末の判定（仮）。サーバは使わず、自分で判定し直した物を最終とする。
    public var deviceVerdict: QAVerdict?
    /// 観測の記録を始めた・終えた時刻（任意）。両方あれば秒はこの2つから出す。
    public var startedAt: Date?
    public var endedAt: Date?
    /// 測った点名。空なら送らない。
    public var measuredName: String?
    /// 測った端末の名前。空なら送らない。
    public var name2: String?

    /// 秒：開始と終了が両方あればその差（秒に切った時刻どうし。終了が前なら nil）、無ければ durationS。
    public var effectiveDurationS: Double? {
        if let s = startedAt, let e = endedAt { return QATiming.seconds(start: s, end: e) }
        return durationS
    }
    /// 始めた時刻：開始の欄、無ければ観測時刻から秒を引いた物（今までの式）。
    public var effectiveStart: Date { startedAt ?? observedAt.addingTimeInterval(-durationS) }
    /// 開始〜終了の集計を入れる（観測時刻＝終了、FIX 率・PDOP 最大）。
    public mutating func apply(span: ObservationSpan) {
        startedAt = span.startedAt; endedAt = span.endedAt; observedAt = span.endedAt; durationS = span.durationS ?? 0
        fixRatio = span.fixRatio; pdop = span.pdopMax
    }

    public init(obsID: String, siteID: String, pointID: String, packVersion: Int, workClass: String, observedAt: Date, durationS: Double,
                solution: String, fixRatio: Double? = nil, pdop: Double? = nil, sats: Int? = nil, hAccM: Double? = nil, vAccM: Double? = nil,
                n: Double? = nil, e: Double? = nil, crs: String? = nil, lat: Double? = nil, lon: Double? = nil, ellH: Double? = nil,
                receiverModel: String? = nil, profileVersion: Int? = nil, rawAcc: RawAccuracy? = nil) {
        self.obsID = obsID; self.siteID = siteID; self.pointID = pointID; self.packVersion = packVersion; self.workClass = workClass
        self.observedAt = observedAt; self.durationS = durationS; self.solution = solution; self.fixRatio = fixRatio; self.pdop = pdop; self.sats = sats
        self.hAccM = hAccM; self.vAccM = vAccM; self.n = n; self.e = e; self.crs = crs; self.lat = lat; self.lon = lon; self.ellH = ellH
        self.receiverModel = receiverModel; self.profileVersion = profileVersion; self.rawAcc = rawAcc
        self.assignmentID = nil; self.assignVersion = nil; self.packSHA256 = nil; self.deviceVerdict = nil
        self.startedAt = nil; self.endedAt = nil
        self.h = nil
        self.measuredName = nil; self.name2 = nil
    }
    public static func == (a: Self, b: Self) -> Bool { NSDictionary(dictionary: a.toJSON()).isEqual(to: b.toJSON()) }

    /// 端末の解の種類（FixQuality の rawValue）→ 共通の解の種別。
    public static func solution(fromFixQuality q: String) -> String {
        switch q { case "rtkFix", "fix", "FIX": return "fix"; case "float", "FLOAT": return "float"; case "dgps", "dgnss": return "dgnss"
        case "standalone", "clas", "single": return "single"; default: return "none" }
    }

    /// 受信機の生の精度をプロファイルの規則で換算して入れる。
    public mutating func applyAccuracy(rawH: Double?, rawV: Double?, hdop: Double?, rule: AccuracyRule, source: String) throws {
        let r = try AccuracyNormalizer.normalize(rawH: rawH, rawV: rawV, solution: solution, hdop: hdop, rule: rule)
        hAccM = r.h; vAccM = r.v
        rawAcc = RawAccuracy(h: rawH, v: rawV, hdop: hdop, hDef: rule.hDef, vDef: rule.vDef, source: source, ruleVersion: rule.ruleVersion)
    }

    public static let isoFormatter: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    public func toJSON() -> [String: Any] {
        var j: [String: Any] = ["format": "artsx-obs/1", "obs_id": obsID, "site_id": siteID, "point_id": pointID, "pack_version": packVersion,
                                "work_class": workClass, "observed_at": Self.isoFormatter.string(from: observedAt), "duration_s": effectiveDurationS ?? durationS,
                                "solution": solution, "acc_basis": AccuracyNormalizer.basis]
        func put(_ k: String, _ v: Any?) { if let v { j[k] = v } }
        put("fix_ratio", fixRatio); put("pdop", pdop); put("sats", sats); put("h_acc_m", hAccM); put("v_acc_m", vAccM)
        put("n", n); put("e", e); put("h", h); put("crs", crs); put("lat", lat); put("lon", lon); put("ell_h", ellH); put("raw_acc", rawAcc?.toJSON())
        put("assignment_id", assignmentID); put("assign_version", assignVersion); put("pack_sha256", packSHA256)
        put("started_at", startedAt.map { Self.isoFormatter.string(from: $0) }); put("ended_at", endedAt.map { Self.isoFormatter.string(from: $0) })
        if let d = deviceVerdict { j["device_verdict"] = ["stage": "provisional", "pass": d.pass, "reasons": d.reasons] }
        var rcv: [String: Any] = [:]; if let receiverModel { rcv["model"] = receiverModel }; if let profileVersion { rcv["profile_version"] = profileVersion }
        if !rcv.isEmpty { j["receiver"] = rcv }
        if let label = ObservationLabel.json(name: measuredName, name2: name2) { j["label"] = label }
        return j
    }
}

/// 観測に付ける点名と端末名。artsx-label/1。
public enum ObservationLabel {
    public static let schema = "artsx-label/1"
    public static let limit = 64

    public static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= limit else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }) else { return nil }
        return trimmed
    }

    public static func json(name: String?, name2: String?) -> [String: Any]? {
        let cleanedName = clean(name)
        let cleanedDevice = clean(name2)
        guard cleanedName != nil || cleanedDevice != nil else { return nil }
        var label: [String: Any] = ["schema": schema]
        if let cleanedName { label["name"] = cleanedName }
        if let cleanedDevice { label["name2"] = cleanedDevice }
        return label
    }
}

/// サーバが返す、最後に測った名前。欄が無い・null なら nil。
public struct MeasuredLabel: Equatable, Sendable {
    public var name: String?
    public var name2: String?

    public init(name: String? = nil, name2: String? = nil) {
        self.name = name
        self.name2 = name2
    }

    public static func parse(_ any: Any?) -> MeasuredLabel? {
        guard let dict = any as? [String: Any] else { return nil }
        let name = ObservationLabel.clean(dict["name"] as? String)
        let name2 = ObservationLabel.clean(dict["name2"] as? String)
        guard name != nil || name2 != nil else { return nil }
        return MeasuredLabel(name: name, name2: name2)
    }

    /// 「測った名前 K6（2号機）」。名前が無ければ nil。
    public var note: String? {
        switch (name, name2) {
        case let (name?, device?): return "測った名前 \(name)（\(device)）"
        case let (name?, nil): return "測った名前 \(name)"
        case let (nil, device?): return "測った名前 （\(device)）"
        case (nil, nil): return nil
        }
    }
}

/// 換算前の精度（記録用。サーバが同じ規則で換算し直せるように定義名と規則の版を残す）。
public struct RawAccuracy: Equatable, Sendable {
    public var h: Double?, v: Double?, hdop: Double?, hDef: String, vDef: String, source: String, ruleVersion: Int
    public init(h: Double?, v: Double?, hdop: Double?, hDef: String, vDef: String, source: String, ruleVersion: Int) {
        self.h = h; self.v = v; self.hdop = hdop; self.hDef = hDef; self.vDef = vDef; self.source = source; self.ruleVersion = ruleVersion
    }
    public func toJSON() -> [String: Any] {
        var j: [String: Any] = ["h_def": hDef, "v_def": vDef, "source": source, "rule_version": ruleVersion]
        if let h { j["h"] = h }; if let v { j["v"] = v }; if let hdop { j["hdop"] = hdop }
        return j
    }
}

// MARK: - 判定基準（artsx-criteria/1）と合否

public struct QAClassCriteria: Equatable, Sendable {
    public var hM: Double?, vM: Double?, solutions: [String]?, minFixRatio: Double?, maxPDOP: Double?, minDurationS: Double?, minSats: Int?
    public init(hM: Double? = nil, vM: Double? = nil, solutions: [String]? = nil, minFixRatio: Double? = nil, maxPDOP: Double? = nil,
                minDurationS: Double? = nil, minSats: Int? = nil) {
        self.hM = hM; self.vM = vM; self.solutions = solutions; self.minFixRatio = minFixRatio; self.maxPDOP = maxPDOP; self.minDurationS = minDurationS; self.minSats = minSats
    }
    init(json j: [String: Any]) {
        func d(_ k: String) -> Double? { (j[k] as? NSNumber)?.doubleValue }
        self.init(hM: d("h_m"), vM: d("v_m"), solutions: j["solutions"] as? [String], minFixRatio: d("min_fix_ratio"), maxPDOP: d("max_pdop"),
                  minDurationS: d("min_duration_s"), minSats: (j["min_sats"] as? NSNumber)?.intValue)
    }
}

public struct QACriteria: Equatable, Sendable {
    public var criteriaVersion: Int
    public var classes: [String: QAClassCriteria]
    public init(criteriaVersion: Int, classes: [String: QAClassCriteria]) { self.criteriaVersion = criteriaVersion; self.classes = classes }
    public init(json j: [String: Any]) {
        criteriaVersion = (j["criteria_version"] as? NSNumber)?.intValue ?? 0
        classes = ((j["classes"] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? [String: Any]).map(QAClassCriteria.init(json:)) }
    }
}

public struct QAVerdict: Equatable, Sendable {
    public let pass: Bool
    /// solution・fix_ratio・pdop・h_acc・v_acc・duration・sats・missing:<項目>・unknown_class
    public let reasons: [String]
}

/// 判定（サーバと同じ順・同じ理由の名前）。境目ちょうどは合格。
public enum QAJudge {
    public static func evaluate(_ o: [String: Any], workClass: String, criteria: QACriteria) -> QAVerdict {
        let c: QAClassCriteria
        if let known = criteria.classes[workClass] {
            c = known
        } else if workClass == "newpoint" {
            // 古い目録に newpoint が無くても落とさない。精度は杭打ち並み。合否の正はサーバー。
            c = QAClassCriteria(hM: 0.02, vM: 0.01, solutions: ["fix"], minFixRatio: 0.95, maxPDOP: 4.0, minDurationS: 5)
        } else {
            return QAVerdict(pass: false, reasons: ["unknown_class"])
        }
        var r: [String] = []
        func num(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        if let s = c.solutions {
            if let v = o["solution"] as? String { if !s.contains(v) { r.append("solution") } } else { r.append("missing:solution") }
        }
        if let m = c.minFixRatio { if let v = num("fix_ratio") { if v < m { r.append("fix_ratio") } } else { r.append("missing:fix_ratio") } }
        if let m = c.maxPDOP { if let v = num("pdop") { if v > m { r.append("pdop") } } else { r.append("missing:pdop") } }
        if let m = c.hM { if let v = num("h_acc_m") { if v > m { r.append("h_acc") } } else { r.append("missing:h_acc") } }
        if let m = c.vM { if let v = num("v_acc_m") { if v > m { r.append("v_acc") } } else { r.append("missing:v_acc") } }
        if let m = c.minDurationS { if let v = QATiming.duration(o) { if v < m { r.append("duration") } } else { r.append("missing:duration") } }
        if let m = c.minSats { if let v = num("sats") { if v < Double(m) { r.append("sats") } } else { r.append("missing:sats") } }
        return QAVerdict(pass: r.isEmpty, reasons: r)
    }
    public static func evaluate(_ o: CommonObservation, criteria: QACriteria) -> QAVerdict { evaluate(o.toJSON(), workClass: o.workClass, criteria: criteria) }
}

// MARK: - 観測の開始・終了と占有時間

/// 開始〜終了のあいだの1エポック。solution は共通の解の種別（fix・float・dgnss・single・none）。
public struct QAEpoch: Equatable, Sendable {
    public let t: Date, solution: String, pdop: Double?
    public init(t: Date, solution: String, pdop: Double?) { self.t = t; self.solution = solution; self.pdop = pdop }
}

/// 開始〜終了の集計。秒は「エポックを集めた時間」（FIX 継続秒ではない）。
public struct ObservationSpan: Equatable, Sendable {
    public let startedAt: Date, endedAt: Date, epochs: Int, fixRatio: Double?, pdopMax: Double?
    public init(startedAt: Date, endedAt: Date, epochs: Int, fixRatio: Double?, pdopMax: Double?) {
        self.startedAt = startedAt; self.endedAt = endedAt; self.epochs = epochs; self.fixRatio = fixRatio; self.pdopMax = pdopMax
    }
    public var durationS: Double? { QATiming.seconds(start: startedAt, end: endedAt) }
}

/// 開始・終了の時刻の扱い（Swift・Kotlin・Python で同じ答え。試験データの timing・window）。
public enum QATiming {
    static func parse(_ x: Any?) -> Date? { (x as? String).flatMap { CommonObservation.isoFormatter.date(from: $0) } }
    /// 秒に切った時刻どうしの差。終了が開始より前なら nil。
    public static func seconds(start: Date, end: Date) -> Double? {
        let s = start.timeIntervalSince1970.rounded(.down), e = end.timeIntervalSince1970.rounded(.down)
        return e < s ? nil : e - s
    }
    /// 観測の秒：started_at と ended_at が両方読めればその差、無ければ duration_s。
    public static func duration(_ o: [String: Any]) -> Double? {
        if let s = parse(o["started_at"]), let e = parse(o["ended_at"]) { return seconds(start: s, end: e) }
        return (o["duration_s"] as? NSNumber)?.doubleValue
    }
    /// 始めた時刻：started_at、無ければ observed_at から秒を引く。
    public static func start(_ o: [String: Any]) -> Date? {
        if let s = parse(o["started_at"]) { return s }
        guard let at = parse(o["observed_at"]), let d = duration(o) else { return nil }
        return at.addingTimeInterval(-d)
    }
    /// 再観測の条件との照合（tooEarly・tooShort、守れていれば nil）。始めた時刻か秒が分からなければ、条件がある限り拒否する。
    public static func refusal(_ o: [String: Any], conditions c: ResurveyConditions?) -> Child.SubmitRefusal? {
        guard let c else { return nil }
        if c.notBefore != nil { guard let st = start(o), c.mayStart(at: st) else { return .tooEarly } }
        if c.minDurationS != nil { guard let d = duration(o), c.durationOK(d) else { return .tooShort } }
        return nil
    }
    /// 開始〜終了（両端を含む）のエポックから FIX 率（0.1mm と同じ丸め）・PDOP 最大・数を出す。
    public static func summarize(_ epochs: [QAEpoch], startedAt: Date, endedAt: Date) -> ObservationSpan {
        let inside = epochs.filter { $0.t >= startedAt && $0.t <= endedAt }
        let ratio = inside.isEmpty ? nil : AccuracyNormalizer.round4(Double(inside.filter { $0.solution == "fix" }.count) / Double(inside.count))
        return ObservationSpan(startedAt: startedAt, endedAt: endedAt, epochs: inside.count, fixRatio: ratio, pdopMax: inside.compactMap(\.pdop).max())
    }
}

/// 観測の記録の［開始］［終了］のあいだのエポックを貯める（アプリが持つ）。
public struct ObservationWindow: Sendable {
    public private(set) var startedAt: Date?
    private var epochs: [QAEpoch] = []
    public init() {}
    public var isOpen: Bool { startedAt != nil }
    public var count: Int { epochs.count }
    /// ［開始］を押した時刻。前の分は捨てる。
    public mutating func begin(at t: Date) { startedAt = t; epochs = [] }
    /// 開始より後のエポックだけ貯める。開始を押していなければ何もしない。
    public mutating func observe(t: Date, solution: String, pdop: Double?) {
        guard let s = startedAt, t >= s else { return }
        epochs.append(QAEpoch(t: t, solution: solution, pdop: pdop))
    }
    /// ［終了］を押した時刻で閉じて集計する。開始が無い・終了が開始より前なら nil（閉じるのは同じ）。
    public mutating func end(at t: Date) -> ObservationSpan? {
        guard let s = startedAt else { return nil }
        let list = epochs; cancel()
        guard QATiming.seconds(start: s, end: t) != nil else { return nil }
        return QATiming.summarize(list, startedAt: s, endedAt: t)
    }
    public mutating func cancel() { startedAt = nil; epochs = [] }
}

// MARK: - パックの目録（artsx-pack/1）

public struct PackPoint: Equatable, Sendable {
    public let pid: String, name: String, workClass: String
    public let n: Double?, e: Double?, lat: Double?, lon: Double?
    public let h: Double?
    /// 座標簿の uuid。目録に無ければ nil。pid とは別。
    public let uuid: String?
}

public struct PackFileEntry: Equatable, Sendable { public let name: String, sha256: String, size: Int? }

public enum PackManifestError: Error, Equatable { case fingerprintMismatch, badFormat, fileNotInManifest(String), fileHashMismatch(String) }

public struct PackManifest: Equatable, Sendable {
    public let siteID: String
    public let version: Int
    public let sha256: String
    public let crs: String?
    public let criteria: QACriteria
    public let points: [PackPoint]
    public let files: [PackFileEntry]
    /// 検出・再観測の設定（秒）。無ければ既定（60・180・600）。
    public let fixLossS: Double, commLossS: Double, resurveyGapS: Double

    /// サーバの返事 `{version, manifest_json, manifest_sha256}` を、指紋を確かめてから読む（1字でも違えば投げる）。
    public static func verify(manifestJSON: String, sha256: String) throws -> PackManifest {
        guard SHA256Hex.of(Data(manifestJSON.utf8)) == sha256.lowercased() else { throw PackManifestError.fingerprintMismatch }
        guard let j = (try? JSONSerialization.jsonObject(with: Data(manifestJSON.utf8))) as? [String: Any],
              j["format"] as? String == "artsx-pack/1", let sid = j["site_id"] as? String, let v = (j["version"] as? NSNumber)?.intValue
        else { throw PackManifestError.badFormat }
        func d(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
        let pts = (j["points"] as? [[String: Any]] ?? []).compactMap { p -> PackPoint? in
            guard let pid = (p["pid"] as? String) ?? (p["point_id"] as? String) ?? (p["point_uuid"] as? String) else { return nil }
            let uuid = (p["uuid"] as? String) ?? (p["point_uuid"] as? String)
            return PackPoint(pid: pid, name: p["name"] as? String ?? pid, workClass: p["work_class"] as? String ?? "", n: d(p["n"]) ?? d(p["N"]), e: d(p["e"]) ?? d(p["E"]), lat: d(p["lat"]), lon: d(p["lon"]), h: d(p["h"]) ?? d(p["H"]) ?? d(p["height"]), uuid: uuid)
        }
        let fs = (j["files"] as? [[String: Any]] ?? []).compactMap { f -> PackFileEntry? in
            guard let n = f["name"] as? String, let s = f["sha256"] as? String else { return nil }
            return PackFileEntry(name: n, sha256: s.lowercased(), size: (f["size"] as? NSNumber)?.intValue)
        }
        let st = j["settings"] as? [String: Any] ?? [:]
        return PackManifest(siteID: sid, version: v, sha256: sha256.lowercased(), crs: j["crs"] as? String,
                            criteria: QACriteria(json: j["criteria"] as? [String: Any] ?? [:]), points: pts, files: fs,
                            fixLossS: d(st["fix_loss_s"]) ?? 60, commLossS: d(st["comm_loss_s"]) ?? 180, resurveyGapS: d(st["resurvey_gap_s"]) ?? 600)
    }
    /// 落としたファイルを目録の sha256 と照合する（艦の目録・X-SHA256 の照合に足す）。
    public func check(file name: String, data: Data) throws {
        guard let f = files.first(where: { $0.name == name }) else { throw PackManifestError.fileNotInManifest(name) }
        guard SHA256Hex.of(data) == f.sha256 else { throw PackManifestError.fileHashMismatch(name) }
    }
    public func point(_ pid: String) -> PackPoint? { points.first { $0.pid == pid } }
}

// MARK: - 再観測の条件・版の知らせ

public struct ResurveyConditions: Equatable, Sendable {
    public let notBefore: Date?
    public let minDurationS: Double?
    public let reposition: Bool
    public init(notBefore: Date?, minDurationS: Double?, reposition: Bool) { self.notBefore = notBefore; self.minDurationS = minDurationS; self.reposition = reposition }
    init?(json: [String: Any]?) {
        guard let j = json else { return nil }
        self.init(notBefore: (j["not_before"] as? String).flatMap { CommonObservation.isoFormatter.date(from: $0) },
                  minDurationS: (j["min_duration_s"] as? NSNumber)?.doubleValue, reposition: j["reposition"] as? Bool ?? false)
    }
    /// 観測を始めてよいか（時刻）。
    public func mayStart(at now: Date) -> Bool { notBefore.map { now >= $0 } ?? true }
    /// この観測時間で記録してよいか。
    public func durationOK(_ s: Double) -> Bool { minDurationS.map { s >= $0 } ?? true }
}

public struct AssignedItem: Equatable, Sendable {
    public let pid: String, state: String, attempt: Int
    /// 割当ID（同じ点でも割り当て直すたびに変わる）
    public let assignmentID: String?
    public let conditions: ResurveyConditions?
}

/// 状態送信の返事に入る版（新しい版の知らせ）。
public struct VersionNotice: Equatable, Sendable { public let packVersion: Int?; public let assignVersion: Int? }

/// サーバの合否の返事。
public struct ResultReply: Equatable, Sendable {
    public let verdict: String, reasons: [String], state: String?, packVersion: Int?
    /// サーバの判定は final（最終）。
    public let stage: String?
}

// MARK: - 子機・司令塔に足す呼び出し

extension Child {
    /// 目録を取り、指紋を確かめて覚える。誘導は ack が通るまで許さない。
    @discardableResult
    public func fetchManifest(site: String) async throws -> PackManifest {
        let j = try await client.call("GET", "/v1/sites/\(site)/manifest")
        guard let s = j["manifest_json"] as? String, let h = j["manifest_sha256"] as? String else { throw GatewayError.badResponse(-2) }
        let m = try PackManifest.verify(manifestJSON: s, sha256: h)
        guard m.siteID == site else { throw PackManifestError.badFormat }
        qa.set(site: site) { $0.manifest = m; $0.acked = false }
        return m
    }
    /// 受け取った版をサーバに知らせる。今の版と一致した時だけ誘導してよい。違えば .conflict("stale_pack") を投げ、目録を取り直させる。
    public func ackManifest(site: String) async throws {
        guard let m = qa.get(site)?.manifest else { throw GatewayError.badResponse(-4) }
        do {
            try await client.call("POST", "/v1/sites/\(site)/manifest/ack", json: ["version": m.version, "manifest_sha256": m.sha256])
            qa.set(site: site) { $0.acked = true; $0.serverPackVersion = m.version }
        } catch GatewayError.conflict(let why) {
            qa.set(site: site) { $0.acked = false }; throw GatewayError.conflict(why)
        }
    }
    /// 目録 → 各ファイル（X-SHA256 と目録の sha256 の両方で照合）→ ack まで。
    public func fetchPackVerified(site: String) async throws -> (manifest: PackManifest, files: [String: Data]) {
        let m = try await fetchManifest(site: site); var out: [String: Data] = [:]
        for f in m.files {
            let enc = f.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))!
            let d = try await client.download("/v1/sites/\(site)/pack/\(enc)")
            try m.check(file: f.name, data: d); out[f.name] = d
        }
        try await ackManifest(site: site)
        return (m, out)
    }
    /// 誘導してよいか：今の版の目録を受け取り、サーバが一致を認め、その後に新しい版の知らせが来ていない。
    public func canGuide(site: String) -> Bool {
        guard let s = qa.get(site), let m = s.manifest, s.acked else { return false }
        return s.serverPackVersion.map { $0 == m.version } ?? true
    }
    /// 新しい版が出ていて取り直しが要るか。
    public func needsManifestRefresh(site: String) -> Bool {
        guard let s = qa.get(site) else { return true }
        guard let m = s.manifest else { return true }
        return s.serverPackVersion.map { $0 != m.version } ?? false
    }
    public func manifest(site: String) -> PackManifest? { qa.get(site)?.manifest }
    /// 返事の中の版を覚える（状態送信・割り振り・結果の返事のどれからでも）。
    public func noteVersions(site: String, _ j: [String: Any]) -> VersionNotice {
        let n = VersionNotice(packVersion: (j["pack_version"] as? NSNumber)?.intValue, assignVersion: (j["assign_version"] as? NSNumber)?.intValue)
        if let p = n.packVersion { qa.set(site: site) { $0.serverPackVersion = p; if $0.manifest?.version != p { $0.acked = false } } }
        return n
    }
    /// 状態送信（今向かっている点つき）。返事の版で新しい版を知る。
    @discardableResult
    public func sendStatus(site: String, lat: Double, lon: Double, fix: String, hacc: Double, correctionSource: String, correctionAge: Double,
                           battery: Int, point: String?) async throws -> VersionNotice {
        var b: [String: Any] = ["lat": lat, "lon": lon, "fix": fix, "hacc": hacc, "battery": battery,
                                "correction": ["source": correctionSource, "age_s": correctionAge, "ok": correctionAge < 10]]
        if let point { b["point"] = point }
        let j = try await client.call("POST", "/v1/sites/\(site)/status", json: b)
        return noteVersions(site: site, j)
    }
    /// 割り振り（点ごとの状態・再観測の条件つき）。
    public func assignmentItems(site: String) async throws -> (rover: String, items: [AssignedItem], notice: VersionNotice) {
        let j = try await client.call("GET", "/v1/sites/\(site)/assignment")
        let items = (j["items"] as? [[String: Any]] ?? []).compactMap { i -> AssignedItem? in
            guard let pid = i["pid"] as? String else { return nil }
            return AssignedItem(pid: pid, state: i["state"] as? String ?? "assigned", attempt: (i["attempt"] as? NSNumber)?.intValue ?? 0,
                                assignmentID: i["assignment_id"] as? String,
                                conditions: ResurveyConditions(json: i["conditions"] as? [String: Any]))
        }
        let n = noteVersions(site: site, j)
        let av = (j["version"] as? NSNumber)?.intValue
        qa.set(site: site) { s in
            s.conditions = Dictionary(items.compactMap { i in i.conditions.map { (i.pid, $0) } }, uniquingKeysWith: { a, _ in a })
            s.items = Dictionary(items.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }); s.assignVersion = av
        }
        return (j["rover_no"] as? String ?? "", items, n)
    }
    /// 再観測の条件（その点に付いていれば）。
    public func conditions(site: String, pid: String) -> ResurveyConditions? { qa.get(site)?.conditions[pid] }

    public enum SubmitRefusal: Error, Equatable { case notGuiding, wrongVersion, unknownPoint, notAssigned, tooEarly, tooShort }
    /// 観測に割当ID・割り振りの版・端末の仮判定を付ける（送る前に必ず通す）。割り当てられていない点なら nil。
    public func stamp(_ o: CommonObservation) -> CommonObservation? {
        guard let s = qa.get(o.siteID), let it = s.items[o.pointID], let aid = it.assignmentID else { return nil }
        var x = o; x.assignmentID = aid; x.assignVersion = s.assignVersion
        if let m = s.manifest, m.version == o.packVersion { x.packSHA256 = m.sha256 }
        if let m = s.manifest { x.deviceVerdict = QAJudge.evaluate(o.toJSON(), workClass: o.workClass, criteria: m.criteria) }
        return x
    }
    /// 共通形式の観測を貯めてから送る。今の版を受け取っていない・版が違う・再観測の条件を満たさない物は貯めない（測る前に止める）。
    public func submitResult(_ o: CommonObservation, now: Date = Date()) async throws {
        guard canGuide(site: o.siteID), let m = manifest(site: o.siteID) else { throw SubmitRefusal.notGuiding }
        guard o.packVersion == m.version else { throw SubmitRefusal.wrongVersion }
        guard m.point(o.pointID) != nil else { throw SubmitRefusal.unknownPoint }
        guard let o = stamp(o) else { throw SubmitRefusal.notAssigned }
        if let c = conditions(site: o.siteID, pid: o.pointID) {
            if !c.mayStart(at: o.effectiveStart) { throw SubmitRefusal.tooEarly }
            if let d = o.effectiveDurationS { if !c.durationOK(d) { throw SubmitRefusal.tooShort } } else if c.minDurationS != nil { throw SubmitRefusal.tooShort }
        }
        let body = try JSONSerialization.data(withJSONObject: o.toJSON())
        await queue.push(.init(path: "/v1/sites/\(o.siteID)/results", body: body, idem: "res:" + o.obsID))
    }
    /// 送って返事（合否）をそのまま受け取る（つながっている時の画面用）。返事の版も覚える。
    public func postResultNow(_ o: CommonObservation) async throws -> ResultReply {
        let j = try await client.call("POST", "/v1/sites/\(o.siteID)/results", json: (stamp(o) ?? o).toJSON())
        _ = noteVersions(site: o.siteID, j)
        return ResultReply(verdict: j["verdict"] as? String ?? "", reasons: j["reasons"] as? [String] ?? [], state: j["state"] as? String,
                           packVersion: (j["pack_version"] as? NSNumber)?.intValue, stage: j["stage"] as? String)
    }
}

/// 子機が現場ごとに覚える版の状態（Child に持たせる）。
public final class ChildQAState: @unchecked Sendable {
    public struct Site { var manifest: PackManifest?; var acked = false; var serverPackVersion: Int?; var conditions: [String: ResurveyConditions] = [:]
        var items: [String: AssignedItem] = [:]; var assignVersion: Int? }
    private let lock = NSLock()
    private var sites: [String: Site] = [:]
    public init() {}
    func get(_ s: String) -> Site? { lock.lock(); defer { lock.unlock() }; return sites[s] }
    func set(site s: String, _ f: (inout Site) -> Void) { lock.lock(); var v = sites[s] ?? Site(); f(&v); sites[s] = v; lock.unlock() }
}

/// 司令塔（iPad）が見る点の状態と子機の健康。
/// 将来サーバーが返す、点ごとの最後に合格した観測の実測値。今の API には無い。
/// 想定する項目: `last_measured.obs_id` / `n` / `e` / `h` / `h_kind` / `lat` / `lon` / `at`。
public struct MeasuredFix: Equatable, Sendable {
    public var obsID: String?
    public var n: Double?
    public var e: Double?
    public var h: Double?
    public var hKind: String?
    public var lat: Double?
    public var lon: Double?
    public var at: String?

    public init(obsID: String? = nil, n: Double? = nil, e: Double? = nil, h: Double? = nil, hKind: String? = nil,
                lat: Double? = nil, lon: Double? = nil, at: String? = nil) {
        self.obsID = obsID; self.n = n; self.e = e; self.h = h; self.hKind = hKind; self.lat = lat; self.lon = lon; self.at = at
    }

    /// 辞書でなければ nil。欠けた欄は読める物だけ。
    public static func parse(_ raw: Any?) -> MeasuredFix? {
        guard let j = raw as? [String: Any] else { return nil }
        func d(_ keys: String...) -> Double? {
            for k in keys { if let v = (j[k] as? NSNumber)?.doubleValue { return v } }
            return nil
        }
        let at = (j["at"] as? String) ?? (j["observed_at"] as? String)
        let fix = MeasuredFix(obsID: j["obs_id"] as? String, n: d("n", "N"), e: d("e", "E"), h: d("h", "H", "height"), hKind: j["h_kind"] as? String,
                              lat: d("lat"), lon: d("lon"), at: at)
        if fix.n == nil && fix.e == nil && fix.h == nil && fix.lat == nil && fix.lon == nil { return nil }
        return fix
    }
}

public struct PointStateRow: Equatable, Sendable {
    public let pid: String, state: String, rover: String?, attempt: Int, lastVerdict: String?, lastReasons: [String]
    public let lastLabel: MeasuredLabel?
    public let name: String?
    public let lastMeasured: MeasuredFix?

    public init(pid: String, state: String, rover: String?, attempt: Int, lastVerdict: String?, lastReasons: [String], lastLabel: MeasuredLabel? = nil, name: String? = nil, lastMeasured: MeasuredFix? = nil) {
        self.pid = pid
        self.state = state
        self.rover = rover
        self.attempt = attempt
        self.lastVerdict = lastVerdict
        self.lastReasons = lastReasons
        self.lastLabel = lastLabel
        self.name = name
        self.lastMeasured = lastMeasured
    }
}
public struct RoverHealthRow: Equatable, Sendable { public let rover: String, health: String }

extension Commander {
    /// 版を出す（点・作業区分・基準・設定・ファイル目録）。版が古ければ 409（取り直してから出し直す）。
    @discardableResult
    public func publishManifest(baseVersion: Int, points: [[String: Any]], criteria: [String: Any]? = nil, settings: [String: Any]? = nil,
                                files: [[String: Any]]? = nil, crsVersion: Int? = nil) async throws -> (version: Int, sha256: String) {
        var b: [String: Any] = ["base_version": baseVersion, "points": points]
        if let criteria { b["criteria"] = criteria }; if let settings { b["settings"] = settings }; if let files { b["files"] = files }
        if let crsVersion { b["crs_version"] = crsVersion }
        let j = try await client.call("POST", "/v1/sites/\(siteID!)/manifest", json: b)
        guard let v = (j["version"] as? NSNumber)?.intValue, let h = j["manifest_sha256"] as? String else { throw GatewayError.badResponse(-2) }
        notePack(PackRef(version: v, sha256: h))   // 出した版を覚える（箱166-4）
        return (v, h)
    }
    /// 目録の生の JSON。点を足す時に、前の版の点・基準・設定を落とさず送り直すために使う。
    public func loadManifestDocument() async throws -> (version: Int, sha256: String, json: [String: Any], pack: PackManifest) {
        let sid = try requireSite()
        let j = try await client.call("GET", "/v1/sites/\(sid)/manifest")
        guard let s = j["manifest_json"] as? String, let h = j["manifest_sha256"] as? String else { throw GatewayError.badResponse(-2) }
        let pack = try PackManifest.verify(manifestJSON: s, sha256: h)
        guard let raw = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] else { throw PackManifestError.badFormat }
        notePack(PackRef(version: pack.version, sha256: pack.sha256))
        return (pack.version, pack.sha256, raw, pack)
    }
    /// 座標系の設定の版。設定が無ければ 0。`crs_json` が無くても版だけ読む。
    public func fetchCRSVersion() async throws -> Int {
        let sid = try requireSite()
        let j = try await client.call("GET", "/v1/sites/\(sid)/crs")
        return (j["version"] as? NSNumber)?.intValue ?? 0
    }
    public func pointStates() async throws -> (points: [PointStateRow], rovers: [RoverHealthRow]) {
        let j = try await client.call("GET", "/v1/sites/\(siteID!)/points")
        let ps = (j["points"] as? [[String: Any]] ?? []).compactMap { p -> PointStateRow? in
            guard let pid = (p["pid"] as? String) ?? (p["point_id"] as? String) ?? (p["point_uuid"] as? String) else { return nil }
            return PointStateRow(pid: pid, state: p["state"] as? String ?? "", rover: p["rover_no"] as? String, attempt: (p["attempt"] as? NSNumber)?.intValue ?? 0,
                                 lastVerdict: p["last_verdict"] as? String, lastReasons: p["last_reasons"] as? [String] ?? [],
                                 lastLabel: MeasuredLabel.parse(p["last_label"]),
                                 name: p["name"] as? String,
                                 lastMeasured: MeasuredFix.parse(p["last_measured"]))
        }
        let rs = (j["rovers"] as? [[String: Any]] ?? []).compactMap { r -> RoverHealthRow? in
            guard let no = r["rover_no"] as? String else { return nil }; return RoverHealthRow(rover: no, health: r["health"] as? String ?? "")
        }
        return (ps, rs)
    }
}

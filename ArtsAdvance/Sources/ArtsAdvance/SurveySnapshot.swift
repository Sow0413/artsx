import Foundation
import SurveyCore

/// iPad 司令塔から iPhone へ渡す、ある時点の現場データのひとまとめ。
/// 運び方はファイル（共有シート・AirDrop）。サーバーの口は使わない。
public enum SurveySnapshotFormat {
    public static let name = "artsx-snapshot"
    public static let version = 1
    public static let fileExtension = "artsxsnap"
    public static let typeIdentifier = "jp.oshiro.survey.snapshot"
}

/// 中身1つ分の照合。件数と、正規の JSON の SHA256。
public struct SnapshotPart: Codable, Equatable, Sendable {
    public var sha256: String
    public var count: Int
    public init(sha256: String, count: Int) {
        self.sha256 = sha256.lowercased()
        self.count = count
    }
}

/// 保存済みの割り振り1行。点名と子機。
public struct SnapshotAssignmentRow: Codable, Equatable, Sendable {
    public var point: String
    public var rover: String
    public init(point: String, rover: String) {
        self.point = point
        self.rover = rover
    }
}

/// 採否の帳面と、届いた観測の受け箱。
public struct SnapshotReviews: Codable, Equatable, Sendable {
    public var ledger: ReviewLedger
    public var inbox: ObservationInbox
    public init(ledger: ReviewLedger = ReviewLedger(), inbox: ObservationInbox = ObservationInbox()) {
        self.ledger = ledger
        self.inbox = inbox
    }
    public var count: Int { ledger.records.count + inbox.items.count }
}

/// スナップショット本体。日時は `CommonObservation.isoFormatter` と同じ ISO 8601。
public struct SurveySnapshot: Codable, Equatable, Sendable {
    public var format: String
    public var version: Int
    public var siteID: String
    public var siteNo: String?
    public var crs: String
    /// 世界の座標系の現場だけ。受け取った端末が業務口に触れずに計算できるように、設定の中身を持たせる。
    public var siteCrs: SiteCrsDefinition?
    public var createdAt: String
    public var createdBy: String?
    public var assignVersion: Int?
    public var pack: PackRef?
    public var parts: [String: SnapshotPart]
    public var plan: [PlannedPoint]
    public var observations: [ObservedMark]
    public var reviews: SnapshotReviews
    /// 保存済み（saved）の割り振りだけ。下書きは入れない。
    public var assignment: [SnapshotAssignmentRow]
    public var controlPoints: [ControlPoint]
    public var corrections: CorrectionStore

    public init(
        format: String = SurveySnapshotFormat.name,
        version: Int = SurveySnapshotFormat.version,
        siteID: String,
        siteNo: String? = nil,
        crs: String,
        createdAt: String,
        createdBy: String? = nil,
        assignVersion: Int? = nil,
        pack: PackRef? = nil,
        parts: [String: SnapshotPart] = [:],
        plan: [PlannedPoint] = [],
        observations: [ObservedMark] = [],
        reviews: SnapshotReviews = SnapshotReviews(),
        assignment: [SnapshotAssignmentRow] = [],
        controlPoints: [ControlPoint] = [],
        corrections: CorrectionStore = CorrectionStore(),
        siteCrs: SiteCrsDefinition? = nil
    ) {
        self.siteCrs = siteCrs
        self.format = format
        self.version = version
        self.siteID = siteID
        self.siteNo = siteNo
        self.crs = crs
        self.createdAt = createdAt
        self.createdBy = createdBy
        self.assignVersion = assignVersion
        self.pack = pack
        self.parts = parts
        self.plan = plan
        self.observations = observations
        self.reviews = reviews
        self.assignment = assignment
        self.controlPoints = controlPoints
        self.corrections = corrections
    }

    public var createdDate: Date? { CommonObservation.isoFormatter.date(from: createdAt) }

    public var summaryText: String {
        "計画 \(plan.count) · 観測 \(observations.count) · 採否 \(reviews.ledger.records.count) · 割り振り \(assignment.count) · 基準点 \(controlPoints.count) · 補正 \(corrections.corrections.count)"
    }
}

/// 受け取り側が照らす現場と座標系。どちらも空なら、ファイルに書いてある値があることだけ見る。
public struct SnapshotExpectation: Equatable, Sendable {
    public var siteID: String?
    public var crs: String?
    public init(siteID: String? = nil, crs: String? = nil) {
        self.siteID = siteID
        self.crs = crs
    }
}

public enum SnapshotReject: Equatable, Sendable, Error {
    case unreadable
    case badFormat(String)
    case badVersion(found: Int, expected: Int)
    case missingSite
    case siteMismatch(found: String, expected: String)
    case missingCRS
    case crsMismatch(found: String, expected: String)
    case missingPart(String)
    case hashMismatch(String)

    public var reason: String {
        switch self {
        case .unreadable:
            return "スナップショットのファイルを読めません"
        case .badFormat(let found):
            return "形式が違います（\(found.isEmpty ? "なし" : found)）。受け取れるのは \(SurveySnapshotFormat.name) です"
        case .badVersion(let found, let expected):
            return "形式の版が違います（ファイル \(found)、このアプリ \(expected)）"
        case .missingSite:
            return "現場が書いてありません"
        case .siteMismatch(let found, let expected):
            return "現場が違います（ファイル \(found)、この端末 \(expected)）"
        case .missingCRS:
            return "座標系が書いてありません"
        case .crsMismatch(let found, let expected):
            return "座標系が違います（ファイル \(found)、この端末 \(expected)）"
        case .missingPart(let name):
            return "中身 \(name) の SHA256 がありません"
        case .hashMismatch(let name):
            return "中身 \(name) の SHA256 が合いません。ファイルが欠けているか書き換わっています"
        }
    }
}

public enum SnapshotOpen: Equatable, Sendable {
    case accepted(SurveySnapshot)
    case rejected(SnapshotReject)

    public var snapshot: SurveySnapshot? {
        if case .accepted(let s) = self { return s }
        return nil
    }
    public var reason: String? {
        if case .rejected(let r) = self { return r.reason }
        return nil
    }
}

/// 書き出し・読み戻し・照合。座標の計算はしない。
public enum SurveySnapshotCodec {
    public static let partNames = ["plan", "observations", "reviews", "assignment", "controlPoints", "corrections"]

    public static func make(
        siteID: String,
        siteNo: String?,
        crs: String,
        createdAt: Date,
        createdBy: String?,
        assignVersion: Int?,
        pack: PackRef?,
        plan: [PlannedPoint],
        observations: [ObservedMark],
        reviews: SnapshotReviews,
        savedAssignment: [String: String],
        pointNames: [String: String],
        controlPoints: [ControlPoint],
        corrections: CorrectionStore,
        siteCrs: SiteCrsDefinition? = nil
    ) throws -> SurveySnapshot {
        let site = siteID.trimmingCharacters(in: .whitespacesAndNewlines)
        let system = crs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !site.isEmpty else { throw SnapshotReject.missingSite }
        guard !system.isEmpty else { throw SnapshotReject.missingCRS }
        let rows = savedAssignment.keys.sorted { PointName.areInIncreasingOrder(pointNames[$0] ?? $0, pointNames[$1] ?? $1) }
            .map { SnapshotAssignmentRow(point: pointNames[$0] ?? $0, rover: savedAssignment[$0] ?? "") }
            .filter { !$0.rover.isEmpty }
        var snap = SurveySnapshot(
            siteID: site,
            siteNo: siteNo,
            crs: system,
            createdAt: CommonObservation.isoFormatter.string(from: createdAt),
            createdBy: createdBy,
            assignVersion: assignVersion,
            pack: pack,
            plan: plan,
            observations: observations,
            reviews: reviews,
            assignment: rows,
            controlPoints: controlPoints,
            corrections: corrections,
            siteCrs: siteCrs
        )
        snap.parts = try hashes(of: snap)
        return snap
    }

    public static func encode(_ snapshot: SurveySnapshot) throws -> Data {
        try encoder.encode(snapshot)
    }

    public static func decode(_ data: Data) throws -> SurveySnapshot {
        do { return try decoder.decode(SurveySnapshot.self, from: data) }
        catch { throw SnapshotReject.unreadable }
    }

    /// 形式の版・現場・crs・中身ごとの SHA256 を確かめる。合わなければ取り込まない。
    public static func open(_ data: Data, expecting: SnapshotExpectation = SnapshotExpectation()) -> SnapshotOpen {
        let snap: SurveySnapshot
        do { snap = try decode(data) }
        catch let reject as SnapshotReject { return .rejected(reject) }
        catch { return .rejected(.unreadable) }
        if let reject = verify(snap, expecting: expecting) { return .rejected(reject) }
        return .accepted(snap)
    }

    public static func verify(_ snap: SurveySnapshot, expecting: SnapshotExpectation = SnapshotExpectation()) -> SnapshotReject? {
        if snap.format != SurveySnapshotFormat.name { return .badFormat(snap.format) }
        if snap.version != SurveySnapshotFormat.version {
            return .badVersion(found: snap.version, expected: SurveySnapshotFormat.version)
        }
        let site = snap.siteID.trimmingCharacters(in: .whitespacesAndNewlines)
        if site.isEmpty { return .missingSite }
        if let expected = expecting.siteID?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty, expected != site {
            return .siteMismatch(found: site, expected: expected)
        }
        let crs = snap.crs.trimmingCharacters(in: .whitespacesAndNewlines)
        if crs.isEmpty { return .missingCRS }
        if let expected = expecting.crs?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty, expected != crs {
            return .crsMismatch(found: crs, expected: expected)
        }
        let computed: [String: SnapshotPart]
        do { computed = try hashes(of: snap) }
        catch { return .unreadable }
        for name in partNames + (snap.siteCrs == nil && snap.parts["siteCrs"] == nil ? [] : ["siteCrs"]) {
            guard let stored = snap.parts[name] else { return .missingPart(name) }
            guard let now = computed[name], stored.sha256 == now.sha256, stored.count == now.count else {
                return .hashMismatch(name)
            }
        }
        return nil
    }

    /// ファイル全体の SHA256。同じファイルの二重受け取りを見る。
    public static func fileSHA256(_ data: Data) -> String { SHA256Hex.of(data) }

    public static func hashes(of snap: SurveySnapshot) throws -> [String: SnapshotPart] {
        var parts = [
            "plan": try part(snap.plan, count: snap.plan.count),
            "observations": try part(snap.observations, count: snap.observations.count),
            "reviews": try part(snap.reviews, count: snap.reviews.count),
            "assignment": try part(snap.assignment, count: snap.assignment.count),
            "controlPoints": try part(snap.controlPoints, count: snap.controlPoints.count),
            "corrections": try part(snap.corrections, count: snap.corrections.corrections.count),
        ]
        if let siteCrs = snap.siteCrs { parts["siteCrs"] = try part(siteCrs, count: 1) }
        return parts
    }

    public static func fileName(for snap: SurveySnapshot) -> String {
        let stamp = snap.createdAt.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        let site = snap.siteID.replacingOccurrences(of: "/", with: "-")
        return "snapshot-\(site)-\(stamp).\(SurveySnapshotFormat.fileExtension)"
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(CommonObservation.isoFormatter.string(from: date))
        }
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let raw = try c.decode(String.self)
            if let date = CommonObservation.isoFormatter.date(from: raw) { return date }
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: raw) { return date }
            throw SnapshotReject.unreadable
        }
        return d
    }

    private static func part<T: Encodable>(_ value: T, count: Int) throws -> SnapshotPart {
        SnapshotPart(sha256: SHA256Hex.of(try encoder.encode(value)), count: count)
    }
}

/// 司令塔の今の値からスナップショットを作る。割り振りは保存済みだけ。
@MainActor
public enum SnapshotBuilder {
    public static func build(from store: AdvanceStore, createdBy: String? = nil) throws -> SurveySnapshot {
        let siteID = store.commander.siteID ?? store.board?.siteID ?? ""
        let crs = store.board?.crs ?? store.commander.crs ?? ""
        return try SurveySnapshotCodec.make(
            siteID: siteID,
            siteNo: store.commander.siteNo ?? store.board?.siteNo,
            crs: crs,
            createdAt: store.clock.now(),
            createdBy: createdBy ?? store.commander.client.config.deviceID,
            assignVersion: store.assignment.baseVersion ?? store.board?.assignVersion,
            pack: store.commander.pack,
            plan: store.points.plan,
            observations: store.points.observations,
            reviews: SnapshotReviews(ledger: store.review.ledger, inbox: store.review.inbox),
            savedAssignment: store.assignment.saved,
            pointNames: store.assignment.pointNames,
            controlPoints: store.controls.points,
            corrections: store.controls.corrections,
            siteCrs: WorldSiteCRS.zone(crs).flatMap(WorldCrsRegistry.find)?.definition
        )
    }
}

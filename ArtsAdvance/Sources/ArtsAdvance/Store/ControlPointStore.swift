import Foundation
import SurveyCore

/// 基準点1点の、司令塔での見え方。
public struct ControlPointRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    public var gradeText: String
    public var heightKindText: String
    public var latitude: Double
    public var longitude: Double
    public var northing: Double?
    public var easting: Double?
    /// 検証の記録があるか。
    public var hasVerification: Bool
    /// 例「水平 0.02m」。記録が無ければ「検証の記録なし」。
    public var verificationText: String
    public var correctionText: String
    public var sampleCountText: String?
    public var optimismText: String?
    public var verticalNoteText: String?
}

/// 司令塔の基準点。読み込みは `ControlPointCatalog`、検証は `BenchmarkStatistics`、補正は `CorrectionStore`。
@MainActor
public final class ControlPointStore {
    public var onChange: (() -> Void)?
    public private(set) var points: [ControlPoint] = []
    public private(set) var source: String?
    public private(set) var notice: String?
    public private(set) var corrections = CorrectionStore()
    public private(set) var samplesByPoint: [String: [BenchmarkSample]] = [:]
    public private(set) var selectedID: String?
    /// 子機の表示位置に基準点補正を掛けるか。既定は掛けない（生の位置を残す）。
    public var applyCorrectionToDisplay = false { didSet { changed() } }

    public init() {}

    public var activeCorrection: ControlCorrection? { corrections.active }

    public func replace(points: [ControlPoint], source: String? = nil, notice: String? = nil) {
        self.points = points
        self.source = source
        self.notice = notice
        if let selectedID, !points.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        changed()
    }

    @discardableResult
    public func loadJSON(_ data: Data) -> Bool {
        do {
            let loaded = try ControlPointCatalog.loadJSON(data)
            replace(points: loaded, source: "json", notice: loaded.isEmpty ? "基準点が空です" : nil)
            return true
        } catch {
            notice = "基準点の JSON を読めませんでした"
            changed()
            return false
        }
    }

    @discardableResult
    public func loadCSV(_ text: String) -> Bool {
        do {
            let loaded = try ControlPointCatalog.loadCSV(text)
            replace(points: loaded, source: "csv", notice: loaded.isEmpty ? "基準点が空です" : nil)
            return true
        } catch {
            notice = "基準点の CSV を読めませんでした"
            changed()
            return false
        }
    }

    /// 現場パックのファイル。`control-points.json` を先に、無ければ `.csv`。補正は `control-corrections.json`。
    public func loadPackFiles(_ files: [String: Data]) {
        if let data = files["control-points.json"] {
            _ = loadJSON(data)
        } else if let data = files["control-points.csv"] {
            _ = loadCSV(ControlPointCatalog.text(from: data))
        }
        if let data = files[CorrectionStore.fileName] {
            loadCorrections(data)
        }
    }

    public func loadCorrections(_ data: Data) {
        if let saved = try? JSONDecoder().decode(CorrectionStore.self, from: data) {
            corrections = saved
            changed()
        } else {
            notice = "補正のファイルを読めませんでした"
            changed()
        }
    }

    public func loadCorrections(from directory: URL) {
        corrections = CorrectionStore.load(from: directory)
        changed()
    }

    public func setCorrectionStore(_ store: CorrectionStore) {
        corrections = store
        changed()
    }

    public func setSamples(_ samples: [BenchmarkSample], for pointID: String) {
        samplesByPoint[pointID] = samples
        changed()
    }

    public func statistics(for pointID: String) -> BenchmarkStatistics? {
        guard let point = points.first(where: { $0.id == pointID }),
              let samples = samplesByPoint[pointID], !samples.isEmpty else { return nil }
        return BenchmarkStatistics.make(point: point, samples: samples)
    }

    @discardableResult
    public func select(_ id: String?) -> ControlPoint? {
        guard let id else { selectedID = nil; changed(); return nil }
        guard let point = points.first(where: { $0.id == id || $0.name == id }) else { return nil }
        selectedID = point.id
        changed()
        return point
    }

    public var selected: ControlPoint? { selectedID.flatMap { id in points.first { $0.id == id } } }

    public func rows(crs: String?, now: Date, policy: CorrectionPolicy = .provisional) -> [ControlPointRow] {
        points.map { row(for: $0, crs: crs, now: now, policy: policy) }
    }

    public func row(for point: ControlPoint, crs: String?, now: Date, policy: CorrectionPolicy = .provisional) -> ControlPointRow {
        let plane = SitePlane.project(latitude: point.latitudeDegrees, longitude: point.longitudeDegrees, crs: crs)
        let stats = statistics(for: point.id)
        let verification: String
        if let stats {
            verification = "水平 \(BenchmarkText.meters(stats.horizontalDifferenceMeters)) · \(BenchmarkText.spread(std: stats.horizontalStdMeters, percentile95: stats.horizontal95Meters))"
        } else {
            verification = "検証の記録なし"
        }
        return ControlPointRow(
            id: point.id, name: point.name, kind: point.kind,
            gradeText: point.grade?.isEmpty == false ? point.grade! : "—",
            heightKindText: heightKindText(point.heightKind),
            latitude: point.latitudeDegrees, longitude: point.longitudeDegrees,
            northing: plane?.northing, easting: plane?.easting,
            hasVerification: stats != nil, verificationText: verification,
            correctionText: correctionText(for: point, now: now, policy: policy),
            sampleCountText: stats.map { "\($0.sampleCount) 点" },
            optimismText: stats.map { BenchmarkText.horizontalOptimism($0) },
            verticalNoteText: stats.map { BenchmarkText.verticalNote($0) }
        )
    }

    public func correctionText(for point: ControlPoint, now: Date, policy: CorrectionPolicy = .provisional) -> String {
        let related = corrections.corrections.filter { $0.pointID == point.id }
        guard let latest = related.last ?? (corrections.active?.pointID == point.id ? corrections.active : nil) else {
            return "補正なし"
        }
        let age = latest.age(at: now, policy: policy)
        let active = latest.active ? "有効" : "無効"
        let stale = age.stale ? " · 古い" : ""
        return "\(active) · \(age.elapsedMinutes)分前\(stale) · \(RoverDisplayBuilder.offsetLabel(latest))"
    }

    public func activeCorrectionSummary(now: Date, policy: CorrectionPolicy = .provisional) -> String? {
        guard let active = corrections.active else { return nil }
        let age = active.age(at: now, policy: policy)
        let stale = age.stale ? "古い · " : ""
        let applied = applyCorrectionToDisplay ? "表示に掛けています" : "表示には掛けていません"
        return "\(stale)\(active.pointName) · \(RoverDisplayBuilder.offsetLabel(active)) · \(applied)"
    }

    private func heightKindText(_ kind: ControlHeightKind) -> String {
        switch kind {
        case .ellipsoidal: return "楕円体高"
        case .orthometric: return "標高"
        case .unspecified: return "高さの種類なし"
        }
    }

    private func changed() { onChange?() }
}

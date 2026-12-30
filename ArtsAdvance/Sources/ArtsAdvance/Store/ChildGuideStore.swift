import Foundation
import SurveyCore

/// 子機（iPhone）の誘導。Android の AdvanceChildModel と同じ順で業務口を呼ぶ。
/// 承認を確かめる（/v1/me）→ 現場パック（目録・ファイル・ack）→ 割り振り → 誘導・観測 → 結果の送信。
/// 画面は持たない。音は `onCue` で画面へ知らせる（振動はしない。captain 12/21）。
@MainActor
public final class ChildGuideStore {
    public enum Phase: Equatable, Sendable {
        /// まだ確かめていない
        case idle
        /// 参加を申し込んだが、司令塔の承認がまだ
        case waitingApproval
        /// 現場パックを受け取っている
        case loadingPack
        /// 誘導できる（版が一致している）
        case guiding
        /// 使えない（席が無い・鍵が止められた等）。理由つき
        case refused(String)
    }

    /// 音で知らせる出来事。
    public enum Cue: Equatable, Sendable {
        /// 新しい点が割り振られた
        case newPoint(String)
        /// 自分の点が外された（別の子機へ移った）
        case pointRemoved(String)
        /// 不合格で測り直しが要る
        case resurvey(String)
        /// FIX が切れたまま続いている（再割当の前の警告）
        case fixLostWarning
    }

    /// 1つの担当点（画面の一覧の行）。
    public struct Row: Equatable, Sendable, Identifiable {
        public let pid: String
        public let name: String
        public let state: String
        public let attempt: Int
        public let n: Double?, e: Double?, lat: Double?, lon: Double?
        public let workClass: String
        public var id: String { pid }
        public var isDone: Bool { ChildGuideStore.doneStates.contains(state) }
        public var needsResurvey: Bool { !isDone && (attempt > 0 || ChildGuideStore.resurveyStates.contains(state)) }
    }

    /// 済みとみなす状態（サーバの最終判定で合格・採用）。
    nonisolated public static let doneStates: Set<String> = ["passed", "adopted", "done", "accepted"]
    /// 測り直しの状態。
    nonisolated public static let resurveyStates: Set<String> = ["failed", "resurvey", "rejected", "needs_resurvey"]
    /// FIX 切れの警告までの秒（再割当の 60 秒の手前）。
    nonisolated public static let fixLostWarnSeconds: TimeInterval = 30

    public let child: Child
    public var onChange: (() -> Void)?
    public var onCue: ((Cue) -> Void)?

    public private(set) var phase: Phase = .idle
    public private(set) var siteID: String?
    public private(set) var siteNo: String?
    public private(set) var roverNo: String?
    public private(set) var rows: [Row] = []
    public private(set) var message: String?
    public private(set) var lastVerdict: ResultReply?
    public private(set) var busy = false
    /// いま向かっている点（人が選ぶ。選んでいなければ残りの先頭）。
    public private(set) var selectedPID: String?
    /// 世界の座標系の現場。日本の系なら nil。
    public private(set) var siteDefinition: SiteCrsDefinition?
    public private(set) var crsProblem: String?

    private var fixLostSince: Date?
    private var fixWarned = false
    private var siteGeoid: CrsGeoidGrid?
    private var heldSiteLabel: String?

    public init(child: Child) { self.child = child }

    public var manifest: PackManifest? { siteID.flatMap { child.manifest(site: $0) } }
    public var remaining: [Row] { rows.filter { !$0.isDone } }
    public var target: Row? {
        if let p = selectedPID, let r = rows.first(where: { $0.pid == p && !$0.isDone }) { return r }
        return remaining.first
    }
    public func select(_ pid: String?) { selectedPID = pid; changed() }

    /// 必要な観測秒（パックの判定基準、測り直しの条件があればそちら）。無ければ既定。
    public func requiredSeconds(for row: Row, fallback: TimeInterval = 10) -> TimeInterval {
        var s = manifest?.criteria.classes[row.workClass]?.minDurationS ?? fallback
        if let site = siteID, let c = child.conditions(site: site, pid: row.pid), let m = c.minDurationS { s = max(s, m) }
        return s
    }

    /// 承認・パック・割り振りを順に確かめる。画面を開いた時と「取り直す」で呼ぶ。
    public func refresh() async {
        guard !busy else { return }
        busy = true; changed(); defer { busy = false; changed() }
        let me: [String: Any]
        do { me = try await child.me() } catch let e as GatewayError {
            switch e {
            case .unauthorized: phase = .refused("この端末の鍵が無いか止められています")
            case .forbidden(let why): phase = .refused(why == "no_seat" ? "この端末にスタンダードの席がありません" : "今は使えません")
            default: message = "つながりません。電波の届く所で取り直してください"
            }
            return
        } catch { message = "つながりません"; return }
        guard case .child(let sid, let sno, let rno) = ModePolicy.decide(me: me, error: nil, idiom: .phone) else {
            // 現場が閉じた・外された。前の位置と座標系を残さない。
            if siteID != nil { clearSite(closed: true) } else { phase = .waitingApproval; message = nil }
            return
        }
        if siteID != sid { clearSite(closed: false) }
        siteID = sid; siteNo = sno; roverNo = rno
        if !child.canGuide(site: sid) || child.needsManifestRefresh(site: sid) {
            phase = .loadingPack; changed()
            do { _ = try await child.fetchPackVerified(site: sid) } catch GatewayError.conflict(let why) where why == "stale_pack" {
                do { _ = try await child.fetchPackVerified(site: sid) } catch { message = "現場パックを受け取れません"; return }
            } catch { message = "現場パックを受け取れません"; return }
        }
        await loadAssignment(site: sid)
        await checkSiteCRS(site: sid)
        if crsProblem != nil { phase = .loadingPack; message = crsProblem; return }
        phase = child.canGuide(site: sid) ? .guiding : .loadingPack
    }

    /// 現場パックが世界の座標系なら、サーバーの設定を取り、系の文字が同じことを確かめる。
    public func checkSiteCRS(site: String) async {
        let label = manifest?.crs
        guard WorldSiteCRS.isWorld(label) else {
            if WorldSiteCRS.isWorld(heldSiteLabel) { WorldSiteCRS.forget() }
            siteDefinition = nil; siteGeoid = nil; crsProblem = nil; heldSiteLabel = label
            return
        }
        if heldSiteLabel == label, siteDefinition != nil, WorldSiteCRS.zone(label) != nil { crsProblem = nil; return }
        do {
            let reply = try await child.fetchSiteCRS(site: site)
            guard reply.label == label, let definition = reply.definition else {
                siteDefinition = nil; siteGeoid = nil
                crsProblem = "座標系の設定が食い違っています。司令塔に現場パックの出し直しを頼んでください。"
                return
            }
            _ = try WorldSiteCRS.adopt(label: label!, definition: definition)
            siteDefinition = definition
            siteGeoid = nil
            heldSiteLabel = label
            crsProblem = nil
        } catch {
            siteDefinition = nil; siteGeoid = nil
            crsProblem = "座標系の設定を取れませんでした。電波の良い所で、現場パックを受け取り直してください。"
        }
    }

    /// 観測に、現場の座標系の北・東と高さを入れる。世界の座標系で外なら nil。
    public func place(_ o: CommonObservation, point: PackPoint?) async -> CommonObservation? {
        var x = o
        guard let lat = o.lat, let lon = o.lon else { return x }
        if let definition = siteDefinition {
            var grid = siteGeoid
            if definition.geoid != nil, grid?.height(latitude: lat, longitude: lon) == nil, let ref = definition.geoid {
                grid = await fetchGeoid(ref: ref, latitude: lat, longitude: lon)
                siteGeoid = grid
            }
            guard let site = try? SiteCrs(definition, geoid: grid),
                  let here = site.forward(latitude: lat, longitude: lon, height: o.ellH) else { return nil }
            x.n = here.north; x.e = here.east; x.h = here.height
            return x
        }
        if let zone = SiteCRS.planeZone(manifest?.crs),
           let plane = PlaneRectangular.forward(latitudeDegrees: lat, longitudeDegrees: lon, zone: zone) {
            x.n = plane.northingMeters; x.e = plane.eastingMeters
        } else {
            x.n = point?.n; x.e = point?.e
        }
        return x
    }

    public func note(_ text: String) { message = text; changed() }

    /// 現場を離れた。位置の送信に使う値と、前の現場の座標系を捨てる。
    public func clearSite(closed: Bool) {
        siteID = nil; siteNo = nil; roverNo = nil; rows = []; selectedPID = nil
        siteDefinition = nil; siteGeoid = nil; crsProblem = nil; heldSiteLabel = nil
        WorldSiteCRS.forget()
        phase = closed ? .refused("この現場は閉じられました") : .idle
        message = closed ? "この現場は閉じられました" : nil
        changed()
    }

    /// 割り振りを取り直し、前と比べて音を出す。
    public func loadAssignment(site: String) async {
        do {
            let r = try await child.assignmentItems(site: site)
            roverNo = r.rover.isEmpty ? roverNo : r.rover
            let next = r.items.map { it -> Row in
                let p = manifest?.point(it.pid)
                return Row(pid: it.pid, name: p?.name ?? it.pid, state: it.state, attempt: it.attempt,
                           n: p?.n, e: p?.e, lat: p?.lat, lon: p?.lon, workClass: p?.workClass ?? "")
            }
            for cue in Self.diff(old: rows, new: next) { onCue?(cue) }
            rows = next
            if let p = selectedPID, !rows.contains(where: { $0.pid == p }) { selectedPID = nil }
            message = nil
            let missing = r.items.contains { manifest?.point($0.pid) == nil }
            if child.needsManifestRefresh(site: site) || missing {
                // 版が上がったときと、割り振りに手元の目録に無い pid があるとき。版が同じでも取り直す。
                phase = .loadingPack; changed()
                if (try? await child.fetchPackVerified(site: site)) != nil {
                    phase = .guiding
                    let refreshed = r.items.map { it -> Row in
                        let p = manifest?.point(it.pid)
                        return Row(pid: it.pid, name: p?.name ?? it.pid, state: it.state, attempt: it.attempt,
                                   n: p?.n, e: p?.e, lat: p?.lat, lon: p?.lon, workClass: p?.workClass ?? "")
                    }
                    rows = refreshed
                }
            }
        } catch { message = "割り振りを取れません" }
    }

    /// 前の一覧と比べて、知らせる出来事を出す（初回は新しい点の音を1回だけ）。
    nonisolated public static func diff(old: [Row], new: [Row]) -> [Cue] {
        let before = Dictionary(old.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(new.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Cue] = []
        if old.isEmpty { if let first = new.first(where: { !$0.isDone }) { out.append(.newPoint(first.name)) }; return out }
        for r in new where before[r.pid] == nil && !r.isDone { out.append(.newPoint(r.name)) }
        for r in old where after[r.pid] == nil && !r.isDone { out.append(.pointRemoved(r.name)) }
        for r in new {
            guard let b = before[r.pid], !r.isDone else { continue }
            if r.attempt > b.attempt || (r.needsResurvey && !b.needsResurvey) { out.append(.resurvey(r.name)) }
        }
        return out
    }

    /// 測位が来るたびに呼ぶ。FIX が 30 秒切れたら一度だけ警告する（誘導中だけ）。
    public func noteFix(_ fix: Bool, at now: Date) {
        guard phase == .guiding else { fixLostSince = nil; fixWarned = false; return }
        if fix { fixLostSince = nil; fixWarned = false; return }
        let since = fixLostSince ?? now
        fixLostSince = since
        if !fixWarned, now.timeIntervalSince(since) >= Self.fixLostWarnSeconds { fixWarned = true; onCue?(.fixLostWarning) }
    }

    /// 観測を送る。つながっていれば合否を受け取り、圏外なら貯める（電波が戻ったら flushQueue）。
    @discardableResult
    public func submit(_ o: CommonObservation) async -> Bool {
        guard let site = siteID else { return false }
        busy = true; changed(); defer { busy = false; changed() }
        do {
            let reply = try await child.postResultNow(o)
            lastVerdict = reply
            await loadAssignment(site: site)
            // 取り直しで消えないよう、合否は割り振りを取った後に出す。
            message = reply.verdict == "pass" ? "合格です" : "不合格です（\(reply.reasons.joined(separator: "・"))）。測り直してください"
            return true
        } catch let e as GatewayError where e.isRetryable {
            do { try await child.submitResult(o); message = "圏外のため貯めました。電波が戻ったら送ります"; return true }
            catch { message = Self.refusalText(error); return false }
        } catch {
            message = Self.refusalText(error); return false
        }
    }

    /// 貯めた観測を送り出す（画面を開いた時・取り直す時に呼ぶ）。
    public func flushQueue() async -> Int { await child.queue.flush(child.client).sent }

    /// 子機の状態をサーバへ（位置・解・補正の状態と、向かっている点）。
    public func sendStatus(lat: Double, lon: Double, fix: String, hacc: Double, correctionSource: String, correctionAge: Double, battery: Int) async {
        guard let site = siteID, phase == .guiding else { return }
        _ = try? await child.sendStatus(site: site, lat: lat, lon: lon, fix: fix, hacc: hacc, correctionSource: correctionSource,
                                        correctionAge: correctionAge, battery: battery, point: target?.pid)
    }

    /// 準備中の返事のあと、聞き直すまでの時間。試験では 0 にする。
    public var geoidRetryNanoseconds: UInt64 = 1_000_000_000

    /// 現場のジオイド。一覧の広さの限りを使って取る。取れなければ nil。
    public func fetchGeoid(ref: CrsGeoidRef, latitude: Double, longitude: Double) async -> CrsGeoidGrid? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("child-crs-\(child.client.config.deviceID)", isDirectory: true)
        let client = child.client
        let library = CrsLibrary(folder: folder, retryNanoseconds: geoidRetryNanoseconds) { path, _ in
            await client.downloadReply("/v1/\(path)")
        }
        return await library.geoid(for: ref, latitude: latitude, longitude: longitude)
    }

    nonisolated static func refusalText(_ e: Error) -> String {
        switch e as? Child.SubmitRefusal {
        case .notGuiding?: return "現場パックの版が合っていません。取り直してください"
        case .wrongVersion?: return "古い版で測った観測です。取り直してから測ってください"
        case .unknownPoint?: return "現場パックに無い点です"
        case .notAssigned?: return "この点はもう自分の担当ではありません"
        case .tooEarly?: return "測り直しは少し時間をおいてからです"
        case .tooShort?: return "観測の時間が足りません"
        case nil: return "送れませんでした"
        }
    }

    private func changed() { onChange?() }
}

/// 子機が位置を送るか。参加中は送り、休憩中は送らない。
public enum ChildGuideStatus {
    public static let interval: TimeInterval = 10

    public static func shouldSend(guiding: Bool, paused: Bool, last: Date?, now: Date) -> Bool {
        guard guiding, !paused else { return false }
        return last.map { now.timeIntervalSince($0) >= interval } ?? true
    }
}

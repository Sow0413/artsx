import Foundation

/// 右「採否の列」：未決＋保留の観測。理由の規則は ReviewPolicy・ReviewLedger をそのまま使う（ここで別の規則を作らない）。
/// 採用は帳面に書いて保存してから送る。送れなかった物は「未送信」に残し（帳面の隣のファイルにも残し、開き直すと戻る）、同じ冪等キーで送り直す。
// 判断待ち: 採用を送り終えた後に却下へ決め直した時、サーバの採用を取り消す口が無い（今は帳面だけ変わる）。
// 判断待ち: 採用の base_version に何を渡すか（今は 0。業務口の changeset の版の意味を少佐・艦と合わせる）。
// 判断待ち: 司令塔向けの観測一覧の口（GET /v1/sites/<id>/observations）がまだ無い。届いた観測は receive で入れる。
@MainActor
public final class ReviewQueueStore {
    public struct Row: Equatable, Sendable, Identifiable {
        public var candidate: ReviewCandidate
        public var reasonDraft: String
        public var adoptGate: ReviewGate
        public var rejectGate: ReviewGate
        public var current: ReviewDecision?
        public var id: String { candidate.obsID }
        /// 採用ボタンを押せるか。
        public var canAdopt: Bool { adoptGate == .ok }
        public var canReject: Bool { rejectGate == .ok }
        /// 押せない時に出す文（ReviewGate.needsReason の文そのまま）。
        public var adoptHint: String? { if case .needsReason(let s) = adoptGate { return s }; return nil }
    }

    public let commander: Commander
    public let ledgerFile: URL?
    public var onChange: (() -> Void)?
    public private(set) var inbox = ObservationInbox()
    public private(set) var ledger: ReviewLedger
    public private(set) var reasons: [String: String] = [:]
    /// 帳面では採用なのに、まだ業務口に届いていない観測。
    public private(set) var unsent: [String] = []
    public private(set) var message: String?
    /// 決めた測量士（ログインで入る）。空なら決められない。
    public var surveyor: String
    public var baseVersion: Int = 0
    /// capabilities があるサーバーでは、座標簿の採用口を使う。
    public var usesBookAdopt = false

    /// 採用を送っている最中の観測（この間は決め直させない・二重に送らない。箱166-3）。
    public private(set) var sending: Set<String> = []
    /// 未送信の採用の観測そのもの（開き直すと受け箱は空なので、送り直すために中身も残す）。
    private var unsentCandidates: [String: ReviewCandidate] = [:]

    public init(commander: Commander, surveyor: String, ledgerFile: URL? = nil) {
        self.commander = commander; self.surveyor = surveyor; self.ledgerFile = ledgerFile
        let l = ledgerFile.map(ReviewLedger.load) ?? ReviewLedger()
        ledger = l
        // 未送信の採用を戻す（帳面で今も採用の物だけ）。受け箱にも戻す（送り直しは受け箱の中身で送る）。
        if let ledgerFile, let d = try? Data(contentsOf: Self.unsentFile(for: ledgerFile)),
           let saved = try? ReviewLedger.decoder.decode([ReviewCandidate].self, from: d) {
            for c in saved where l.current(c.obsID)?.decision == .adopt && unsentCandidates[c.obsID] == nil {
                unsentCandidates[c.obsID] = c; unsent.append(c.obsID); inbox.receive(c)
            }
        }
    }
    /// 未送信の採用を残すファイル（帳面の隣）。
    public static func unsentFile(for ledgerFile: URL) -> URL {
        ledgerFile.deletingPathExtension().appendingPathExtension("unsent.json")
    }
    private func saveUnsent() {
        guard let ledgerFile else { return }
        let list = unsent.compactMap { unsentCandidates[$0] }
        if let d = try? ReviewLedger.encoder.encode(list) { try? d.write(to: Self.unsentFile(for: ledgerFile), options: .atomic) }
    }
    private func markUnsent(_ c: ReviewCandidate) { if !unsent.contains(c.obsID) { unsent.append(c.obsID) }; unsentCandidates[c.obsID] = c; saveUnsent() }
    private func clearUnsent(_ obsID: String) { unsent.removeAll { $0 == obsID }; unsentCandidates[obsID] = nil; saveUnsent() }

    @discardableResult
    public func receive(_ c: ReviewCandidate) -> ObservationInbox.Outcome { let o = inbox.receive(c, pack: commander.pack); changed(); return o }
    /// 今の版と違う版で測った観測（採否の列に出さない・人が見る）。
    public var packMismatched: [ReviewCandidate] { inbox.packMismatched }

    public var rows: [Row] {
        inbox.pending(ledger).map { c in
            let r = reasons[c.obsID] ?? ""
            return Row(candidate: c, reasonDraft: r, adoptGate: ReviewPolicy.gate(c, decision: .adopt, reason: r),
                       rejectGate: ReviewPolicy.gate(c, decision: .reject, reason: r), current: ledger.current(c.obsID)?.decision)
        }
    }
    public var pendingCount: Int { inbox.pending(ledger).count }
    /// 同じ obs_id で中身が違った物（人が見る）。
    public var mismatched: [ReviewCandidate] { inbox.mismatched }

    public func setReason(_ text: String, for obsID: String) { reasons[obsID] = text; changed() }

    /// 決める。目安を満たさなければ帳面に書かず false。採用なら送る（送れなくても帳面は残す）。
    /// 帳面はファイルに保存できてから画面の帳面に入れる（保存できなければ決めない）。採用を送っている間は決め直させない（箱166-3）。
    @discardableResult
    public func decide(_ obsID: String, _ d: ReviewDecision) async -> Bool {
        guard let c = inbox.items.first(where: { $0.obsID == obsID }) else { return false }
        if sending.contains(obsID) { message = "\(c.pointName) の採用を送っています。送り終わってから決め直してください"; changed(); return false }
        // 受けた後に新しい版が出ていれば、前の版で測った観測は採用しない（箱166-4）。
        if d == .adopt, let p = commander.pack, !c.matches(p) { message = AdvanceStoreError.packMismatch(c.pointName).message; changed(); return false }
        var next = ledger
        do { try next.decide(c, d, reason: reasons[obsID], by: surveyor) }
        catch { message = advanceMessage(error); changed(); return false }
        if let ledgerFile { do { try next.save(ledgerFile) } catch { message = "帳面を保存できません"; changed(); return false } }
        ledger = next
        reasons[obsID] = nil
        if d == .adopt { markUnsent(c); await send(obsID) } else { clearUnsent(obsID); message = nil }
        changed(); return true
    }

    /// 未送信を送り直す（同じ冪等キー）。
    public func retryUnsent() async { for id in unsent { await send(id) }; changed() }

    private func send(_ obsID: String) async {
        guard !sending.contains(obsID), let c = unsentCandidates[obsID] ?? inbox.items.first(where: { $0.obsID == obsID }) else { return }
        // 送る前に決定を確かめ直す（採用でなくなっていれば送らない）。
        guard ledger.current(obsID)?.decision == .adopt else { clearUnsent(obsID); return }
        sending.insert(obsID); changed(); defer { sending.remove(obsID); changed() }
        do {
            if usesBookAdopt {
                _ = try await commander.adoptBook(pointID: c.pointUUID, obsID: c.obsID, value: nil, idem: ReviewPolicy.adoptIdemKey(obsID: c.obsID))
            } else {
                _ = try await commander.adoptReviewed(c, ledger: ledger, baseVersion: baseVersion)
            }
            clearUnsent(obsID)
            // 送った後にも確かめる（ここで採用でなければ、サーバは採用・帳面は違う＝人が見る）。
            message = ledger.current(obsID)?.decision == .adopt ? nil : "\(c.pointName) は採用を送った後に決定が変わりました（サーバでは採用です）"
        } catch { message = "\(c.pointName) の採用を送れません: \(advanceMessage(error))" }
    }
    private func changed() { onChange?() }
}

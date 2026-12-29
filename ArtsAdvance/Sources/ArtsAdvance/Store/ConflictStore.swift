import Foundation

/// 差異の一覧と、人が選んで理由を入れて解決する操作。
@MainActor
public final class ConflictStore {
    public let commander: Commander
    public var onChange: (() -> Void)?
    public private(set) var items: [SiteConflict] = []
    public private(set) var selectedID: String?
    public var reasonDraft = "" { didSet { changed() } }
    public var manualN = "" { didSet { changed() } }
    public var manualE = "" { didSet { changed() } }
    public var manualH = "" { didSet { changed() } }
    public private(set) var message: String?
    public private(set) var busy = false

    public init(commander: Commander) { self.commander = commander }

    public var selected: SiteConflict? { selectedID.flatMap { id in items.first { $0.cid == id } } }
    public var openCount: Int { items.count }

    public func refresh() async {
        do {
            items = try await commander.fetchConflicts()
            if let id = selectedID, !items.contains(where: { $0.cid == id }) { selectedID = items.first?.cid }
            if selectedID == nil { selectedID = items.first?.cid }
            message = nil
        } catch {
            message = advanceMessage(error)
        }
        changed()
    }

    public func select(_ cid: String?) {
        selectedID = cid
        reasonDraft = ""
        message = nil
        changed()
    }

    @discardableResult
    public func resolve(choice: String) async -> Bool {
        guard let item = selected else { message = "差異を選んでください"; changed(); return false }
        let reason = reasonDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { message = "解決には理由が要ります"; changed(); return false }
        var value: [String: Any]?
        if choice == "manual" {
            guard let n = Double(manualN), let e = Double(manualE) else {
                message = "手入力は N と E が要ります"
                changed()
                return false
            }
            var v: [String: Any] = ["N": n, "E": e]
            if let h = Double(manualH) { v["H"] = h }
            value = v
        }
        busy = true; changed()
        defer { busy = false; changed() }
        do {
            _ = try await commander.resolveConflict(cid: item.cid, choice: choice, reason: reason, value: value)
            reasonDraft = ""
            await refresh()
            return true
        } catch {
            message = advanceMessage(error)
            return false
        }
    }

    private func changed() { onChange?() }
}

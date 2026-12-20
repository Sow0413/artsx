import Foundation

/// 左「申請」：承認待ちの列と承認／却下。子機を外すのもここ（右の子機の詳しい所の［外す］から呼ぶ）。
/// 上限に達していたら承認を押させない。サーバの 409 はそのまま文で出す。
@MainActor
public final class RequestsStore {
    public static let maxRovers = 10
    public let commander: Commander
    public var onChange: (() -> Void)?

    public private(set) var requests: [JoinRequest] = []
    public private(set) var children = 0
    public private(set) var cap = RequestsStore.maxRovers
    /// 参加中の子機の R番号（ボードから）。
    public private(set) var usedRoverNos: Set<String> = []
    /// 申請ごとに画面で選んだ R番号（無ければ次の空き）。
    public private(set) var chosenRover: [String: String] = [:]
    public private(set) var message: String?
    public private(set) var busy = false

    public init(commander: Commander) { self.commander = commander }

    public var isFull: Bool { children >= cap }
    /// 承認ボタンを押せるか。押せない時は文を返す。
    public var approveBlockedText: String? { isFull ? AdvanceStoreError.capReached(cap).message : nil }

    /// 次の空きの R番号（R01 から）。
    public var nextFreeRoverNo: String? {
        let taken = usedRoverNos.union(chosenRover.values)
        return (1...Self.maxRovers).map { String(format: "R%02d", $0) }.first { !taken.contains($0) }
    }
    public func roverNo(for rid: String) -> String? { chosenRover[rid] ?? nextFreeRoverNo }

    /// ボードを取るたびに、参加中の R番号を渡す。
    public func update(board: BoardState) {
        usedRoverNos = Set(board.rovers.map(\.roverNo)); children = board.rovers.count; changed()
    }

    public func refresh() async {
        do { let r = try await commander.requestList(); requests = r.requests; children = r.children; cap = r.cap; message = nil }
        catch { message = advanceMessage(error) }
        chosenRover = chosenRover.filter { k, _ in requests.contains { $0.rid == k } }
        changed()
    }

    /// R番号を変える（R01〜R10・空いている物だけ）。
    public func choose(_ roverNo: String, for rid: String) throws {
        let k = PointName.key(roverNo)
        guard k.range(of: "^R(0[1-9]|10)$", options: .regularExpression) != nil else { throw AdvanceStoreError.badRoverNo(roverNo) }
        if usedRoverNos.contains(k) || chosenRover.contains(where: { $0.key != rid && $0.value == k }) { throw AdvanceStoreError.roverNoTaken(k) }
        chosenRover[rid] = k; changed()
    }

    /// 承認。成功したら R番号を返す。
    @discardableResult
    public func approve(_ rid: String) async -> String? {
        guard !busy else { return nil }   // 承認・却下の最中の二度押しは弾く（箱166-3）
        if isFull { message = approveBlockedText; changed(); return nil }
        busy = true; changed(); defer { busy = false; changed() }
        do {
            let no = try await commander.approveRequest(rid, rover: chosenRover[rid] ?? nextFreeRoverNo)
            requests.removeAll { $0.rid == rid }; chosenRover[rid] = nil
            usedRoverNos.insert(no); children += 1; message = nil
            return no
        } catch let e as GatewayError {
            message = e.message
            switch e {
            case .conflict("cap_reached"): children = max(children, cap)
            case .conflict("in_other_site"), .notFound: requests.removeAll { $0.rid == rid }   // もう承認できない申請は列から外す
            default: break
            }
            return nil
        } catch { message = advanceMessage(error); return nil }
    }

    public func deny(_ rid: String) async {
        guard !busy else { return }
        busy = true; changed(); defer { busy = false; changed() }
        do { try await commander.denyRequest(rid); requests.removeAll { $0.rid == rid }; chosenRover[rid] = nil; message = nil }
        catch { message = advanceMessage(error) }
    }

    /// 子機を外す。
    public func remove(deviceID: String, roverNo: String) async -> Bool {
        do {
            try await commander.removeMember(deviceID: deviceID)
            usedRoverNos.remove(roverNo); children = max(0, children - 1); message = nil; changed(); return true
        } catch { message = advanceMessage(error); changed(); return false }
    }

    private func changed() { onChange?() }
}

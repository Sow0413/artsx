// 右の操作。作図、承認、割り振り、採否。新点観測は観測枠。空の枠は置かない。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

struct OperationsPanel: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 8) {
            if showsSketchFirst { TowerSketchPad(store: store) }
            if showsObserveFirst { observeSlot }
            if showsDetailFirst { DetailView(store: store) }
            if !showsSketchFirst { TowerSketchPad(store: store) }
            if !showsObserveFirst { observeSlot }
            RequestsSection(store: store)
                .padding(.horizontal, 8)
            assignmentBlock
            if !showsDetailFirst { DetailView(store: store) }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-operations")
    }

    private var showsSketchFirst: Bool {
        store.sketches.isDrawing || store.sketchPadExpanded || store.sketches.tool == .symbol
    }

    private var showsObserveFirst: Bool {
        store.detail == .newPoint || store.newPointArmed
    }

    private var showsDetailFirst: Bool {
        switch store.detail {
        case .point, .conflicts, .rover: return true
        default: return false
        }
    }

    private var assignmentBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("割り振り")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CommandTowerTheme.secondary)
            CommandButton(title: "残りを均等に割る", identifier: "assign-split") { store.splitRemaining() }
            CommandButton(title: "割り振りを保存", identifier: "assign-save", isDisabled: !store.assignment.isDirty || store.assignment.saving) {
                Task { await store.saveAssignment() }
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-assignment-ops")
    }

    @ViewBuilder private var observeSlot: some View {
        let showNewPoint = store.newPointObservationEnabled
        let showPending = store.capabilities.pendingObservations && !store.book.pending.isEmpty
        if showNewPoint || showPending || store.detail == .newPoint {
            VStack(alignment: .leading, spacing: 6) {
                if showNewPoint {
                    CommandButton(title: "新点観測", identifier: "new-point-start", prominent: store.detail == .newPoint) {
                        store.startNewPointObservation()
                    }
                }
                if store.detail == .newPoint {
                    NewPointOperationView(store: store)
                }
                if showPending {
                    ForEach(store.book.pending) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pendingTitle(item))
                                .font(.caption.weight(.semibold))
                            Text(pendingLine(item))
                                .font(.caption2)
                                .foregroundStyle(CommandTowerTheme.secondary)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("book-pending-\(item.obsID)")
                    }
                }
            }
            .padding(.horizontal, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tower-ops-slot")
        }
    }

    private func pendingTitle(_ item: PendingBookObservation) -> String {
        if let rover = item.roverNo, !rover.isEmpty { return "\(item.pointName)  \(rover)" }
        return item.pointName
    }

    private func pendingLine(_ item: PendingBookObservation) -> String {
        let n = item.northing.map { String(format: "N %.3f", $0) } ?? "N —"
        let e = item.easting.map { String(format: "E %.3f", $0) } ?? "E —"
        return "\(n)  \(e)"
    }
}
#endif

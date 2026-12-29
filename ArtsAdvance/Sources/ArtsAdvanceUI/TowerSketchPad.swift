// 司令塔の作図操作。横向きは右、縦向きも右。中央下は後の主要ボタン用に空ける。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

struct TowerSketchPad: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 6) {
            padButton(store.sketchPadExpanded ? "作図を閉じる" : "作図", id: "tower-sketch-expand", on: store.sketchPadExpanded) {
                store.sketchPadExpanded.toggle()
            }
            if store.sketchPadExpanded || store.sketches.isDrawing || store.sketches.tool == .symbol {
                toolRow
                if store.sketches.isDrawing || store.sketches.selectedLineID != nil || store.sketches.selectedAreaID != nil {
                    colorRow
                    styleRow
                }
                if store.sketches.isDrawing {
                    actionRow
                    draftNote
                }
                if store.sketches.tool == .symbol {
                    symbolBlock
                }
                savedList
                measureNote
            }
            if store.capabilities.canExportDXF {
                padButton("DXFを渡す", id: "tower-dxf-export", on: false) {
                    Task { await store.exportDXF() }
                }
                if let url = store.drawings.lastDXFURL {
                    ShareLink(item: url) {
                        Text("共有シートで渡す").rtkControlChrome()
                    }
                    .accessibilityIdentifier("tower-dxf-share")
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-sketch-pad")
    }

    private var toolRow: some View {
        SketchWrap {
            padButton("線を引く", id: "tower-sketch-line", on: store.sketches.tool == .line) {
                store.sketches.startLine()
            }
            padButton("面積計算", id: "tower-sketch-area", on: store.sketches.tool == .area) {
                store.sketches.startArea()
            }
            padButton("記号", id: "tower-sketch-symbol", on: store.sketches.tool == .symbol) {
                store.sketches.startSymbol(pointID: store.points.selected)
            }
        }
    }

    private var colorRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("色").font(.caption2.weight(.semibold))
            SketchWrap {
                ForEach(TowerSketchCodes.colorCodes, id: \.self) { code in
                    padButton(TowerSketchCodes.colorLabel(code), id: "tower-sketch-color-\(code)", on: store.sketches.draftColorCode == code) {
                        store.sketches.setDraftColor(code, now: store.clock.now())
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-sketch-colors")
    }

    private var styleRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("線種").font(.caption2.weight(.semibold))
            SketchWrap {
                ForEach(TowerSketchCodes.lineStyleCodes, id: \.self) { code in
                    padButton(TowerSketchCodes.lineStyleLabel(code), id: "tower-sketch-style-\(code)", on: store.sketches.draftLineStyleCode == code) {
                        store.sketches.setDraftLineStyle(code, now: store.clock.now())
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-sketch-styles")
    }

    private var actionRow: some View {
        SketchWrap {
            padButton("1つ戻す", id: "tower-sketch-undo", on: false) { store.sketches.undo() }
            padButton("完了", id: "tower-sketch-complete", on: true) {
                _ = store.sketches.complete(now: store.clock.now())
            }
            padButton("やめる", id: "tower-sketch-cancel", on: false) { store.sketches.cancel() }
        }
    }

    @ViewBuilder private var draftNote: some View {
        Text("点 \(store.sketches.draftPointIDs.count)")
            .font(.caption2.weight(.semibold))
            .accessibilityIdentifier("tower-sketch-draft-count")
    }

    private var symbolBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(store.sketches.symbolPointID ?? "点を選ぶ")
                .font(.caption2.weight(.semibold))
                .accessibilityIdentifier("tower-sketch-symbol-point")
            SketchWrap {
                ForEach(TowerSketchCodes.symbolCodes, id: \.self) { code in
                    padButton(TowerSketchCodes.symbolLabel(code), id: "tower-sketch-symbol-\(code)", on: store.sketches.symbolPointID.flatMap { store.sketches.displaySymbol(for: $0) } == code) {
                        if let id = store.sketches.symbolPointID {
                            store.sketches.setSymbol(pointID: id, code: code, now: store.clock.now())
                        }
                    }
                }
                padButton("標準に戻す", id: "tower-sketch-symbol-reset", on: false) {
                    if let id = store.sketches.symbolPointID {
                        store.sketches.resetSymbol(pointID: id, now: store.clock.now())
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-sketch-symbols")
    }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.sketches.archive.visibleLines) { line in
                padButton("線", id: "tower-sketch-saved-line-\(line.id.uuidString)", on: store.sketches.selectedLineID == line.id) {
                    store.sketches.selectLine(line.id)
                }
            }
            ForEach(store.sketches.archive.visibleAreas) { area in
                padButton("囲み", id: "tower-sketch-saved-area-\(area.id.uuidString)", on: store.sketches.selectedAreaID == area.id) {
                    store.sketches.selectArea(area.id)
                }
            }
            if store.sketches.selectedLineID != nil || store.sketches.selectedAreaID != nil {
                padButton("削除", id: "tower-sketch-delete", on: false) {
                    store.sketches.deleteSelected(now: store.clock.now())
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tower-sketch-saved")
    }

    @ViewBuilder private var measureNote: some View {
        if let area = selectedAreaPath ?? (store.sketches.tool == .area ? store.sketchDraft : nil),
           let value = area.areaSquareMeters {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(TowerSketchGeometry.areaText(value)) ㎡")
                    .font(.caption.weight(.bold))
                    .accessibilityIdentifier("tower-sketch-area-value")
                if area.crosses {
                    Text("線が交差しています")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(CommandTowerTheme.danger)
                        .accessibilityIdentifier("tower-sketch-cross-warning")
                }
            }
        }
    }

    private var selectedAreaPath: TowerResolvedPath? {
        guard let id = store.sketches.selectedAreaID else { return nil }
        return store.sketchAreas.first { $0.id == id }
    }

    private func padButton(_ title: String, id: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).rtkControlChrome(prominent: on)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// 作図のボタンを、1列に積まず折り返して並べる。
private struct SketchWrap: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 240
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var used: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            used = max(used, x - spacing)
        }
        return CGSize(width: min(width, max(used, 0)), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
#endif

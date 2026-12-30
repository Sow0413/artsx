// 本物の地図・図面を差し込む前の仮の画。印は現場の平面直角に置き、画面いっぱいに広げる。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance
import SurveyCore

public struct MarksPreviewCanvas: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.commandPlotInsets) private var plotInsets
    @State private var mode = MapMode.map
    @State private var rtkNote = false
    @State private var fitToken = 0
    @State private var baseMap = BaseMapStyle.gsiPhoto

    public init(store: AdvanceStore) { self.store = store }

    public var body: some View {
        let _ = vm.track()
        // GeometryReader を根にすると HStack の中で幅 0 になり、試験から見えなくなる。
        ground
            .overlay {
                GeometryReader { geo in
                    let spots = Self.layout(store: store, in: geo.size, insets: plotInsets)
                    ZStack(alignment: .topLeading) {
                        mapLayer(size: geo.size, spots: spots)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .overlay(alignment: .top) { hud(size: geo.size) }
                    .overlay(alignment: .bottomLeading) { legend }
                    .overlay(alignment: .bottomTrailing) { correctionToggle }
                    .overlay(alignment: .top) { rtkNoteView }
                }
            }
            .commandHiddenNavigationBar()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("advance-map")
            .accessibilityLabel("地図")
    }

    private var ground: Color {
        switch mode {
        case .map:
            return Color(red: 0.22, green: 0.32, blue: 0.24)
        case .drawing:
            return scheme == .dark ? Color(red: 0.12, green: 0.13, blue: 0.14) : Color(red: 0.96, green: 0.96, blue: 0.94)
        }
    }

    @ViewBuilder private func mapLayer(size: CGSize, spots: [PlotSpot]) -> some View {
        #if canImport(UIKit) && canImport(MapKit)
        if mode == .map {
            CommandTowerMapCanvas(store: store, plotInsets: plotInsets, fitToken: fitToken, baseMap: baseMap, onSelect: { id in
                selectMark(id)
            }, onMapTap: { lat, lon in
                store.placeProvisionalPoint(latitude: lat, longitude: lon)
            })
            .frame(width: size.width, height: size.height)
        } else {
            backdrop(size)
            ForEach(spots) { spot in
                marker(spot).position(spot.point)
            }
        }
        #else
        backdrop(size)
        ForEach(spots) { spot in
            marker(spot).position(spot.point)
        }
        #endif
    }

    private func selectMark(_ id: String) {
        if id.hasPrefix("point-mark-") {
            let name = String(id.dropFirst("point-mark-".count))
            if store.sketches.isDrawing {
                store.sketches.addPoint(name)
                return
            }
            if store.sketches.tool == .symbol {
                store.sketches.chooseSymbolPoint(name)
                return
            }
            store.selectPoint(name)
        } else if id.hasPrefix("rover-mark-") {
            store.selectRover(String(id.dropFirst("rover-mark-".count)))
        } else if id.hasPrefix("control-mark-") {
            let name = String(id.dropFirst("control-mark-".count))
            store.selectControlPoint(store.controls.points.first { $0.name == name }?.id)
        }
    }

    private func backdrop(_ size: CGSize) -> some View {
        Canvas { ctx, canvasSize in
            let step: CGFloat = 36
            var x: CGFloat = 0
            let ink = (scheme == .dark ? Color.white : Color.black).opacity(mode == .map ? 0.06 : 0.08)
            while x <= canvasSize.width {
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: canvasSize.height))
                ctx.stroke(path, with: .color(ink), lineWidth: 1)
                x += step
            }
            var y: CGFloat = 0
            while y <= canvasSize.height {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: canvasSize.width, y: y))
                ctx.stroke(path, with: .color(ink), lineWidth: 1)
                y += step
            }
            if mode == .map {
                var road = Path()
                road.move(to: CGPoint(x: 0, y: canvasSize.height * 0.62))
                road.addLine(to: CGPoint(x: canvasSize.width, y: canvasSize.height * 0.48))
                ctx.stroke(road, with: .color(Color.white.opacity(scheme == .dark ? 0.08 : 0.35)), lineWidth: 10)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func hud(size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                GSIAttributionLabel()
                Spacer(minLength: 8)
                RTKEntryButton { rtkNote = true }
            }
            if size.width <= size.height {
                Text(store.header.titleText)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(CommandTowerTheme.ink)
                    .background(CommandTowerTheme.chip, in: Capsule())
                    .accessibilityIdentifier("tower-site-name")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    modeButton(.map)
                    modeButton(.drawing)
                    if mode == .map {
                        baseMapButton(.gsiPhoto, title: "航空写真", identifier: "map-base-photo")
                        baseMapButton(.gsiStandard, title: "標準地図", identifier: "map-base-standard")
                    }
                    Button { fitToken += 1 } label: {
                        Text("全体表示").rtkControlChrome()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("map-fit-all")
                    .accessibilityLabel("全体表示")
                    Text(statusText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(CommandTowerTheme.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(.horizontal, RTKControlMetrics.horizontalPadding)
                        .padding(.vertical, RTKControlMetrics.verticalPadding)
                        .background(CommandTowerTheme.chip, in: Capsule())
                        .accessibilityIdentifier("map-status")
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
    }

    private var statusText: String {
        let points = store.planMarks.count
        let rovers = store.roverMarks.filter { $0.northing != nil && $0.easting != nil }.count
        let controls = store.controlMarks.filter { $0.northing != nil && $0.easting != nil }.count
        if controls > 0 { return "\(points)点 · \(rovers)台 · 基準点 \(controls)" }
        return "\(points)点 · \(rovers)台"
    }

    private func modeButton(_ next: MapMode) -> some View {
        Button { mode = next } label: {
            Text(next.rawValue).rtkControlChrome(prominent: mode == next)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(next == .map ? "map-mode-map" : "map-mode-drawing")
        .accessibilityAddTraits(mode == next ? .isSelected : [])
    }

    private func baseMapButton(_ next: BaseMapStyle, title: String, identifier: String) -> some View {
        Button { baseMap = next } label: {
            Text(title).rtkControlChrome(prominent: baseMap == next)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(baseMap == next ? .isSelected : [])
    }

    @ViewBuilder private var rtkNoteView: some View {
        if rtkNote {
            Text("RTK 設定は本体の画面です（プレビュー）")
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(CommandTowerTheme.ink)
                .background(CommandTowerTheme.chip, in: Capsule())
                .padding(.top, 64)
                .onTapGesture { rtkNote = false }
                .accessibilityIdentifier("rtk-note")
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("● 済み   ◇ 残り   ▲ 基準点")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(CommandTowerTheme.ink)
            if let notice = store.projectionNotice {
                Text(notice)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(CommandTowerTheme.warn)
                    .accessibilityIdentifier("map-projection-notice")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(CommandTowerTheme.chip, in: Capsule())
        .padding(8)
        .accessibilityIdentifier("map-legend")
    }

    @ViewBuilder private var correctionToggle: some View {
        if store.controls.activeCorrection != nil {
            Button {
                store.setApplyControlCorrection(!store.controls.applyCorrectionToDisplay)
            } label: {
                Text(store.controls.applyCorrectionToDisplay ? "補正を表示中" : "補正は未適用")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(CommandTowerTheme.ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(CommandTowerTheme.chip, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(8)
            .accessibilityIdentifier("map-correction-toggle")
        }
    }

    @ViewBuilder private func marker(_ spot: PlotSpot) -> some View {
        switch spot.kind {
        case .rover(let mark):
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    Image(systemName: "location.north.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(mark.tone.color)
                        .rotationEffect(.degrees(mark.heading ?? 0))
                    Text(mark.roverNo)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(mark.solutionText)
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(CommandTowerTheme.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(CommandTowerTheme.chip, in: Capsule())
            .opacity(mark.isGray || mark.staleText != nil ? 0.7 : 1)
            .overlay {
                if mark.staleText != nil {
                    Capsule().stroke(Color.gray.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("rover-mark-\(mark.roverNo)")
            .accessibilityLabel("\(mark.roverNo) \(mark.mapCaption)")
        case .plan(let name, let shape, let colorIndex):
            Button {
                selectMark("point-mark-\(name)")
            } label: {
                HStack(spacing: 2) {
                    Text(shape.rawValue)
                        .font(.system(size: 9))
                        .foregroundStyle(RoverPalette.color(colorIndex))
                    Text(name)
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(CommandTowerTheme.ink)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(CommandTowerTheme.chip, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("point-mark-\(name)")
            .accessibilityLabel(name)
        case .control(let name):
            HStack(spacing: 2) {
                Text("▲")
                    .font(.system(size: 9, weight: .semibold))
                Text(name)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(CommandTowerTheme.ink)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(CommandTowerTheme.chip, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("control-mark-\(name)")
            .onTapGesture { store.selectControlPoint(store.controls.points.first { $0.name == name }?.id) }
        }
    }

    private enum MapMode: String { case map = "地図", drawing = "図面" }

    private struct PlotSpot: Identifiable {
        enum Kind {
            case rover(RoverMark)
            case plan(String, PlanMark.Shape, Int?)
            case control(String)
        }
        var id: String
        var point: CGPoint
        var kind: Kind
    }

    /// 計画点・子機・基準点を同じ現場の平面直角に載せ、余白を小さくして画面いっぱいに置く。
    private static func layout(store: AdvanceStore, in size: CGSize, insets: CommandPlotInsets) -> [PlotSpot] {
        struct Sample { var id: String; var northing: Double; var easting: Double; var kind: PlotSpot.Kind }
        var samples: [Sample] = []
        for mark in store.planMarks {
            guard let n = mark.northing, let e = mark.easting else { continue }
            samples.append(Sample(id: "p-\(mark.id)", northing: n, easting: e, kind: .plan(mark.name, mark.shape, mark.colorIndex)))
        }
        for rover in store.roverMarks {
            guard let n = rover.northing, let e = rover.easting else { continue }
            samples.append(Sample(id: "r-\(rover.id)", northing: n, easting: e, kind: .rover(rover)))
        }
        for control in store.controlMarks {
            guard let n = control.northing, let e = control.easting else { continue }
            samples.append(Sample(id: "c-\(control.id)", northing: n, easting: e, kind: .control(control.name)))
        }
        guard !samples.isEmpty else { return [] }
        let ns = samples.map(\.northing), es = samples.map(\.easting)
        let n0 = ns.min() ?? 0, n1 = ns.max() ?? 1, e0 = es.min() ?? 0, e1 = es.max() ?? 1
        // 印だけ HUD と凡例を避ける。背景の地図は端まで塗ってある。
        let top: CGFloat = 72
        let bottom: CGFloat = 28
        let side: CGFloat = 12
        let leading = max(side, CGFloat(insets.leading))
        let trailing = max(side, CGFloat(insets.trailing))
        let plot = CGRect(x: leading, y: top, width: max(size.width - leading - trailing, 1), height: max(size.height - top - bottom, 1))
        let spanE = max(e1 - e0, 1), spanN = max(n1 - n0, 1)
        let scale = min(plot.width / spanE, plot.height / spanN)
        let usedW = spanE * scale, usedH = spanN * scale
        let originX = plot.minX + (plot.width - usedW) / 2
        let originY = plot.minY + (plot.height - usedH) / 2
        return samples.map { sample in
            let x = originX + (sample.easting - e0) * scale
            let y = originY + usedH - (sample.northing - n0) * scale
            return PlotSpot(id: sample.id, point: CGPoint(x: x, y: y), kind: sample.kind)
        }
    }
}
#endif

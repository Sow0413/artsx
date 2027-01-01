// iPad 司令塔。横置きは左＝見る情報、中＝地図、右＝操作。中央下に主要ボタン。
#if canImport(SwiftUI)
import Foundation
import SwiftUI
import ArtsAdvance

/// 司令塔の根。縦置きは左を畳み、「見る」で同じ情報に届く。
public struct AdvanceRootView: View {
    @StateObject private var vm: AdvanceViewModel
    /// 中の地図・図面は artsx 本体の物を差し込める。無ければ印だけの仮の画。
    private let canvas: (AdvanceStore) -> AnyView
    /// 現場の画面へ戻る。本体に組み込んだときだけ出す。
    private let onLeave: (() -> Void)?
    @State private var showsViewing = false

    public init(
        store: AdvanceStore,
        canvas: @escaping (AdvanceStore) -> AnyView = { AnyView(MarksPreviewCanvas(store: $0)) },
        onLeave: (() -> Void)? = nil
    ) {
        _vm = StateObject(wrappedValue: AdvanceViewModel(store: store))
        self.canvas = canvas
        self.onLeave = onLeave
    }

    public var body: some View {
        let _ = vm.track()
        GeometryReader { geo in
            let plan = SplitColumnPlan.make(width: Double(geo.size.width), height: Double(geo.size.height))
            let landscape = geo.size.width > geo.size.height
            // 11インチ横置きは高さが足りず、採否の中身だけで画面の 72% を超える。
            // 板は中身で止め、入りきらない分だけ送る。地図と中央下のボタンは残す。
            let panelCap = min(
                geo.size.height - 66 - CGFloat(plan.bottomBarHeight),
                geo.size.height * 0.70
            )
            ZStack(alignment: .topLeading) {
                canvas(vm.store)
                    .environment(\.commandPlotInsets, CommandPlotInsets(
                        leading: plan.plotLeadingInset,
                        trailing: plan.plotTrailingInset,
                        bottom: plan.bottomBarHeight + 8
                    ))
                    .frame(width: geo.size.width, height: geo.size.height)
                HStack(alignment: .top, spacing: 0) {
                    if plan.showsSidebar {
                        floatingPanel(width: CGFloat(plan.sidebarIdeal), maxHeight: panelCap, style: .sidebar) {
                            SidebarView(store: vm.store)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("advance-sidebar")
                    } else if showsViewing {
                        floatingPanel(width: CGFloat(plan.sidebarIdeal), maxHeight: panelCap, style: .sidebar) {
                            SidebarView(store: vm.store)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("advance-sidebar")
                    }
                    Spacer(minLength: 0)
                    floatingPanel(width: CGFloat(plan.detailIdeal), maxHeight: panelCap, style: .detail) {
                        OperationsPanel(store: vm.store)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("advance-detail")
                }
                .padding(.horizontal, 8)
                .padding(.top, 58)
                .padding(.bottom, CGFloat(plan.bottomBarHeight) + 8)
                CommandMainBar(
                    store: vm.store,
                    showsViewingToggle: !plan.showsSidebar,
                    viewingOpen: showsViewing,
                    onToggleViewing: { showsViewing.toggle() },
                    onLeave: onLeave
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChangeCompat(of: landscape) { _ in
                if plan.showsSidebar { showsViewing = false }
            }
        }
        .environmentObject(vm)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .foregroundStyle(CommandTowerTheme.ink)
        .onAppear {
            // 画面試験の作図と差異は、1秒ごとの更新を止めて読み上げを落ち着かせる。
            if ProcessInfo.processInfo.arguments.contains("-commandTowerDemoStill") {
                Task { await vm.store.tick() }
            } else {
                vm.start()
            }
        }
        .onDisappear { vm.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(vm.store.board == nil ? "advance-loading" : "advance-ready")
    }

    /// 板は中身の高さで止める。`maxHeight` だけだと親の提案いっぱいに伸びて地図を隠す。
    private func floatingPanel<V: View>(width: CGFloat, maxHeight: CGFloat, style: PanelStyle, @ViewBuilder content: @escaping () -> V) -> some View {
        HuggingPanel(width: width, maxHeight: maxHeight, style: style, content: content)
    }
}

private enum PanelStyle { case sidebar, detail }

private struct PanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 中身の高さを測り、入りきらないときだけその上限で送る。ViewThatFits は使わない（控えの木が識別子を二重にする）。
private struct HuggingPanel<V: View>: View {
    let width: CGFloat
    let maxHeight: CGFloat
    let style: PanelStyle
    @ViewBuilder var content: () -> V
    init(width: CGFloat, maxHeight: CGFloat, style: PanelStyle, @ViewBuilder content: @escaping () -> V) {
        self.width = width
        self.maxHeight = maxHeight
        self.style = style
        self.content = content
    }
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let panelHeight = contentHeight > 1 ? min(contentHeight, maxHeight) : maxHeight
        ScrollView {
            content()
                .frame(width: width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: PanelHeightKey.self, value: geo.size.height)
                    }
                )
        }
        .scrollDisabled(contentHeight > 1 && contentHeight <= maxHeight + 0.5)
        .frame(width: width, height: panelHeight, alignment: .top)
        .background(shape.fill(CommandTowerTheme.panel))
        .clipShape(shape)
        .environment(\.commandReadableChrome, true)
        .foregroundStyle(CommandTowerTheme.ink)
        .onPreferenceChange(PanelHeightKey.self) { contentHeight = $0 }
    }
}
#endif

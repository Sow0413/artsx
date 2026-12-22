// iPad 司令塔の3段。横置きは3列、縦置きと狭い幅は左を畳む。
#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

/// 司令塔の根：左＝現場と子機・申請・点／中＝地図と図面／右＝詳しい所。
public struct AdvanceRootView: View {
    @StateObject private var vm: AdvanceViewModel
    /// 中の地図・図面は artsx 本体の物を差し込める。無ければ印だけの仮の画。
    private let canvas: (AdvanceStore) -> AnyView
    /// 現場の画面へ戻る。本体に組み込んだときだけ出す。
    private let onLeave: (() -> Void)?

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
            // 地図は端まで塗る。左右の板は半透明でその上に浮く。
            ZStack(alignment: .topLeading) {
                canvas(vm.store)
                    .environment(\.commandPlotInsets, CommandPlotInsets(
                        leading: plan.plotLeadingInset,
                        trailing: plan.plotTrailingInset
                    ))
                    .frame(width: geo.size.width, height: geo.size.height)
                HStack(alignment: .top, spacing: 0) {
                    if plan.showsSidebar {
                        floatingPanel(width: CGFloat(plan.sidebarIdeal), maxHeight: geo.size.height - 66, style: .sidebar) {
                            SidebarView(store: vm.store)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("advance-sidebar")
                    }
                    Spacer(minLength: 0)
                    floatingPanel(width: CGFloat(plan.detailIdeal), maxHeight: geo.size.height - 66, style: .detail) {
                        DetailView(store: vm.store)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("advance-detail")
                }
                .padding(.horizontal, 8)
                .padding(.top, 58)
                .padding(.bottom, 8)
                if let onLeave {
                    Button("現場", action: onLeave)
                        .font(.footnote.weight(.heavy))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.leading, 8)
                        .padding(.top, 8)
                        .accessibilityIdentifier("command-leave-field")
                        .accessibilityLabel("現場の画面へ戻る")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .environmentObject(vm)
        .onAppear { vm.start() }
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
        .background {
            switch style {
            case .sidebar:
                shape.fill(.ultraThinMaterial)
            case .detail:
                // 今より薄く透過し、地図が透ける。文字の読みやすさは中の板とボタン側で保つ。
                ZStack {
                    shape.fill(.ultraThinMaterial).opacity(0.32)
                    shape.fill(Color.black.opacity(0.10))
                }
            }
        }
        .clipShape(shape)
        .environment(\.commandReadableChrome, style == .detail)
        .onPreferenceChange(PanelHeightKey.self) { contentHeight = $0 }
    }
}
#endif

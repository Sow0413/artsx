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
                        floatingPanel(width: CGFloat(plan.sidebarIdeal), maxHeight: geo.size.height - 66) {
                            SidebarView(store: vm.store)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("advance-sidebar")
                    }
                    Spacer(minLength: 0)
                    floatingPanel(width: CGFloat(plan.detailIdeal), maxHeight: geo.size.height - 66) {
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

    private func floatingPanel<V: View>(width: CGFloat, maxHeight: CGFloat, @ViewBuilder content: () -> V) -> some View {
        content()
            .frame(width: width, alignment: .top)
            .frame(maxHeight: maxHeight, alignment: .top)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
#endif

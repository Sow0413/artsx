import SwiftUI
import SurveyCore
#if canImport(UIKit)
import UIKit
#endif

/// 丸い気泡。受信機の pitch / roll だけを見る。音も、合わせ方の文も出さない。
struct RoundBubbleLevel: View {
    var pitchDegrees: Double?
    var rollDegrees: Double?
    var diameter: CGFloat = MapChromeMetrics.tap

    private var tilt: Double? {
        BubbleLevel.tiltDegrees(pitchDegrees: pitchDegrees, rollDegrees: rollDegrees)
    }

    private var centered: Bool {
        BubbleLevel.isCentered(pitchDegrees: pitchDegrees, rollDegrees: rollDegrees)
    }

    var body: some View {
        bubble
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("level-bubble")
            .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        guard let tilt else { return "気泡管" }
        return String(format: "気泡管 %.1f度", tilt)
    }

    private var bubble: some View {
        let size = diameter
        let ring = size * CGFloat(BubbleLevel.centeredLimitDegrees / 5)
        let travel = max(4, (size - 18) / 2)
        let dx = offset(rollDegrees, travel: travel)
        let dy = offset(pitchDegrees, travel: travel)
        return ZStack {
            Circle()
                .fill(SurveyColor.mapGlass)
            Circle()
                .stroke(SurveyColor.mapGlassStroke, lineWidth: SurveyColor.mapStrokeWidth)
            Circle()
                .stroke(centered ? SurveyColor.green : SurveyColor.line, lineWidth: 1.5)
                .padding(6)
            Circle()
                .stroke(centered ? SurveyColor.green : SurveyColor.muted, lineWidth: 1.5)
                .frame(width: max(ring, 12), height: max(ring, 12))
            if pitchDegrees != nil, rollDegrees != nil {
                Circle()
                    .fill(centered ? SurveyColor.green : SurveyColor.blue)
                    .frame(width: 10, height: 10)
                    .offset(x: dx, y: dy)
            }
        }
        .frame(width: size, height: size)
    }

    private func offset(_ degrees: Double?, travel: CGFloat) -> CGFloat {
        guard let degrees, degrees.isFinite else { return 0 }
        let fraction = min(1, max(-1, degrees / 5))
        return CGFloat(fraction) * travel
    }
}

/// 測る画面でポール高を直す。記録の流れは止めない。
struct PoleHeightRow: View {
    var line: String
    var meters: Double
    var confirmed: Bool
    var onCommit: ((Double) -> Void)?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line)
                .font(SurveyType(12, .heavy))
                .foregroundStyle(SurveyColor.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityIdentifier("pole-height-state")
            HStack(spacing: 6) {
                Text("ポール高")
                    .font(SurveyType(12, .heavy))
                    .accessibilityIdentifier("pole-height-caption")
                TextField(confirmed ? "ポール高 m" : "ポール高を入れてください", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.decimalPad)
                    .font(SurveyType(12, .heavy))
                    .frame(minWidth: 68, maxWidth: .infinity, minHeight: 32, maxHeight: 32)
                    .focused($focused)
                    .accessibilityIdentifier("pole-height-inline")
                    .accessibilityLabel("ポール高")
                    .onSubmit(commit)
                Button(action: commit) {
                    Text("入れる")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                    .font(SurveyType(12, .heavy))
                    .accessibilityIdentifier("pole-height-apply")
                    .background(PoleApplyMarker(commit: commit))
            }
        }
        .frame(minHeight: 32)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focused {
                    Spacer()
                    Button("入れる") { commit() }
                        .accessibilityIdentifier("pole-height-apply-keyboard")
                }
            }
        }
        .onAppear { syncField() }
        .onChange(of: meters) { _, _ in syncField() }
        .onChange(of: confirmed) { _, _ in syncField() }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardDismiss.note)) { _ in
            focused = false
        }
    }

    private func syncField() {
        // 未確定の初期値 2.000 は欄に出さない。確定済みに見える。
        text = confirmed ? String(format: "%.3f", meters) : ""
    }

    private func commit() {
        // 入れると Return だけ。確定してからキーボードを閉じる。
        guard let value = Double(text) else {
            focused = false
            KeyboardDismiss.resign()
            return
        }
        onCommit?(value)
        text = String(format: "%.3f", value)
        focused = false
        KeyboardDismiss.resign()
    }
}

/// 「入れる」の範囲。操作は受けず、キーボードを閉じる判定だけに使う。
private struct PoleApplyMarker: UIViewRepresentable {
    var commit: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        KeyboardDismiss.registerApplyMarker(view, commit: commit)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        KeyboardDismiss.registerApplyMarker(uiView, commit: commit)
    }
}

/// 測設カードのポール高。未確定のときは欄を開き、確定後は一行にして押すとその場で直す。
struct StakeoutPoleHeight: View {
    var line: String
    var meters: Double
    var confirmed: Bool
    var onCommit: ((Double) -> Void)?
    @State private var editing = false

    var body: some View {
        Group {
            if confirmed && !editing {
                Text(line)
                    .font(SurveyType(15, .heavy))
                    .foregroundStyle(SurveyColor.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = true }
                    .accessibilityIdentifier("pole-height-state")
                    .accessibilityHint("ポール高を直す")
            } else {
                PoleHeightRow(
                    line: line,
                    meters: meters,
                    confirmed: confirmed,
                    onCommit: { value in
                        onCommit?(value)
                        editing = false
                    }
                )
            }
        }
        .onChange(of: confirmed) { _, next in
            if next { editing = false }
        }
    }
}

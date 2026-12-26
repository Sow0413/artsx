import SwiftUI
import SurveyCore

/// 丸い気泡。受信機の pitch / roll だけを見る。音も、合わせ方の文も出さない。
struct RoundBubbleLevel: View {
    var pitchDegrees: Double?
    var rollDegrees: Double?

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
        let size = MapChromeMetrics.tap
        let ring = size * CGFloat(BubbleLevel.centeredLimitDegrees / 5)
        let travel = (size - 18) / 2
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
    var onCommit: ((Double) -> Void)?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(line)
                .font(SurveyType(12, .heavy))
                .foregroundStyle(SurveyColor.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityIdentifier("pole-height-state")
            TextField("ポール高 m", text: $text)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.decimalPad)
                .font(SurveyType(12, .heavy))
                .frame(width: 68, height: 32)
                .focused($focused)
                .accessibilityIdentifier("pole-height-inline")
                .onSubmit(commit)
            Button("入れる", action: commit)
                .font(SurveyType(12, .heavy))
                .accessibilityIdentifier("pole-height-apply")
        }
        .frame(minHeight: 32)
        .onAppear {
            if text.isEmpty { text = String(format: "%.3f", meters) }
        }
        .onChange(of: meters) { _, value in
            text = String(format: "%.3f", value)
        }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardDismiss.note)) { _ in
            focused = false
        }
    }

    private func commit() {
        focused = false
        KeyboardDismiss.resign()
        guard let value = Double(text) else { return }
        onCommit?(value)
        text = String(format: "%.3f", value)
    }
}

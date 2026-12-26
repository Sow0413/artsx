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
        HStack(spacing: 8) {
            bubble
            if let tilt {
                Text(String(format: "%.1f°", tilt))
                    .font(SurveyType(12, .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .accessibilityIdentifier("bubble-angle")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("level-bubble")
    }

    private var bubble: some View {
        let size: CGFloat = 54
        let ring = size * CGFloat(BubbleLevel.centeredLimitDegrees / 5)
        let travel = (size - 16) / 2
        let dx = offset(rollDegrees, travel: travel)
        let dy = offset(pitchDegrees, travel: travel)
        return ZStack {
            Circle()
                .stroke(centered ? SurveyColor.green : SurveyColor.line, lineWidth: 2)
            Circle()
                .stroke(centered ? SurveyColor.green : SurveyColor.muted, lineWidth: 1.5)
                .frame(width: max(ring, 14), height: max(ring, 14))
            if pitchDegrees != nil, rollDegrees != nil {
                Circle()
                    .fill(centered ? SurveyColor.green : SurveyColor.blue)
                    .frame(width: 12, height: 12)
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

    var body: some View {
        HStack(spacing: 8) {
            Text(line)
                .font(SurveyType(13, .heavy))
                .foregroundStyle(SurveyColor.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier("pole-height-state")
            TextField("ポール高 m", text: $text)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.decimalPad)
                .frame(width: 88)
                .accessibilityIdentifier("pole-height-inline")
                .onSubmit(commit)
            Button("入れる", action: commit)
                .font(SurveyType(13, .heavy))
                .accessibilityIdentifier("pole-height-apply")
        }
        .onAppear {
            if text.isEmpty { text = String(format: "%.3f", meters) }
        }
    }

    private func commit() {
        guard let value = Double(text) else { return }
        onCommit?(value)
    }
}

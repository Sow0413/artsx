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
    @State private var fieldHandle = PoleFieldHandle()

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
                PoleMetersField(
                    text: $text,
                    placeholder: confirmed ? "ポール高 m" : "ポール高を入れてください",
                    handle: fieldHandle,
                    onEndEditing: commit
                )
                .frame(minWidth: 68, maxWidth: .infinity, minHeight: 32, maxHeight: 32)
                Button("入れる", action: commit)
                    .font(SurveyType(12, .heavy))
                    .accessibilityIdentifier("pole-height-apply")
            }
        }
        .frame(minHeight: 32)
        .onAppear { syncField() }
        .onChange(of: meters) { _, _ in syncField() }
        .onChange(of: confirmed) { _, _ in syncField() }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardDismiss.note)) { _ in
            fieldHandle.field?.resignFirstResponder()
        }
    }

    private func syncField() {
        // 未確定の初期値 2.000 は欄に出さない。確定済みに見える。
        text = confirmed ? String(format: "%.3f", meters) : ""
    }

    private func commit() {
        // 欄に見えている数字を入れる。入力の終わりでも、その数字で確定する。
        guard !fieldHandle.committing else { return }
        fieldHandle.committing = true
        defer { fieldHandle.committing = false }
        let typed = visibleMeters()
        fieldHandle.field?.resignFirstResponder()
        KeyboardDismiss.resign()
        _ = applyMeters(typed)
    }

    private func visibleMeters() -> String {
        let shown = fieldHandle.field?.text ?? ""
        if !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return shown
        }
        return text
    }

    @discardableResult
    private func applyMeters(_ raw: String) -> Bool {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized) else { return false }
        onCommit?(value)
        text = String(format: "%.3f", value)
        return true
    }
}

/// ポール高の欄。画面に出ている文字を、そのまま確定に渡す。
private final class PoleFieldHandle {
    weak var field: UITextField?
    var committing = false
}

private struct PoleMetersField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var handle: PoleFieldHandle
    var onEndEditing: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, handle: handle, onEndEditing: onEndEditing)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.borderStyle = .roundedRect
        field.keyboardType = .decimalPad
        field.placeholder = placeholder
        field.font = .systemFont(ofSize: 12, weight: .heavy)
        field.accessibilityIdentifier = "pole-height-inline"
        field.accessibilityLabel = "ポール高"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        handle.field = field
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.handle = handle
        context.coordinator.onEndEditing = onEndEditing
        handle.field = field
        field.placeholder = placeholder
        if !field.isFirstResponder, field.text != text {
            field.text = text
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        var handle: PoleFieldHandle
        var onEndEditing: () -> Void

        init(text: Binding<String>, handle: PoleFieldHandle, onEndEditing: @escaping () -> Void) {
            self.text = text
            self.handle = handle
            self.onEndEditing = onEndEditing
        }

        @objc func changed(_ field: UITextField) {
            text.wrappedValue = field.text ?? ""
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            handle.field = textField
            text.wrappedValue = textField.text ?? ""
            onEndEditing()
        }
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

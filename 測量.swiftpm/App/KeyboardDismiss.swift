import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 数字キーボードを閉じる。焦点を外し、応答者も外す。
enum KeyboardDismiss {
    static let note = Notification.Name("survey.dismissKeyboard")

    static func resign() {
        NotificationCenter.default.post(name: note, object: nil)
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    /// 「入れる」の目印。操作は受けない。範囲内のタップは、閉じる前に確定する。
    static func registerApplyMarker(_ view: UIView, commit: @escaping () -> Void) {
        #if canImport(UIKit)
        KeyboardDismissTap.shared.registerApplyMarker(view, commit: commit)
        #endif
    }
}

extension View {
    /// 小数・数字キーボードの上に「完了」を一つだけ出す。画面の根で付ける。
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完了") { KeyboardDismiss.resign() }
                    .accessibilityIdentifier("keyboard-done")
            }
        }
    }

    /// 地図やカードの余白を押したらキーボードを閉じる。欄とボタンのタップは奪わない。
    func dismissKeyboardOnOutsideTap() -> some View {
        background(KeyboardDismissInstaller())
    }
}

private struct KeyboardDismissInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async { KeyboardDismissTap.shared.install(from: view) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { KeyboardDismissTap.shared.install(from: uiView) }
    }
}

#if canImport(UIKit)
private final class KeyboardDismissTap: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismissTap()
    private weak var installedWindow: UIWindow?
    private weak var applyMarker: UIView?
    private var applyCommit: (() -> Void)?
    private var pendingApply = false

    func registerApplyMarker(_ view: UIView, commit: @escaping () -> Void) {
        applyMarker = view
        applyCommit = commit
    }

    func install(from view: UIView) {
        guard let window = view.window ?? keyWindow() else { return }
        if installedWindow === window { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        installedWindow = window
    }

    @objc private func tapped() {
        if pendingApply {
            pendingApply = false
            applyCommit?()
            return
        }
        KeyboardDismiss.resign()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        pendingApply = touchIsOnApplyMarker(touch)
        if pendingApply { return true }
        var current = touch.view
        while let view = current {
            if view is UITextField || view is UITextView || view is UIControl { return false }
            current = view.superview
        }
        return true
    }

    private func touchIsOnApplyMarker(_ touch: UITouch) -> Bool {
        guard let marker = applyMarker, let window = marker.window else { return false }
        let point = touch.location(in: window)
        let frame = marker.convert(marker.bounds, to: window)
        return frame.contains(point)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    private func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
}
#endif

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

    /// ポール高の欄に今出ている文字。入れると Return のときだけ読む。
    static func poleFieldText() -> String? {
        #if canImport(UIKit)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let text = findPoleField(in: window) { return text }
            }
        }
        return nil
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    private static func findPoleField(in view: UIView) -> String? {
        if let field = view as? UITextField, isPoleField(field) {
            return field.text
        }
        for child in view.subviews {
            if let found = findPoleField(in: child) { return found }
        }
        return nil
    }

    private static func isPoleField(_ field: UITextField) -> Bool {
        if field.accessibilityIdentifier == "pole-height-inline" { return true }
        if field.accessibilityLabel == "ポール高" { return true }
        let placeholder = field.placeholder ?? ""
        return placeholder.contains("ポール高")
    }
    #endif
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
        KeyboardDismiss.resign()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var current = touch.view
        while let view = current {
            if view is UITextField || view is UITextView || view is UIControl { return false }
            // SwiftUI の Button は UIControl ではない。ここで閉じるとシートが動き、入れるの動作が届かない。
            if view.accessibilityIdentifier == "pole-height-apply" { return false }
            if view.accessibilityTraits.contains(.button) { return false }
            current = view.superview
        }
        return true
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

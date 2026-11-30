import UIKit
import AudioToolbox

/// 記録の手応え。残せた時は成功の振動と短い音、断った時はエラーの振動。
/// 結果の文だけだと、晴天の屋外では気付かずに押し直してしまう（同じ所の点が増える）。
enum RecordCue {
    static func recorded() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AudioServicesPlaySystemSound(1104)
    }

    static func refused() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

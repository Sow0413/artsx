import AudioToolbox
import Foundation
import SurveyCore
import UIKit

extension Notification.Name {
    static let surveyConfirmObservation = Notification.Name("survey.confirmObservation")
}

/// 確定できたときだけ、振動と音を返す。実機のマナーモードは未確認。
enum ConfirmCue {
    static func play(_ feedback: ConfirmFeedback) {
        guard feedback.haptic || feedback.sound else { return }
        #if !SURVEY_PLAYGROUND
        if feedback.haptic {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
        if feedback.sound {
            AudioServicesPlaySystemSound(1104)
        }
        #else
        _ = feedback
        #endif
    }
}

/// 観測の拍子。FIX のあいだ「ピッ」、満ちたら「ポーン」と長めの振動、途中で切れたら低い音。
/// 音は消音スイッチに従い（マナーモードでは鳴らない）、振動は常に出す。実機の音色は未確認。
enum ObservationBeatCue {
    static func play(_ event: ObservationBeatEvent) {
        #if !SURVEY_PLAYGROUND
        switch event {
        case .tick:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            AudioServicesPlaySystemSound(1103)
        case .done:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AudioServicesPlaySystemSound(1114)
        case .lost:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            AudioServicesPlaySystemSound(1053)
        }
        #else
        _ = event
        #endif
    }
}

/// 鉛直から ±1° に入ったとき、一度だけ振動する。実機は未確認。
enum LevelCue {
    static func play() {
        #if !SURVEY_PLAYGROUND
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }
}

/// ARと数値の案内が切り替わったとき、振動と音を一度返す。実機のマナーモードは未確認。
enum ARHandoffCue {
    static func play() {
        #if !SURVEY_PLAYGROUND
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        AudioServicesPlaySystemSound(1104)
        #endif
    }
}

/// 水準器が ±0.1° に入ったとき、一度だけ振動する。実機は未確認。
enum CrosshairCue {
    static func play() {
        #if !SURVEY_PLAYGROUND
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
}

/// 音量ボタン。慣れたら、かつ「画面を見ずに確定」がオンのときだけ。実機は未確認。
enum VolumeConfirmWatcher {
    static func start(_ onChange: @escaping () -> Void) {
        #if !SURVEY_PLAYGROUND && canImport(AVFoundation)
        VolumeBox.shared.start(onChange)
        #else
        _ = onChange
        #endif
    }

    static func stop() {
        #if !SURVEY_PLAYGROUND && canImport(AVFoundation)
        VolumeBox.shared.stop()
        #endif
    }
}

#if !SURVEY_PLAYGROUND && canImport(AVFoundation)
import AVFoundation

private final class VolumeBox: NSObject {
    static let shared = VolumeBox()
    private var onChange: () -> Void = {}
    private var last: Float = -1
    private var watching = false

    func start(_ onChange: @escaping () -> Void) {
        self.onChange = onChange
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)
        last = session.outputVolume
        guard !watching else { return }
        session.addObserver(self, forKeyPath: "outputVolume", options: [.new], context: nil)
        watching = true
    }

    func stop() {
        guard watching else { return }
        AVAudioSession.sharedInstance().removeObserver(self, forKeyPath: "outputVolume")
        watching = false
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard keyPath == "outputVolume" else { return }
        let value = AVAudioSession.sharedInstance().outputVolume
        guard abs(value - last) > 0.001 else { return }
        last = value
        let cue = onChange
        DispatchQueue.main.async(execute: cue)
    }
}
#endif

import Foundation
import SurveyCore

/// 受信機との通信記録。置き場は端末の Application Support。
enum ReceiverCommLog {
    static let shared: CommLog = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return CommLog(directory: base.appendingPathComponent("commlog", isDirectory: true))
    }()
}

import Foundation
import SurveyCore
#if canImport(ArtsAdvance) && !SURVEY_PLAYGROUND
import ArtsAdvance
#if canImport(Network)
import Network
#endif
#if canImport(UIKit)
import UIKit
#endif

/// 子機の誘導画面を閉じていても、貯めた観測を送り、参加中なら司令塔へ状態を出す。
/// アプリを開いた時、前面に戻った時、電波が戻った時に送り直す。
@MainActor
final class ChildQueueWatcher: ObservableObject {
    let guide: ChildGuideModel
    private weak var field: FieldModel?
    private var timer: Timer?
    /// 誘導画面が開いているあいだは、画面側が測位を渡す。二重に数えない。
    var guideVisible = false
    #if canImport(Network)
    private var pathMonitor: NWPathMonitor?
    #endif
    private var pathWasDown = false

    init(account: ArtsAccount, field: FieldModel) {
        self.field = field
        guide = ChildGuideModel(account: account, field: field)
    }

    var joined: Bool {
        UserDefaults.standard.bool(forKey: ChildGuideModel.joinedKey)
    }

    func start() {
        guard joined else { return }
        guide.start()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.kick(reason: "定期") }
        }
        startPathMonitor()
        Task { await kick(reason: "起動") }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        guide.stop()
        #if canImport(Network)
        pathMonitor?.cancel()
        pathMonitor = nil
        #endif
    }

    func becameActive() {
        guard joined else { return }
        if timer == nil { start() }
        Task { await kick(reason: "前面") }
    }

    /// 測位が来るたびに、誘導画面が閉じていても状態を送る。休憩中は送らない。
    func feed(_ position: GeodeticPosition?, paused: Bool, now: Date = Date()) {
        guard joined, !guideVisible else { return }
        guide.feed(position, paused: paused, now: now)
    }

    private func kick(reason: String) async {
        guard joined else { return }
        await guide.tick()
    }

    private func startPathMonitor() {
        #if canImport(Network)
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                if path.status == .satisfied {
                    if self.pathWasDown { await self.kick(reason: "電波") }
                    self.pathWasDown = false
                } else {
                    self.pathWasDown = true
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "arts.child.path"))
        pathMonitor = monitor
        #endif
    }
}
#endif

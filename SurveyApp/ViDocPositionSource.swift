import Foundation
import SurveyCore
#if canImport(CoreBluetooth)
import CoreBluetooth
#endif

// 外部 RTK 受信機の位置源。口と手順は ReceiverProfile で切り替える。既定は ViDoc(viGram)。
// ViDoc はiPhone / iPad の BLE で直結し、標準 NMEA を読む。
//
// 相互運用の鍵（2026-11-22 に社内で解読。Pix4Dcatch の複製ではなく、自社機材の相互運用）:
//   Service 0xFFF0
//     0xFFF1  Notify  … ViDoc の出力。待機中は <STX>df Ver_0.0.4、開始後は NMEA。
//     0xFFF2  Write   … 入力。開始コマンドと、RTK 補正(RTCM3)を流す口。
//   接続のたび FFF2 へ start\r\n、ready のあと <STX>nmea<ETX>。
//   fw 3.0 は続けて cmd 22 を 10 バイトまとめて 1 回書く。応答が無ければ従来の 4 バイト測距。
//   NTRIP(ドコモ d-gnss.jp)の RTCM3 を FFF2 に流すと quality が 2(DGPS)→4(RTK Fix) に上がる。
//
// PositionSource に準拠するので、iPhone / CLAS と同じ読み方で画面に入る（README の設計どおり）。
// 補正(RTCM)の供給は NTRIPClient が受け持ち、injectRTCM(_:) でこの口に流し込む。
// 文の解釈は SurveyCore の NMEAParser。実機（iPhone/iPad の BLE 接続・NMEA 受信・RTK Fix）は未確認。

#if canImport(CoreBluetooth)
public final class ViDocPositionSource: NSObject, PositionSource, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    public let receiver: ReceiverKind = .rtk
    public private(set) var stage: PositionStage = .iphone   // Fix/Float 到達で .rtk に上げる
    public var onFirmware: ((String) -> Void)?
    public var onTilt: ((Double) -> Void)?
    public var onAttitude: ((Double, Double) -> Void)?
    public var onLaserMeters: ((Double) -> Void)?
    public var onLaserFailed: (() -> Void)?
    public var onLaserLamp: ((ViDocCommandPlan.Lamp) -> Void)?
    public var onLaserNeedAim: (() -> Void)?
    public var onRawStatus: ((String) -> Void)?
    public var onRawFinished: ((Bool) -> Void)?
    public let readings: AsyncStream<PositionReading>
    private let continuation: AsyncStream<PositionReading>.Continuation

    // 機種ごとの口と手順。既定は ViDoc。
    private var model = ReceiverCatalog.viDoc
    private var profile: ReceiverProfile { model.profile }
    /// サーバーか同梱のプロファイル。接続の口、開始の手順、補正の送り方、書いてよい命令はここから取る。
    private var driver: ReceiverDriver?
    private var serviceUUID: CBUUID? = CBUUID(string: "FFF0")
    private var notifyUUID: CBUUID? = CBUUID(string: "FFF1")
    private var writeUUID: CBUUID? = CBUUID(string: "FFF2")
    // 口を探す機種（その他）だけが使う。
    private var nearby: [UUID: CBPeripheral] = [:]
    private var nearbyList: [NearbyReceiver] = []
    private var chosenID: UUID?
    private var finder = NMEAPortFinder()
    private var searchBegan: TimeInterval?
    private var candidates: [CBCharacteristic] = []
    /// 近くの機器の一覧。口を探す機種のときだけ届く。
    public var onNearby: (([NearbyReceiver]) -> Void)?
    /// 補正を書ける口が見つかったか。切れたら nil。
    public var onCorrectionPort: ((Bool?) -> Void)?
    /// 応答つきでしか書けない機種で、前の書き込みの返事を待っている。
    private var awaitingWrite = false
    private var notifyChar: CBCharacteristic?
    private var boot = ViDocBoot()
    private var bootGeneration = 0
    private var outbound = ViDocOutbound()
    private var rtcmSchedule = RTCMWriteSchedule()
    private var rtcmDrainScheduled = false
    private var recovery = ViDocRecovery()
    private var peripheralID: UUID?
    private var notifyWatch: DispatchSourceTimer?
    private var bootTimer: DispatchSourceTimer?
    private var pendingDrop: String?

    private let queue = DispatchQueue(label: "arts.vidoc.ble")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var stream = ViDocStreamParser()
    private var plan = ViDocCommandPlan()
    /// 回線へ書いた点灯・消灯。手順を作り直しても残す。
    private var laserWatch = LaserWatch()
    private var sawDeviceAngle = false
    private var publishedLamp: ViDocCommandPlan.Lamp = .off
    private var ppkBase: URL?
    private var rawSession: RawCaptureSession?
    private var rawTimeout: DispatchWorkItem?
    private var rawBase: URL?
    private var nmea = NMEAParser()
    private var running = false
    /// R10 だけが使う。命令は書かず、機器情報を読んでから通知を始める。
    private var r10Stream = R10Stream()
    private var r10Tilt = R10TiltWatch()
    private var identityGate: R10IdentityGate?
    private var identityReady = false
    private var makerChar: CBCharacteristic?
    private var modelChar: CBCharacteristic?
    private var r10Gap = R10ReconnectGap()
    private var refusedR10: Set<UUID> = []
    private var reconnectWork: DispatchWorkItem?
    private var identityTimeout: DispatchWorkItem?
    private var r10Notified = false
    private var isR10: Bool { profile.isR10 }

    // 補正の出どころ（NTRIPClient が設定。帳票の「補正元」に出す）
    public var correctionSource: String?
    // 最新の GGA 文（NTRIP へ概略位置として送るのに使う）
    public private(set) var lastGGA: String?
    /// 画面向けの接続段階。Bluetooth のキューからメインへ渡す。
    public var onLink: ((String) -> Void)?
    private var deviceName = ""
    // 最後に RTCM を流した時刻（文に補正遅れが無いときの算出に使う）
    private var lastRTCMAt: Date?

    public override init() {
        let pair = AsyncStream<PositionReading>.makeStream()
        self.readings = pair.stream
        self.continuation = pair.continuation
        super.init()
    }

    /// 機種を替える。前の機種の接続と手順の途中経過は残さない。
    public func use(_ next: ReceiverModel) {
        queue.async {
            guard next != self.model, next.profile.connectable else { return }
            if let peripheral = self.peripheral { self.central?.cancelPeripheralConnection(peripheral) }
            self.abandonRawCapture()
            self.model = next
            self.chosenID = nil
            self.clearNearby()
            self.peripheral = nil
            self.peripheralID = nil
            self.pendingDrop = nil
            self.deviceName = ""
            self.lastGGA = nil
            self.lastRTCMAt = nil
            self.nmea = NMEAParser(strict: next.profile.handshake == .streaming)
            self.recovery = ViDocRecovery()
            self.identityReady = false
            self.identityGate = nil
            self.r10Notified = false
            self.recovery.health.receiverName = next.name
            self.outbound = ViDocOutbound()
            self.resetLink()
        }
    }

    /// つなぐ前にだけ読む。接続の途中でサーバーの版が替わっても、手順は変えない。
    private func loadDriver() {
        driver = profile.handshake == .viDoc ? ReceiverDriverLibrary.shared.driver(for: profile.id) : nil
        boot = driver.map { ViDocBoot(script: $0.boot) } ?? ViDocBoot()
        rtcmSchedule = driver.map { RTCMWriteSchedule(intervalMs: $0.chunkIntervalMs) } ?? RTCMWriteSchedule()
        let gatt = driver?.gatt ?? profile.gatt
        serviceUUID = gatt.map { CBUUID(string: $0.service) }
        notifyUUID = gatt.map { CBUUID(string: $0.notify) }
        writeUUID = gatt.map { CBUUID(string: $0.write) }
    }

    /// 機器固有の命令は、プロファイルで確認できているものだけを並べる。
    private func enqueue(_ frames: [Data]) {
        for frame in frames where driver?.permits(frame) == true { outbound.enqueueCommand(frame) }
    }

    /// 次の接続を最初の手順から始められる状態に戻す。
    private func resetLink() {
        loadDriver()
        plan = ViDocCommandPlan()
        stream = ViDocStreamParser()
        r10Stream = R10Stream { [weak self] status in
            self?.r10Tilt.heard(status, at: ProcessInfo.processInfo.systemUptime)
        }
        identityGate = nil
        identityReady = !isR10
        makerChar = nil
        modelChar = nil
        r10Notified = false
        identityTimeout?.cancel()
        identityTimeout = nil
        sawDeviceAngle = false
        awaitingWrite = false
        // 手順は作り直すが、消灯の命令を書いていないなら画面を消灯にしない。
        let shown = laserWatch.shownLamp(plan: plan.lamp)
        publishedLamp = shown
        onLaserLamp?(shown)
        bootGeneration += 1
        writeChar = nil
        notifyChar = nil
        guard profile.searchesPort else { return }
        serviceUUID = nil
        notifyUUID = nil
        writeUUID = nil
        finder = NMEAPortFinder()
        searchBegan = nil
        candidates = []
        onCorrectionPort?(nil)
    }

    // MARK: 口を探す機種

    /// 一覧から選んだ機器につなぐ。
    public func choose(_ id: UUID) {
        queue.async {
            guard self.running, self.profile.searchesPort, self.peripheral == nil,
                  let target = self.nearby[id] else { return }
            self.chosenID = id
            self.connect(target, name: self.nearbyList.first { $0.id == id }?.name ?? "")
        }
    }

    private func clearNearby() {
        nearby = [:]
        nearbyList = []
        onNearby?([])
    }

    private func noteNearby(_ found: CBPeripheral, name: String) {
        guard !name.isEmpty, nearby[found.identifier] == nil else { return }
        nearby[found.identifier] = found
        nearbyList.append(NearbyReceiver(id: found.identifier, name: name))
        nearbyList.sort { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
        onNearby?(nearbyList)
    }

    /// 正しい NMEA が届いた口に決め、ほかの口の受信を止める。
    private func settle(on port: CBCharacteristic) {
        notifyChar = port
        notifyUUID = port.uuid
        serviceUUID = port.service?.uuid
        for other in candidates where other !== port { peripheral?.setNotifyValue(false, for: other) }
        candidates = []
        if let service = port.service,
           let known = NMEAPortFinder.correctionCharacteristic(service: service.uuid.uuidString) {
            writeUUID = CBUUID(string: known)
            writeChar = service.characteristics?.first {
                $0.uuid == writeUUID && !$0.properties.isDisjoint(with: [.write, .writeWithoutResponse])
            }
        }
        onCorrectionPort?(writeChar != nil)
        recovery.linkUp(at: Date().timeIntervalSinceReferenceDate)
        reportState("接続しました（\(deviceName)）")
        ReceiverCommLog.shared.log(.link, "接続 \(deviceName)")
        drainRTCM()
    }

    /// NMEA が届かない機器をあきらめ、選び直せる状態に戻す。
    private func giveUpSearch() {
        let old = peripheral
        forgetChoice()
        if let old { central?.cancelPeripheralConnection(old) }
        startScan(saying: "この機器（\(deviceName)）から NMEA が届きません。選び直してください")
    }

    /// 次につなぐときは、また一覧から選ぶ。
    private func forgetChoice() {
        peripheral = nil
        peripheralID = nil
        chosenID = nil
        pendingDrop = nil
        notifyWatch?.cancel(); notifyWatch = nil
        recovery = ViDocRecovery()
        recovery.health.receiverName = model.name
        resetLink()
    }

    // MARK: PositionSource
    public func start() {
        queue.async {
            self.running = true
            if self.peripheral == nil, !self.profile.searchesPort { self.loadDriver() }
            if self.central == nil {
                self.central = CBCentralManager(delegate: self, queue: self.queue)
            } else if self.central?.state == .poweredOn {
                self.startScan()
            }
        }
    }

    public func stop() {
        queue.async {
            self.running = false
            self.central?.stopScan()
            self.notifyWatch?.cancel(); self.notifyWatch = nil
            self.sendLaserOffIfLit()
            if let p = self.peripheral { self.central?.cancelPeripheralConnection(p) }
            if self.profile.searchesPort { self.forgetChoice() }
            self.stage = .iphone
            self.continuation.yield(PositionReading(position: nil, availability: .waiting))
        }
    }

    /// NTRIPClient から RTCM3 を注入する。180 バイト以下に切り、12 ms 以上あけて FFF2 へ書く。
    public func injectRTCM(_ data: Data) {
        queue.async {
            guard self.profile.sendsCorrections else { return }
            // 書ける口の無い機器の分はためない。つながったときに古い補正を送らない。
            if self.profile.searchesPort, self.writeChar == nil { return }
            // R10 は機器情報で確かめるまで補正も送らない。
            if self.isR10, !self.identityReady { return }
            self.outbound.corrections.append(data, at: Date().timeIntervalSinceReferenceDate)
            self.drainRTCM()
        }
    }

    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        queue.async { self.drainRTCM() }
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == writeUUID else { return }
        awaitingWrite = false
        drainRTCM()
    }

    private func drainRTCM() {
        guard let peripheral, let writeChar else { return }
        if isR10, !identityReady { return }
        let type: CBCharacteristicWriteType =
            writeChar.properties.contains(.writeWithoutResponse) || !writeChar.properties.contains(.write)
            ? .withoutResponse : .withResponse
        let room = peripheral.maximumWriteValueLength(for: type)
        let size = driver?.chunkSize(maximumWriteLength: room) ?? ViDocLink.chunkSize(maximumWriteLength: room)
        let now = Date().timeIntervalSinceReferenceDate
        let ready = type == .withResponse ? !awaitingWrite : peripheral.canSendWriteWithoutResponse
        guard rtcmSchedule.allows(at: now, transportReady: ready) else {
            if !ready { return }
            scheduleRTCMDrain(after: max(0, rtcmSchedule.nextAllowed - now))
            return
        }
        let writingCommand = !isR10 && !outbound.commands.isEmpty
        let chunk = isR10
            ? outbound.nextR10Write(maximumChunkBytes: size)
            : outbound.nextWrite(maximumChunkBytes: size)
        guard let chunk else { return }
        awaitingWrite = type == .withResponse
        if writingCommand { laserWatch.noteWritten(chunk) }
        peripheral.writeValue(chunk, for: writeChar, type: type)
        rtcmSchedule = rtcmSchedule.advanced(afterSendingAt: now)
        if !writingCommand { lastRTCMAt = Date() }
        scheduleRTCMDrain(after: Double(rtcmSchedule.intervalMs) / 1_000)
    }

    private func scheduleRTCMDrain(after seconds: TimeInterval) {
        guard !rtcmDrainScheduled else { return }
        rtcmDrainScheduled = true
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.rtcmDrainScheduled = false
            self.drainRTCM()
        }
    }

    private func startScan(saying line: String = "探索中") {
        // 広告の Service Data は FFE1 で、GATT の FFF0 は UUID 一覧に出ないことがある。
        // サービス指定のスキャンだと FFE1 だけの機体を見落とすので、前面では全件を見てから判定する。
        if profile.searchesPort { clearNearby() }
        reportState(profile.searchesPort && line == "探索中" && chosenID == nil ? "機器を選んでください" : line)
        central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    // MARK: CBCentralManagerDelegate
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if running { startScan() }
        case .unauthorized:
            reportState("Bluetooth が許可されていません")
            continuation.yield(PositionReading(position: nil, availability: .denied))
        case .poweredOff:
            reportState("Bluetooth がオフです")
            continuation.yield(PositionReading(position: nil, availability: .unavailable))
        case .unsupported:
            reportState("この端末では Bluetooth を使えません")
            continuation.yield(PositionReading(position: nil, availability: .unavailable))
        default:
            reportState("Bluetooth を準備しています")
            continuation.yield(PositionReading(position: nil, availability: .unavailable))
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString) ?? []
        let overflow = (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString) ?? []
        let serviceData = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?.keys.map(\.uuidString) ?? []
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        if !isR10, ViDocDiscovery.companyID(manufacturer) == ViDocDiscovery.r10CompanyID { return }
        if refusedR10.contains(peripheral.identifier) { return }
        if profile.searchesPort {
            noteNearby(peripheral, name: name)
            if self.peripheral == nil, peripheral.identifier == chosenID { connect(peripheral, name: name) }
            return
        }
        guard profile.matches(
            localName: name,
            serviceUUIDs: services,
            overflowServiceUUIDs: overflow,
            serviceDataUUIDs: serviceData,
            manufacturerData: manufacturer
        ) else { return }
        if let wanted = peripheralID, peripheral.identifier != wanted { return }
        if isR10, let saved = UserDefaults.standard.string(forKey: Self.r10PeripheralKey),
           peripheral.identifier.uuidString != saved { return }
        connect(peripheral, name: name)
    }

    private func connect(_ target: CBPeripheral, name: String) {
        central?.stopScan()
        deviceName = name.isEmpty ? model.name : name
        reportState(profile.searchesPort ? "つないでいます（\(deviceName)）" : "\(model.name) を見つけました（\(deviceName)）")
        peripheral = target
        target.delegate = self
        central?.connect(target, options: nil)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        let name = peripheral.name ?? deviceName
        deviceName = name.isEmpty ? deviceName : name
        peripheralID = peripheral.identifier
        recovery.remember(peripheral.identifier.uuidString)
        if isR10 { UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.r10PeripheralKey) }
        recovery.watch(at: Date().timeIntervalSinceReferenceDate)
        armNotifyWatch()
        if profile.searchesPort {
            searchBegan = Date().timeIntervalSinceReferenceDate
            reportState("出力を調べています（\(deviceName)）")
        } else {
            reportState("接続しました（\(deviceName)）")
            ReceiverCommLog.shared.log(.link, "接続 \(deviceName)")
        }
        if isR10 {
            peripheral.discoverServices([serviceUUID, CBUUID(string: "180A")].compactMap { $0 })
        } else {
            peripheral.discoverServices(serviceUUID.map { [$0] })
        }
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard running, peripheral === self.peripheral else { return }
        self.peripheral = nil
        if recovery.health.reconnecting {
            startScan()
        } else {
            finishRecovery("接続できません")
        }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        abandonRawCapture()
        writeChar = nil
        notifyChar = nil
        if isR10 { r10Gap.closed(at: Date().timeIntervalSinceReferenceDate, notified: r10Notified) }
        identityReady = !isR10
        identityGate = nil
        stage = .iphone
        continuation.yield(PositionReading(position: nil, availability: .waiting))
        guard running else {
            resetLink()
            return
        }
        if let reason = pendingDrop {
            pendingDrop = nil
            finishRecovery(reason)
            return
        }
        if recovery.health.reconnecting {
            self.peripheral = nil
            startScan()
            return
        }
        finishRecovery("切断")
    }

    // MARK: CBPeripheralDelegate
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        if profile.searchesPort {
            for s in peripheral.services ?? [] where !NMEAPortFinder.isStandardService(s.uuid.uuidString) {
                peripheral.discoverCharacteristics(nil, for: s)
            }
            return
        }
        for s in peripheral.services ?? [] where s.uuid == serviceUUID {
            peripheral.discoverCharacteristics([notifyUUID, writeUUID].compactMap { $0 }, for: s)
        }
        if isR10 {
            for s in peripheral.services ?? [] where s.uuid == CBUUID(string: "180A") {
                peripheral.discoverCharacteristics([CBUUID(string: "2A29"), CBUUID(string: "2A24")], for: s)
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if profile.searchesPort {
            guard notifyChar == nil else { return }
            for c in service.characteristics ?? [] where !c.properties.isDisjoint(with: [.notify, .indicate]) {
                candidates.append(c)
                peripheral.setNotifyValue(true, for: c)
            }
            return
        }
        var notify: CBCharacteristic?
        for c in service.characteristics ?? [] {
            if c.uuid == notifyUUID { notify = c }
            if c.uuid == writeUUID { writeChar = c }
        }
        if service.uuid == CBUUID(string: "180A") {
            for c in service.characteristics ?? [] {
                if c.uuid == CBUUID(string: "2A29") { makerChar = c }
                if c.uuid == CBUUID(string: "2A24") { modelChar = c }
            }
            startIdentityIfReady()
            return
        }
        notifyChar = notify
        if isR10 {
            startIdentityIfReady()
            return
        }
        if let notify {
            peripheral.setNotifyValue(true, for: notify)
        }
        beginBoot()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == notifyUUID, error == nil else { return }
        notifyChar = characteristic
        if isR10 { r10Notified = true }
        beginBoot()
    }

    /// 再接続のたびに `start\r\n` を書き、`ready` のあと `nmea`。待機文が続くときは start を送り直す。BLE は切らない。
    /// 流しっぱなしの機種には何も書かない。
    private func beginBoot() {
        if profile.handshake == .streaming {
            guard notifyChar?.isNotifying == true, writeChar != nil else { return }
            if isR10, !identityReady { return }
            recovery.linkUp(at: Date().timeIntervalSinceReferenceDate)
            if isR10 { r10Tilt.linked(at: ProcessInfo.processInfo.systemUptime) }
            reportState("接続しました（\(deviceName)）")
            ReceiverCommLog.shared.log(.link, "接続 \(deviceName)")
            drainRTCM()
            return
        }
        guard case .needStart = boot.phase else { return }
        guard let notify = notifyChar, notify.isNotifying, writeChar != nil else { return }
        let now = Date().timeIntervalSinceReferenceDate
        recovery.linkUp(at: now)
        reportState("接続しました（\(deviceName)）")
        ReceiverCommLog.shared.log(.link, "接続 \(deviceName)")
        enqueueBoot(boot.onConnect(at: now))
        resumePendingRestore()
        bootGeneration += 1
        armBootTick()
    }

    private func armBootTick() {
        bootTimer?.cancel()
        let generation = bootGeneration
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            guard let self, self.bootGeneration == generation else { return }
            let now = Date().timeIntervalSinceReferenceDate
            self.enqueueBoot(self.boot.onTick(at: now))
            self.enqueue(self.plan.tick(at: now))
            self.publishLaser()
            self.publishLamp()
            self.stream.expect = self.plan.expect
            if !self.outbound.commands.isEmpty { self.drainRTCM() }
        }
        timer.resume()
        bootTimer = timer
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if isR10, characteristic.uuid == CBUUID(string: "2A29") || characteristic.uuid == CBUUID(string: "2A24") {
            let field: R10IdentityGate.Field = characteristic.uuid == CBUUID(string: "2A29") ? .maker : .model
            let text = characteristic.value.flatMap { $0.isEmpty ? nil : String(data: $0, encoding: .utf8) }
            identityGate?.got(field, error == nil ? text : nil)
            return
        }
        guard let data = characteristic.value else { return }
        if profile.searchesPort, notifyChar == nil {
            let key = "\(characteristic.service?.uuid.uuidString ?? "")/\(characteristic.uuid.uuidString)"
            if finder.feed(data, port: key) { settle(on: characteristic) }
            return
        }
        guard characteristic.uuid == notifyUUID else { return }
        recovery.notify(at: Date().timeIntervalSinceReferenceDate)
        if isR10 {
            for line in r10Stream.feed(data) where ViDocLink.isNMEA(line) {
                handleNMEA(line)
            }
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        stream.expect = plan.expect
        stream.onUBX = { [weak self] frame, klass, message in
            guard let self else { return }
            if let base = self.ppkBase {
                PPKLog.appendUBX(frame, classID: klass, messageID: message, base: base)
            }
            self.captureRaw(frame)
        }
        for event in stream.feed(data) {
            switch event {
            case .text(let line) where profile.handshake == .streaming:
                if ViDocLink.isNMEA(line) { handleNMEA(line) }
            case .reply where profile.handshake == .streaming:
                break
            case .text(let line):
                if plan.firmwareLabel == nil, let version = ViDocFirmware.version(in: line) {
                    onFirmware?(version)
                }
                enqueueBoot(boot.onNotify(line, at: now))
                if ViDocLink.isNMEA(line) {
                    enqueue(plan.nmeaIsFlowing(at: now))
                    if !outbound.commands.isEmpty { drainRTCM() }
                    handleNMEA(line)
                }
            case .reply(let reply):
                handleReply(reply, at: now)
            }
        }
    }

    /// プロトコルの 10 バイト（従来レーザーは 4 バイト）は、コマンド 1 件として 1 回で書く。
    private func enqueueBoot(_ command: Data?) {
        guard let command else { return }
        if command == boot.script.start, plan.hasProbed {
            plan.noteRestart()
            stream = ViDocStreamParser()
            sawDeviceAngle = false
        }
        if command == boot.script.start { plan.startWasSent() }
        outbound.enqueueCommand(command)
        if command == boot.script.nmea {
            enqueue(plan.nmeaWasSent(at: Date().timeIntervalSinceReferenceDate))
        }
        stream.expect = plan.expect
        drainRTCM()
    }

    private func handleReply(_ reply: ViDocReply, at now: TimeInterval) {
        switch reply {
        case .angle(let pitch, let roll):
            sawDeviceAngle = true
            onAttitude?(pitch, roll)
            onTilt?(TiltMath.fromPitchRoll(pitchDegrees: pitch, rollDegrees: roll))
        case .accel(let x, let y, let z) where !sawDeviceAngle:
            if let tilt = TiltMath.fromAcceleration(x: Double(x), y: Double(y), z: Double(z)) {
                onTilt?(tilt)
            }
        case .version(let label):
            onFirmware?(label)
        default:
            break
        }
        if case .laserStatus(let raw) = reply { laserWatch.noteStatus(raw) }
        enqueue(plan.receive(reply, at: now))
        publishLaser()
        publishLamp()
        if let label = plan.firmwareLabel { onFirmware?(label) }
        stream.expect = plan.expect
        if !outbound.commands.isEmpty { drainRTCM() }
    }

    private func publishLamp() {
        let lamp = laserWatch.shownLamp(plan: plan.lamp)
        guard lamp != publishedLamp else { return }
        publishedLamp = lamp
        onLaserLamp?(lamp)
    }

    /// 点いたまま切らない。消灯を書けたときだけ、書いたことにする。
    private func sendLaserOffIfLit() {
        guard laserWatch.mightBeOn, writeChar != nil else { return }
        let trailed = plan.mode == .modern
        guard let off = ViDocProtocol.lightOff(down: laserWatch.beamIsDown, trailed: trailed) else { return }
        outbound.enqueueCommand(off)
        drainRTCM()
    }

    private func publishLaser() {
        switch plan.takeLaserReading() {
        case .meters(let meters):
            onLaserMeters?(meters)
        case .failed:
            onLaserFailed?()
        case nil:
            break
        }
    }

    public func setObserving(_ on: Bool) {
        queue.async { self.plan.observing = on }
    }

    public func setPPKBase(_ url: URL?) {
        queue.async { self.ppkBase = url }
    }

    public func beginRawCapture(at base: URL) {
        queue.async {
            guard self.profile.capabilities.contains(.rawCapture), self.driver?.allowsRawCapture == true else { return }
            var session = RawCaptureSession()
            let command = session.begin()
            self.rawSession = session
            self.rawBase = base
            let folder = base.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: base.appendingPathExtension("ubx").path, contents: nil)
            self.outbound.enqueueCommand(command)
            self.drainRTCM()
            self.armRawTimeout()
            self.onRawStatus?("記録中")
        }
    }

    public func endRawCapture() {
        queue.async { self.endRawOnQueue() }
    }

    public func abandonRawCapture() {
        queue.async {
            self.rawTimeout?.cancel()
            guard let session = self.rawSession else { return }
            if let pending = session.valuesToPersist() {
                try? RawPendingRestore.save(pending, in: self.pendingFolder())
            }
            let dirty = session.needsRestore
            self.rawSession = nil
            self.rawBase = nil
            if dirty {
                self.onRawFinished?(true)
                self.onRawStatus?("戻し未確認")
            } else {
                self.onRawStatus?("停止")
            }
        }
    }

    private func endRawOnQueue() {
        guard var session = rawSession else { return }
        if let command = session.end() {
            rawSession = session
            outbound.enqueueCommand(command)
            drainRTCM()
            return
        }
        rawSession = nil
        rawBase = nil
        onRawStatus?("停止")
    }

    private func captureRaw(_ frame: Data) {
        guard var session = rawSession else { return }
        let next = session.onFrame(frame)
        if session.isRecording, let base = rawBase {
            RawObsFile.append(frame, base: base)
        }
        if let next {
            if RawCommandAudit.violation(in: next) == nil {
                outbound.enqueueCommand(next)
                drainRTCM()
            }
            if session.needsRestore, let pending = session.valuesToPersist() {
                try? RawPendingRestore.save(pending, in: pendingFolder())
            }
            armRawTimeout()
        }
        if session.isRecording {
            rawTimeout?.cancel()
        }
        rawSession = session
        if session.phase == .finished {
            if !session.needsRestore { RawPendingRestore.clear(in: pendingFolder()) }
            let unverified = session.restoreUnverified
            rawSession = nil
            if !session.needsRestore { rawBase = nil }
            onRawFinished?(unverified)
            onRawStatus?(unverified ? RawObsFile.restoreUnverified : "停止")
        }
    }

    private func pendingFolder() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("raw", isDirectory: true)
    }

    private func armRawTimeout() {
        rawTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rawTimedOut() }
        rawTimeout = work
        queue.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func rawTimedOut() {
        guard var session = rawSession else { return }
        guard session.phase == .reading || session.phase == .arming else { return }
        if let command = session.timedOut(), RawCommandAudit.violation(in: command) == nil {
            rawSession = session
            outbound.enqueueCommand(command)
            drainRTCM()
            if let pending = session.valuesToPersist() {
                try? RawPendingRestore.save(pending, in: pendingFolder())
            }
            return
        }
        rawSession = session
        if session.phase == .finished {
            RawPendingRestore.clear(in: pendingFolder())
            rawBase = nil
            onRawStatus?("停止")
        }
    }

    private func resumePendingRestore() {
        guard profile.capabilities.contains(.rawCapture) else { return }
        guard rawSession == nil, let pending = RawPendingRestore.load(in: pendingFolder()) else { return }
        var session = RawCaptureSession()
        let command = session.resume(pending: pending)
        rawSession = session
        outbound.enqueueCommand(command)
        drainRTCM()
        armRawTimeout()
    }

    public func lightFrontLaser() {
        queue.async {
            guard ViDocLaser.enabled, self.profile.capabilities.contains(.laser) else { return }
            let now = Date().timeIntervalSinceReferenceDate
            self.enqueue(self.plan.lightFront(at: now))
            self.publishLamp()
            self.drainRTCM()
        }
    }

    public func measureFrontLaser(seconds: UInt8 = 5) {
        queue.async {
            guard ViDocLaser.enabled, self.profile.capabilities.contains(.laser) else { return }
            let now = Date().timeIntervalSinceReferenceDate
            let frames = self.plan.measureFront(seconds: seconds, at: now)
            if frames.isEmpty, !self.plan.lightIsOn || self.plan.beamIsDown {
                self.onLaserNeedAim?()
            }
            self.enqueue(frames)
            self.publishLamp()
            self.stream.expect = self.plan.expect
            self.drainRTCM()
        }
    }

    public func lightLowerLaser() {
        queue.async {
            guard ViDocLaser.enabled, self.profile.capabilities.contains(.laser) else { return }
            let now = Date().timeIntervalSinceReferenceDate
            self.enqueue(self.plan.lightDown(at: now))
            self.publishLamp()
            self.stream.expect = self.plan.expect
            self.drainRTCM()
        }
    }

    public func measureLowerLaser(seconds: UInt8 = 5) {
        queue.async {
            guard ViDocLaser.enabled, self.profile.capabilities.contains(.laser) else { return }
            let now = Date().timeIntervalSinceReferenceDate
            let frames = self.plan.measureDown(seconds: seconds, at: now)
            if frames.isEmpty, !self.plan.lightIsOn {
                self.onLaserNeedAim?()
            }
            self.enqueue(frames)
            self.publishLamp()
            self.stream.expect = self.plan.expect
            self.drainRTCM()
        }
    }

    private func handleNMEA(_ line: String) {
        ReceiverCommLog.shared.logNMEA(line)
        guard let epoch = nmea.consume(line) else { return }
        lastGGA = epoch.sentence
        let age = epoch.correctionAgeSeconds ?? lastRTCMAt.map { Date().timeIntervalSince($0) }
        let quality: FixQuality = (age ?? 0) > 10 ? .standalone : epoch.fixQuality
        let count = (stream.gnss.satelliteCount ?? epoch.satelliteCount).map(String.init) ?? "—"
        let ageText = age.map { String(format: " 補正 %.0f秒", $0) } ?? ""
        reportState("NMEA 受信中 衛星 \(count) \(Self.qualityLabel(quality))\(ageText)")
        stage = epoch.stage
        let stationID = epoch.stationID
        let srcLabel = correctionSource.map { stationID.isEmpty ? $0 : "\($0) #\(stationID)" }
            ?? (stationID.isEmpty ? nil : "#\(stationID)")
        let position = GeodeticPosition(
            latitudeDegrees: epoch.latitudeDegrees,
            longitudeDegrees: epoch.longitudeDegrees,
            ellipsoidalHeightMeters: epoch.ellipsoidalHeightMeters,
            horizontalAccuracyMeters: epoch.horizontalAccuracyMeters,
            verticalAccuracyMeters: epoch.verticalAccuracyMeters,
            timestamp: Date(),
            stage: epoch.stage,
            fixQuality: quality,
            receiver: .rtk,
            frame: .wgs84ITRF,
            satelliteCount: stream.gnss.satelliteCount ?? epoch.satelliteCount,
            satellites: nil,
            pdop: stream.gnss.pdop ?? epoch.pdop,
            hdop: stream.gnss.hdop,
            vdop: stream.gnss.vdop,
            correctionAgeSeconds: age,
            correctionSource: srcLabel,
            courseDegrees: nil,
            headingDegrees: nil
        )
        continuation.yield(PositionReading(
            position: position,
            availability: .available,
            r10Tilt: isR10 ? r10Tilt.position(at: ProcessInfo.processInfo.systemUptime) : nil
        ))
    }

    private func beginRecovery(_ reason: String) {
        guard running, pendingDrop == nil, !recovery.health.reconnecting else { return }
        if peripheral != nil {
            pendingDrop = reason
            if let peripheral { central?.cancelPeripheralConnection(peripheral) }
            return
        }
        finishRecovery(reason)
    }

    private func finishRecovery(_ reason: String) {
        guard running else { return }
        let now = Date().timeIntervalSinceReferenceDate
        outbound.clearCommands()
        outbound.corrections.dropOlder(than: 2, now: now)
        resetLink()
        let found = peripheralID.flatMap { central?.retrievePeripherals(withIdentifiers: [$0]).first }
        _ = recovery.recover(reason: reason, at: now, retrieved: found != nil)
        reportState("")
        let resume = { [weak self] in
            guard let self else { return }
            if let found {
                self.peripheral = found
                found.delegate = self
                self.central?.connect(found, options: nil)
            } else {
                self.peripheral = nil
                self.startScan()
            }
        }
        if isR10 {
            let wait = r10Gap.delay(at: Date().timeIntervalSinceReferenceDate)
            if wait > 0 {
                let work = DispatchWorkItem(block: resume)
                reconnectWork?.cancel()
                reconnectWork = work
                queue.asyncAfter(deadline: .now() + wait, execute: work)
                return
            }
        }
        resume()
    }

    private func armNotifyWatch() {
        notifyWatch?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            let now = Date().timeIntervalSinceReferenceDate
            if self.profile.searchesPort, self.notifyChar == nil {
                if let began = self.searchBegan, now - began > NMEAPortFinder.patience { self.giveUpSearch() }
                return
            }
            if self.recovery.stall.isStalled(at: now, connected: self.recovery.linked) {
                self.beginRecovery("通知が止まった")
            }
        }
        timer.resume()
        notifyWatch = timer
    }

    private func reportState(_ line: String) {
        let time = recovery.health.lastAt.map { LinkClock.text($0) } ?? ""
        if recovery.health.reconnecting {
            report(recovery.health.reconnectingText(time: time))
        } else if line.isEmpty {
            report(recovery.health.settledSuffix(time: time))
        } else {
            report(line + recovery.health.settledSuffix(time: time))
        }
    }

    private func report(_ line: String) {
        let callback = onLink
        DispatchQueue.main.async { callback?(line) }
    }

    /// FFF0 の口がそろったら、機器情報を読んでから通知を始める。読むだけで、何も書かない。
    private func startIdentityIfReady() {
        guard isR10, identityGate == nil, notifyChar != nil, writeChar != nil else { return }
        let gate = R10IdentityGate(
            later: { [weak self] seconds, work in
                let item = DispatchWorkItem(block: work)
                self?.identityTimeout = item
                self?.queue.asyncAfter(deadline: .now() + seconds, execute: item)
            },
            read: { [weak self] field in
                guard let self, let peripheral = self.peripheral else { return false }
                let characteristic = field == .maker ? self.makerChar : self.modelChar
                guard let characteristic else { return false }
                peripheral.readValue(for: characteristic)
                return true
            },
            proceed: { [weak self] in
                guard let self, let peripheral = self.peripheral, let notify = self.notifyChar else { return }
                self.identityReady = true
                peripheral.setNotifyValue(true, for: notify)
                self.beginBoot()
            },
            refuse: { [weak self] name in
                self?.refuseR10(name)
            }
        )
        identityGate = gate
        if makerChar != nil || modelChar != nil {
            gate.start()
        } else {
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.identityGate === gate else { return }
                gate.start()
            }
        }
    }

    /// 選んだ機種ではない受信機だった。何も書かずに切り、覚えず、この起動のあいだは選ばない。
    /// 機器情報が読めないだけなら、締め出さずにつなぎ直す。
    private func refuseR10(_ name: String) {
        identityTimeout?.cancel()
        identityTimeout = nil
        identityGate = nil
        identityReady = false
        guard let peripheral else { return }
        if name == R10IdentityGate.unreadable {
            reportState("R10の機器情報が読めないので、つなぎ直しています")
            pendingDrop = name
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        refusedR10.insert(peripheral.identifier)
        if UserDefaults.standard.string(forKey: Self.r10PeripheralKey) == peripheral.identifier.uuidString {
            UserDefaults.standard.removeObject(forKey: Self.r10PeripheralKey)
        }
        running = false
        reportState("R10ではない受信機です（\(name)）")
        central?.cancelPeripheralConnection(peripheral)
    }

    private static let r10PeripheralKey = "survey.receiver.r10.peripheral"

    private static func qualityLabel(_ quality: FixQuality) -> String {
        switch quality {
        case .rtkFix: return "FIX"
        case .float: return "FLOAT"
        case .dgps: return "DGPS"
        case .clas: return "CLAS"
        case .standalone: return "単独"
        case .none: return "未測位"
        }
    }
}
#endif

import Foundation

public enum NMEAChecksum {
    /// `$` と `*` の間の XOR が、続く2桁と合う文だけ真。`*` の無い文は偽。
    public static func isValid(_ line: String) -> Bool {
        let bytes = Array(line.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard bytes.first == 0x24, let star = bytes.lastIndex(of: 0x2A), bytes.count == star + 3,
              let told = UInt8(String(decoding: bytes[(star + 1)...], as: UTF8.self), radix: 16) else { return false }
        return bytes[1..<star].reduce(0, ^) == told
    }
}

/// 近くにある Bluetooth 機器の1つ。「その他（標準NMEA）」では、利用者がこの中から選ぶ。
public struct NearbyReceiver: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

/// 機種の分からない BLE 受信機で、NMEA が出ている口を見つける。
/// 口の番号では決めず、チェックサムの合う文が届いた口を使う。
public struct NMEAPortFinder: Equatable, Sendable {
    /// GGA を含む正しい文がこの数だけ届いたら決める。
    public static let sentencesNeeded = 2
    /// これだけ待っても届かなければ、NMEA を出していない機器とみなす。
    public static let patience: TimeInterval = 12

    private struct Port: Equatable, Sendable {
        var pending: [UInt8] = []
        var valid = 0
        var sawGGA = false
    }

    private var ports: [String: Port] = [:]
    public private(set) var found: String?

    public init() {}

    /// 今回のデータで口が決まったときだけ真。
    public mutating func feed(_ data: Data, port key: String) -> Bool {
        guard found == nil else { return false }
        var port = ports[key] ?? Port()
        for byte in data {
            guard byte == 0x0A || byte == 0x0D else {
                port.pending.append(byte)
                // 改行の無いバイナリの口でも、ためる量を増やさない。
                if port.pending.count > 256 { port.pending.removeFirst(128) }
                continue
            }
            if let start = port.pending.lastIndex(of: 0x24) {
                let line = String(decoding: port.pending[start...], as: UTF8.self)
                if NMEAChecksum.isValid(line) {
                    port.valid += 1
                    if line.dropFirst(3).hasPrefix("GGA") { port.sawGGA = true }
                }
            }
            port.pending.removeAll(keepingCapacity: true)
        }
        ports[key] = port
        guard port.sawGGA, port.valid >= Self.sentencesNeeded else { return false }
        found = key
        return true
    }

    /// 機器情報や電池など、位置の流れない標準の口。
    public static func isStandardService(_ uuid: String) -> Bool {
        ["1800", "1801", "180A", "180F"].contains(uuid.uppercased())
    }

    /// 補正を書いてよい口。公開されたシリアル通信の形だけに限り、用途の分からない口には書かない。
    public static func correctionCharacteristic(service: String) -> String? {
        serialServices[service.uppercased()]
    }

    /// 出典: Nordic UART Service と Microchip Transparent UART の各公開資料、HM-10 互換モジュール。
    private static let serialServices = [
        "6E400001-B5A3-F393-E0A9-E50E24DCCA9E": "6E400002-B5A3-F393-E0A9-E50E24DCCA9E",
        "49535343-FE7D-4AE5-8FA9-9FAFD205E455": "49535343-8841-43F4-A8D4-ECBE34729BB3",
        "FFE0": "FFE1"
    ]
}

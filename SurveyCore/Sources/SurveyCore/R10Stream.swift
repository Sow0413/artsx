import Foundation

/// AllyNav R10 が BLE で流す物を1本につなぎ、先頭から種類を決めて切り出す。
/// - `fmin`: 100バイト固定。末尾 `ed`、0〜95 の合計が 96〜97。傾きセンサーの値。使うのは 92〜95 の状態の印だけ。
/// - AA 44 B5: 24＋長さ（6〜7）＋4 バイト。末尾は CRC32（初期値 0、最後の反転なし）。
/// - `$`: 改行まで。検査値が合えば NMEA。二進の中にも `$` と改行が入るので、行で先に分けない。
/// どれにも合わなければ1バイト捨てて見直す。足りなければ待つ。
public final class R10Stream {
    private var buffer = Data()
    private let onTiltStatus: (Int) -> Void

    /// 切り出せた数。記録と試験用。
    public private(set) var tilts = 0
    public private(set) var binaries = 0
    /// どれにも合わず捨てたバイト。
    public private(set) var dropped: UInt64 = 0

    public init(onTiltStatus: @escaping (Int) -> Void = { _ in }) {
        self.onTiltStatus = onTiltStatus
    }

    /// 検査値の合った NMEA の行（改行は付けない）。
    public func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var out: [String] = []
        var at = 0
        while at < buffer.count {
            let length: Int
            switch buffer[at] {
            case Self.f: length = tilt(at)
            case Self.sync: length = binary(at)
            case Self.dollar: length = line(at, &out)
            default: length = Self.none
            }
            if length == Self.wait { break }
            if length == Self.none {
                at += 1
                dropped += 1
            } else {
                at += length
            }
        }
        if at > 0 { buffer.removeSubrange(0..<at) }
        return out
    }

    private func u8(_ i: Int) -> Int { Int(buffer[i]) }

    /// `head` で始まるか。まだ足りなければ nil。
    private func starts(_ at: Int, _ head: [UInt8]) -> Bool? {
        for i in head.indices {
            if at + i >= buffer.count { return nil }
            if buffer[at + i] != head[i] { return false }
        }
        return true
    }

    private func tilt(_ at: Int) -> Int {
        switch starts(at, Self.fmin) {
        case nil: return Self.wait
        case false: return Self.none
        case true: break
        }
        if buffer.count - at < Self.tiltBytes { return Self.wait }
        if buffer[at + 98] != UInt8(ascii: "e") || buffer[at + 99] != UInt8(ascii: "d") { return Self.none }
        var sum = 0
        for i in 0..<96 { sum += u8(at + i) }
        if sum & 0xFFFF != u8(at + 96) | (u8(at + 97) << 8) { return Self.none }
        tilts += 1
        onTiltStatus(u8(at + 92) | (u8(at + 93) << 8) | (u8(at + 94) << 16) | (u8(at + 95) << 24))
        return Self.tiltBytes
    }

    private func binary(_ at: Int) -> Int {
        switch starts(at, Self.unicore) {
        case nil: return Self.wait
        case false: return Self.none
        case true: break
        }
        if buffer.count - at < 8 { return Self.wait }
        let body = u8(at + 6) | (u8(at + 7) << 8)
        if body > Self.maxBody { return Self.none }
        let total = 24 + body + 4
        if buffer.count - at < total { return Self.wait }
        var stated = 0
        for i in 0..<4 { stated |= u8(at + total - 4 + i) << (8 * i) }
        if Self.crc32(buffer, from: at, count: total - 4) != stated { return Self.none }
        binaries += 1
        return total
    }

    private func line(_ at: Int, _ out: inout [String]) -> Int {
        var end = at + 1
        while end < buffer.count && end - at < Self.maxLine {
            let b = u8(end)
            if b == 0x0D || b == 0x0A {
                let text = String(decoding: buffer[at..<end], as: UTF8.self)
                if !NMEAChecksum.isValid(text) { return Self.none }
                out.append(text)
                return end - at + 1
            }
            if b < 0x20 || b >= 0x7F { return Self.none }
            end += 1
        }
        return end - at >= Self.maxLine ? Self.none : Self.wait
    }

    private static let wait = 0
    private static let none = -1
    private static let tiltBytes = 100
    private static let maxLine = 200
    private static let maxBody = 4_096
    private static let f = UInt8(ascii: "f")
    private static let sync: UInt8 = 0xAA
    private static let dollar = UInt8(ascii: "$")
    private static let fmin: [UInt8] = Array("fmin".utf8)
    private static let unicore: [UInt8] = [0xAA, 0x44, 0xB5]

    /// Unicore の CRC32。反転多項式 EDB88320、初期値 0、最後の反転なし。
    public static func crc32(_ data: Data, from: Int, count: Int) -> Int {
        var crc: UInt32 = 0
        let start = data.startIndex
        for i in from..<(from + count) {
            crc ^= UInt32(data[start + i])
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return Int(crc)
    }
}

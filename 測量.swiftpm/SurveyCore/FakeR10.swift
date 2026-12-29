import Foundation

/// 模擬の R10 が流す物（実物の記録の形。位置と角度は作り物）。試験用。
public enum FakeR10 {
    public static func line(_ body: String) -> Data {
        Data("$\(body)*\(NTRIPExchange.checksum(body))\r\n".utf8)
    }

    /// `status` は傾き補正の印。実物の記録に出たのは 0x0 と 0x10 だけ。
    public static func fmin(_ k: Int, status: Int = 0x10) -> Data {
        var bytes = [UInt8](repeating: 0, count: 100)
        var rng = SplitMix64(seed: UInt64(k) &* 31)
        for i in 0..<100 { bytes[i] = UInt8(truncatingIfNeeded: rng.next()) }
        bytes.replaceSubrange(0..<4, with: Array("fmin".utf8))
        writeDouble(&bytes, 4, 355_000 + Double(k) / 10)
        writeFloat(&bytes, 48, Float(0.05 * sin(Double(k) / 7)))
        writeFloat(&bytes, 52, Float(0.03 * cos(Double(k) / 9)))
        writeFloat(&bytes, 88, 1800)
        writeInt(&bytes, 92, status)
        let sum = bytes[0..<96].reduce(0) { $0 + Int($1) }
        bytes[96] = UInt8(sum & 0xFF)
        bytes[97] = UInt8((sum >> 8) & 0xFF)
        bytes[98] = UInt8(ascii: "e")
        bytes[99] = UInt8(ascii: "d")
        return Data(bytes)
    }

    /// 本文の中に、改行・`$`・fmin も入れる。
    public static func unicore(_ k: Int, body: Int = 1_000) -> Data {
        var bytes = [UInt8](repeating: 0, count: 24 + body + 4)
        var rng = SplitMix64(seed: UInt64(k) &* 17)
        for i in 0..<bytes.count { bytes[i] = UInt8(truncatingIfNeeded: rng.next()) }
        bytes[0] = 0xAA
        bytes[1] = 0x44
        bytes[2] = 0xB5
        bytes[4] = UInt8(2124 & 0xFF)
        bytes[5] = UInt8((2124 >> 8) & 0xFF)
        bytes[6] = UInt8(body & 0xFF)
        bytes[7] = UInt8((body >> 8) & 0xFF)
        let trap = Array("\r\n$GPGGA,fmin\r\n".utf8)
        bytes.replaceSubrange(60..<(60 + trap.count), with: trap)
        let crc = R10Stream.crc32(Data(bytes), from: 0, count: 24 + body)
        bytes[24 + body] = UInt8(crc & 0xFF)
        bytes[24 + body + 1] = UInt8((crc >> 8) & 0xFF)
        bytes[24 + body + 2] = UInt8((crc >> 16) & 0xFF)
        bytes[24 + body + 3] = UInt8((crc >> 24) & 0xFF)
        return Data(bytes)
    }

    public static func tick(_ k: Int, hms: String, quality: Int, age: String, status: Int? = 0x10) -> Data {
        var out = status.map { fmin(k, status: $0) } ?? Data()
        if k % 10 == 0 {
            var lines = [
                "GPRMC,\(hms),A,3600.0000000,N,13800.0000000,E,0.0,0.0,281226,,,A",
                "GPGGA,\(hms),3600.0000000,N,13800.0000000,E,\(quality),28,0.6,500.123,M,40.000,M,\(age),0100",
            ]
            for s in 1...5 { lines.append("GNGSA,A,3,01,02,03,04,05,06,07,08,,,,,1.2,0.7,0.9,\(s)") }
            let e: String
            switch quality {
            case 4: e = "0.010,0.010,0.020"
            case 5: e = "0.300,0.300,0.500"
            default: e = "1.500,1.500,3.000"
            }
            lines += [
                "GNVTG,0.0,T,,M,0.0,N,0.0,K,A",
                "GPNTR,\(hms),0,,,,,",
                "GNGST,\(hms),1.0,1.0,1.0,0.0,\(e)",
                "GNZDA,\(hms),28,12,2026,00,00",
            ]
            if k % 50 == 0 {
                for g in ["GPGSV", "GLGSV", "BDGSV", "GAGSV", "GQGSV"] {
                    lines.append("\(g),1,1,04,01,45,120,42,02,30,200,40,03,60,300,45,04,20,050,38")
                }
            }
            for line in lines { out.append(Self.line(line)) }
            if k % 50 == 0 {
                out.append(unicore(k))
                out.append(unicore(k + 1))
                out.append(contentsOf: [5, 0xC8, 0x9F, 7, 13, 10])
            }
        }
        return out
    }

    private static func writeDouble(_ bytes: inout [UInt8], _ at: Int, _ value: Double) {
        var le = value.bitPattern.littleEndian
        withUnsafeBytes(of: &le) { bytes.replaceSubrange(at..<(at + 8), with: $0) }
    }

    private static func writeFloat(_ bytes: inout [UInt8], _ at: Int, _ value: Float) {
        var le = value.bitPattern.littleEndian
        withUnsafeBytes(of: &le) { bytes.replaceSubrange(at..<(at + 4), with: $0) }
    }

    private static func writeInt(_ bytes: inout [UInt8], _ at: Int, _ value: Int) {
        var le = UInt32(bitPattern: Int32(value)).littleEndian
        withUnsafeBytes(of: &le) { bytes.replaceSubrange(at..<(at + 4), with: $0) }
    }
}

private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

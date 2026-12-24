import Foundation

// 国ごとの座標系・国境・現場の設定。JSON の名前はサーバー・Android と同じ（schema つき）。

public struct CrsShift: Codable, Equatable, Sendable, Identifiable {
    public var op: Int
    public var name: String
    public var accM: Double?
    public var p: [Double]
    public var id: Int { op }
}

public struct CrsDatumInfo: Codable, Equatable, Sendable {
    public var name: String
    public var ell: [Double]
    public var ellName: String?
    public var toWgs84: [CrsShift]?
    public var shifts: [CrsShift] { toWgs84 ?? [] }
}

public struct CrsEntry: Codable, Equatable, Sendable, Identifiable {
    public var epsg: Int
    public var name: String
    public var m: String
    public var p: [String: Double]
    public var datum: Int
    /// 1単位の長さ(m)。
    public var unit: Double?
    /// EPSG 上の軸の順。"NE" か "EN"。
    public var axes: String?
    /// 西・南・東・北。西>東は日付変更線をまたぐ。
    public var area: [Double]
    public var rank: Int?

    public var id: Int { epsg }

    public func contains(latitude: Double, longitude: Double) -> Bool {
        guard area.count == 4, latitude >= area[1], latitude <= area[3] else { return false }
        return area[0] <= area[2] ? longitude >= area[0] && longitude <= area[2] : longitude >= area[0] || longitude <= area[2]
    }
}

/// 1か国ぶん。端末は使う国の分だけを取って保存する。
public struct CrsPack: Codable, Equatable, Sendable {
    public static let schema = "artsx-crs-pack/1"
    public var schema: String
    public var iso: String
    public var ja: String
    public var en: String
    public var source: String?
    public var utmRank: Int?
    public var datums: [String: CrsDatumInfo]
    public var crs: [CrsEntry]

    public static func parse(_ data: Data) throws -> CrsPack {
        let pack = try JSONDecoder().decode(CrsPack.self, from: data)
        guard pack.schema == schema else { throw CrsError("座標系データの形式が違います") }
        return pack
    }

    public func shifts(for entry: CrsEntry) -> [CrsShift] { datums[String(entry.datum)]?.shifts ?? [] }
}

public enum CrsChooser {
    /// WGS84/UTM。通信も国のデータも要らない。ノルウェーとスバールバルの特別帯を含む。
    public static func utm(latitude: Double, longitude: Double) -> CrsEntry? {
        guard latitude >= -80, latitude <= 84, longitude.isFinite else { return nil }
        let lon = crsWrapDegrees(longitude)
        var z = Int(floor((lon + 180) / 6)) + 1
        if latitude >= 56, latitude < 64, lon >= 3, lon < 12 { z = 32 }
        if latitude >= 72, lon >= 0, lon < 42 { z = lon < 9 ? 31 : lon < 21 ? 33 : lon < 33 ? 35 : 37 }
        let south = latitude < 0
        return CrsEntry(
            epsg: (south ? 32700 : 32600) + z,
            name: "WGS 84 / UTM zone \(z)\(south ? "S" : "N")",
            m: "tm",
            p: ["lat0": 0, "lon0": Double(z * 6 - 183), "k0": 0.9996, "fe": 500_000, "fn": south ? 1e7 : 0],
            datum: 6326,
            unit: 1,
            axes: "EN",
            area: [lon - 3, latitude - 1, lon + 3, latitude + 1],
            rank: 0
        )
    }

    /// 国の座標系を、位置を含むものだけに絞って勧める順に出す。位置が無ければ全部。WGS84/UTM を必ず入れる。
    public static func candidates(_ pack: CrsPack?, latitude: Double?, longitude: Double?) -> [CrsEntry] {
        let all = pack?.crs ?? []
        guard let latitude, let longitude else {
            return all.sorted { ($0.rank ?? 0, $0.epsg) < ($1.rank ?? 0, $1.epsg) }
        }
        var found = all.filter { $0.contains(latitude: latitude, longitude: longitude) }
        if var utm = utm(latitude: latitude, longitude: longitude) {
            utm.rank = pack.map { $0.utmRank ?? 300 } ?? 0
            found.append(utm)
        }
        func distance(_ x: CrsEntry) -> Double {
            let e = x.area[2] >= x.area[0] ? x.area[2] : x.area[2] + 360
            let dx = crsWrapDegrees((x.area[0] + e) / 2 - longitude) * cos(crsRad(latitude))
            let dy = (x.area[1] + x.area[3]) / 2 - latitude
            return ((dx * dx + dy * dy) * 1e9).rounded()
        }
        return found.map { ($0, distance($0)) }
            .sorted { ($0.0.rank ?? 0, $0.1, $0.0.epsg) < ($1.0.rank ?? 0, $1.1, $1.0.epsg) }
            .map(\.0)
    }
}

public struct CrsCountryHit: Equatable, Sendable, Identifiable {
    public var iso: String
    public var km: Double
    public var inside: Bool
    public var id: String { iso }
}

/// 国の仮判定。領有の判断を示すものではない。利用者がいつでも選び直せる。
public struct CrsBorders: Sendable {
    static let near = 50.0
    static let sea = 400.0

    private struct File: Decodable {
        var schema: String
        var unit: Double
        var names: [String: [String]]
        var rings: [String: [[Int]]]
    }

    private struct Ring: Sendable {
        var x: [Double], y: [Double]
        var west: Double, east: Double, south: Double, north: Double
    }

    private let names: [String: [String]]
    private let rings: [String: [Ring]]

    public init(_ data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.schema == "artsx-borders/1" else { throw CrsError("国境データの形式が違います") }
        names = file.names
        rings = file.rings.mapValues { list in
            list.map { raw in
                var a = 0, b = 0
                var x: [Double] = [], y: [Double] = []
                x.reserveCapacity(raw.count / 2)
                y.reserveCapacity(raw.count / 2)
                for i in 0..<(raw.count / 2) {
                    a += raw[2 * i]
                    b += raw[2 * i + 1]
                    x.append(Double(a) * file.unit)
                    y.append(Double(b) * file.unit)
                }
                return Ring(x: x, y: y, west: x.min() ?? 0, east: x.max() ?? 0, south: y.min() ?? 0, north: y.max() ?? 0)
            }
        }
    }

    public var codes: [String] { names.keys.sorted() }
    public func japaneseName(_ iso: String) -> String { names[iso]?.first ?? iso }
    public func englishName(_ iso: String) -> String { names[iso].flatMap { $0.count > 1 ? $0[1] : nil } ?? iso }

    /// 近い順。中にいる国が先。50km 以内の隣国も出す。400km 以内に無ければ空（手で選ぶ）。
    public func locate(latitude: Double, longitude: Double) -> [CrsCountryHit] {
        guard latitude.isFinite, longitude.isFinite else { return [] }
        let lo = crsWrapDegrees(longitude)
        let ky = 111.32
        let kx = 111.32 * cos(crsRad(latitude))
        let limit = Self.sea * Self.sea
        var out: [CrsCountryHit] = []
        for (iso, list) in rings {
            var inside = false
            var best = 1e18
            for ring in list where !ring.x.isEmpty {
                var k = 0.0
                var gap = Double.infinity
                for c in [-360.0, 0, 360] {
                    let g = max(ring.west + c - lo, lo - ring.east - c, 0)
                    if g < gap {
                        gap = g
                        k = c
                    }
                }
                let gx = gap * kx
                let gy = max(ring.south - latitude, latitude - ring.north, 0) * ky
                if gx * gx + gy * gy > min(best, limit) { continue }
                var x1 = ring.x[ring.x.count - 1] + k - lo
                var y1 = ring.y[ring.y.count - 1] - latitude
                for i in ring.x.indices {
                    let x2 = ring.x[i] + k - lo
                    let y2 = ring.y[i] - latitude
                    if (y1 > 0) != (y2 > 0), x1 + (x2 - x1) * (-y1) / (y2 - y1) > 0 { inside.toggle() }
                    let ax = x1 * kx, ay = y1 * ky
                    let dx = x2 * kx - ax, dy = y2 * ky - ay
                    let l = dx * dx + dy * dy
                    let t = l == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / l))
                    let px = ax + t * dx, py = ay + t * dy
                    best = min(best, px * px + py * py)
                    x1 = x2
                    y1 = y2
                }
            }
            let km = best.squareRoot()
            if inside || km <= Self.sea {
                out.append(CrsCountryHit(iso: iso, km: inside ? 0 : (km * 10).rounded(.toNearestOrEven) / 10, inside: inside))
            }
        }
        out.sort { ($0.inside ? 0 : 1, $0.km, $0.iso) < ($1.inside ? 0 : 1, $1.km, $1.iso) }
        if out.first?.inside == true { out = out.filter { $0.inside || $0.km <= Self.near } }
        return Array(out.prefix(6))
    }
}

/// ジオイドの切り出し。サーバーから要る範囲だけ取って保存する。
public struct CrsGeoidGrid: Codable, Equatable, Sendable {
    public var schema: String
    public var name: String
    public var lat0: Double
    public var lon0: Double
    public var dlat: Double
    public var dlon: Double
    public var nlat: Int
    public var nlon: Int
    public var unit: Double
    public var values: [Int?]

    public func checked() throws -> CrsGeoidGrid {
        guard schema == "artsx-geoid/1", nlat >= 2, nlon >= 2, nlat <= 100_000, nlon <= 100_000, dlat > 0, dlon > 0, values.count == nlat * nlon else {
            throw CrsError("ジオイドの格子が正しくありません")
        }
        return self
    }

    /// 範囲の外と欠測は nil。
    public func height(latitude: Double, longitude: Double) -> Double? {
        guard latitude.isFinite, longitude.isFinite else { return nil }
        let world = abs(Double(nlon) * dlon - 360) < dlon * 1e-3
        let lastY = Double(nlat - 1), lastX = Double(nlon - 1)
        var y = (latitude - lat0) / dlat
        var x = crsMod(longitude - lon0, 360) / dlon
        if x > 360 / dlon - 1e-9, !world { x = 0 }
        if y > -1e-9, y < lastY + 1e-9 { y = min(max(y, 0), lastY) }
        if !world, x > lastX, x < lastX + 1e-9 { x = lastX }
        guard y >= 0, y <= lastY, world || (x >= 0 && x <= lastX) else { return nil }
        let i = min(Int(y), nlat - 2)
        let j = world ? Int(x) : min(Int(x), nlon - 2)
        let fy = y - Double(i), fx = x - Double(j)
        let corners: [(Int, Int, Double)] = [
            (i, j, (1 - fy) * (1 - fx)), (i, j + 1, (1 - fy) * fx), (i + 1, j, fy * (1 - fx)), (i + 1, j + 1, fy * fx)
        ]
        var sum = 0.0
        for (a, b, w) in corners where w > 0 {
            guard let value = values[a * nlon + b % nlon] else { return nil }
            sum += Double(value) * unit * w
        }
        return sum
    }
}

/// 現場合わせに使う1点。小文字=測った値、大文字=成果の値。
public struct CrsCalibPair: Codable, Equatable, Sendable {
    public var name: String
    public var n: Double
    public var e: Double
    public var h: Double?
    public var designN: Double
    public var designE: Double
    public var designH: Double?
    public var useH: Bool
    public var useV: Bool

    enum CodingKeys: String, CodingKey {
        case name, n, e, h, useH, useV
        case designN = "N", designE = "E", designH = "H"
    }

    public init(name: String, n: Double, e: Double, h: Double? = nil, designN: Double, designE: Double, designH: Double? = nil, useH: Bool = true, useV: Bool = true) {
        self.name = name
        self.n = n
        self.e = e
        self.h = h
        self.designN = designN
        self.designE = designE
        self.designH = designH
        self.useH = useH
        self.useV = useV
    }
}

public struct CrsCalibResidual: Codable, Equatable, Sendable {
    public var name: String?
    public var dN: Double
    public var dE: Double
    public var dH: Double?
    public var useH: Bool
    public var useV: Bool
}

public struct CrsCalib: Codable, Equatable, Sendable {
    public var schema = "artsx-calib/1"
    public var hn: Int
    public var vn: Int
    public var n0 = 0.0
    public var e0 = 0.0
    public var designN0 = 0.0
    public var designE0 = 0.0
    public var a = 1.0
    public var b = 0.0
    public var scalePpm = 0.0
    public var rotSec = 0.0
    public var radius = 0.0
    public var vn0 = 0.0
    public var ve0 = 0.0
    public var dh = 0.0
    public var sn = 0.0
    public var se = 0.0
    public var residuals: [CrsCalibResidual] = []
    public var warnings: [String] = []

    enum CodingKeys: String, CodingKey {
        case schema, hn, vn, n0, e0, a, b, scalePpm, rotSec, radius, vn0, ve0, dh, sn, se, residuals, warnings
        case designN0 = "N0", designE0 = "E0"
    }

    public func apply(n: Double, e: Double, h: Double?) -> (north: Double, east: Double, height: Double?) {
        let x = n - n0, y = e - e0
        return (designN0 + a * x - b * y, designE0 + b * x + a * y, h.map { $0 + dh + sn * (n - vn0) + se * (e - ve0) })
    }

    func remove(north: Double, east: Double) -> CrsPlane {
        let x = north - designN0, y = east - designE0
        let k = a * a + b * b
        return CrsPlane(north: n0 + (a * x + b * y) / k, east: e0 + (a * y - b * x) / k)
    }

    /// 平面: 1点=ずらすだけ、2点以上=回転・縮尺・ずらし。高さ: 平均の差。tilt かつ4点以上で傾きも。
    public static func solve(_ pairs: [CrsCalibPair], fixScale: Bool = false, tilt: Bool = false) throws -> CrsCalib {
        let ph = pairs.filter(\.useH)
        let pv = pairs.filter { $0.useV && $0.h != nil && $0.designH != nil }
        guard !ph.isEmpty || !pv.isEmpty else { throw CrsError("点がありません") }
        guard pairs.allSatisfy({ $0.n.isFinite && $0.e.isFinite && $0.designN.isFinite && $0.designE.isFinite && $0.h?.isFinite != false && $0.designH?.isFinite != false }) else {
            throw CrsError("座標が数ではありません")
        }
        func mean(_ list: [CrsCalibPair], _ value: (CrsCalibPair) -> Double) -> Double { list.reduce(0) { $0 + value($1) } / Double(list.count) }
        func total(_ list: [CrsCalibPair], _ value: (CrsCalibPair) -> Double) -> Double { list.reduce(0) { $0 + value($1) } }
        var c = CrsCalib(hn: ph.count, vn: pv.count)
        if ph.isEmpty {
            c.warnings.append("horizontal_none")
        } else {
            let n0 = mean(ph) { $0.n }, e0 = mean(ph) { $0.e }
            let dn0 = mean(ph) { $0.designN }, de0 = mean(ph) { $0.designE }
            if ph.count > 1 {
                let ss = total(ph) { ($0.n - n0) * ($0.n - n0) + ($0.e - e0) * ($0.e - e0) }
                guard ss >= 1 else { throw CrsError("点どうしが近すぎます") }
                var a = total(ph) { ($0.n - n0) * ($0.designN - dn0) + ($0.e - e0) * ($0.designE - de0) } / ss
                var b = total(ph) { ($0.n - n0) * ($0.designE - de0) - ($0.e - e0) * ($0.designN - dn0) } / ss
                let k = hypot(a, b)
                guard k >= 1e-9 else { throw CrsError("点の組み合わせが合いません") }
                if fixScale {
                    a /= k
                    b /= k
                }
                if abs(k - 1) > 1e-3 { c.warnings.append("scale_large") }
                if abs(atan2(b, a)) > crsRad(5) { c.warnings.append("rotation_large") }
                c.a = a
                c.b = b
            }
            c.n0 = n0
            c.e0 = e0
            c.designN0 = dn0
            c.designE0 = de0
            c.scalePpm = (hypot(c.a, c.b) - 1) * 1e6
            c.rotSec = crsDeg(atan2(c.b, c.a)) * 3600
            c.radius = ph.map { hypot($0.n - n0, $0.e - e0) }.max() ?? 0
            if ph.count == 1 { c.warnings.append("horizontal_1pt") } else if ph.count == 2 { c.warnings.append("horizontal_no_check") }
        }
        if pv.isEmpty {
            c.warnings.append("vertical_none")
        } else {
            let vn = mean(pv) { $0.n }, ve = mean(pv) { $0.e }
            let dh = mean(pv) { $0.designH! - $0.h! }
            c.vn0 = vn
            c.ve0 = ve
            c.dh = dh
            if tilt {
                let xx = total(pv) { ($0.n - vn) * ($0.n - vn) }
                let yy = total(pv) { ($0.e - ve) * ($0.e - ve) }
                let xy = total(pv) { ($0.n - vn) * ($0.e - ve) }
                let xz = total(pv) { ($0.n - vn) * ($0.designH! - $0.h! - dh) }
                let yz = total(pv) { ($0.e - ve) * ($0.designH! - $0.h! - dh) }
                let det = xx * yy - xy * xy
                if pv.count < 4 || det <= 1e-3 * (xx + yy) * (xx + yy) / 4 {
                    c.warnings.append("tilt_not_used")
                } else {
                    c.sn = (xz * yy - yz * xy) / det
                    c.se = (yz * xx - xz * xy) / det
                }
            }
            if pv.count < 2 { c.warnings.append("vertical_no_check") }
        }
        let solved = c
        c.residuals = pairs.map { q in
            let r = solved.apply(n: q.n, e: q.e, h: q.h)
            var dH: Double?
            if let h = r.height, let design = q.designH { dH = h - design }
            return CrsCalibResidual(name: q.name, dN: r.north - q.designN, dE: r.east - q.designE, dH: dH, useH: q.useH, useV: q.useV && q.h != nil && q.designH != nil)
        }
        return c
    }
}

public struct CrsSiteProjection: Codable, Equatable, Sendable {
    public var m: String
    public var p: [String: Double]
    public var ell: [Double]
    public var unit: Double
}

public struct CrsGeoidRef: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var frame: String
    public var sha256: String
    public init(id: String, name: String, frame: String = "", sha256: String = "") {
        self.id = id
        self.name = name
        self.frame = frame
        self.sha256 = sha256
    }
}

/// 現場の座標系ひとそろい。値を全部持つので、一覧の版が上がっても確定した現場は変わらない。
public struct SiteCrsDefinition: Codable, Equatable, Sendable {
    public static let schema = "artsx-crs/1"
    public static let firstID = 10_000_000

    public var schema = SiteCrsDefinition.schema
    /// 端末の中で系番号の代わりに使う番号。1〜19 は平面直角、それ以外は 1000 万以上。
    public var id: Int
    public var epsg: Int?
    public var name: String
    public var country: String?
    public var datum: String
    public var axes: String
    public var proj: CrsSiteProjection
    /// 補正が届ける位置の測地系。nil は「現地の測地系と同じ」とみなす。
    public var gnssFrame: String?
    public var datumOp: CrsShift?
    /// 現場の代表の楕円体高。測地系変換を使う時に必須。平面はいつもこの高さで計算し、端末・サーバー・誘導をそろえる。
    public var refH: Double?
    public var geoid: CrsGeoidRef?
    public var calib: CrsCalib?

    /// 選んだ座標系から作る。`shift`=測地系変換の番号。補正が現地の測地系で来るなら nil。
    public static func make(entry: CrsEntry, pack: CrsPack?, id: Int, shift: Int? = nil, referenceHeight: Double? = nil) throws -> SiteCrsDefinition {
        if shift != nil, referenceHeight == nil { throw CrsError("測地系変換を使う現場は、代表の高さ（楕円体高）が要ります") }
        guard id >= firstID else { throw CrsError("現場の座標系の番号が正しくありません") }
        let info: CrsDatumInfo
        if let found = pack?.datums[String(entry.datum)] {
            info = found
        } else if entry.datum == 6326 {
            info = CrsDatumInfo(name: "WGS 84", ell: [CrsEllipsoid.wgs84.a, CrsEllipsoid.wgs84.inverseFlattening], ellName: nil, toWgs84: nil)
        } else {
            throw CrsError("測地系のデータがありません")
        }
        var op: CrsShift?
        if let shift {
            guard let found = info.shifts.first(where: { $0.op == shift }) else { throw CrsError("その測地系変換はありません") }
            op = found
        }
        return SiteCrsDefinition(
            id: id, epsg: entry.epsg, name: entry.name, country: pack?.iso, datum: info.name, axes: entry.axes ?? "EN",
            proj: CrsSiteProjection(m: entry.m, p: entry.p, ell: info.ell, unit: entry.unit ?? 1),
            gnssFrame: nil, datumOp: op, refH: referenceHeight, geoid: nil, calib: nil
        )
    }
}

public enum CrsHeightKind: String, Codable, Sendable {
    case ellipsoidal, orthometric, site
    case geoidMissing = "geoid_missing"
}

public struct CrsSitePoint: Equatable, Sendable {
    public var north: Double
    public var east: Double
    public var height: Double?
    public var heightKind: CrsHeightKind?
}

public struct SiteCrs: Sendable {
    public let definition: SiteCrsDefinition
    public let geoid: CrsGeoidGrid?
    private let el: CrsEllipsoid
    private let projection: any CrsProjection
    private let shift: [Double]?

    public var hasGeoid: Bool { geoid != nil }

    /// 現場合わせを外した同じ座標系。合わせ直す時に、前の合わせを重ねないために使う。
    public func withoutCalibration() throws -> SiteCrs {
        var plain = definition
        plain.calib = nil
        return try SiteCrs(plain, geoid: geoid)
    }

    public init(_ definition: SiteCrsDefinition, geoid: CrsGeoidGrid? = nil) throws {
        guard definition.schema == SiteCrsDefinition.schema else { throw CrsError("座標系の設定の形式が違います") }
        let j = definition.proj
        guard j.ell.count == 2 else { throw CrsError("楕円体の値がありません") }
        el = CrsEllipsoid(a: j.ell[0], inverseFlattening: j.ell[1])
        projection = try CrsProjections.make(method: j.m, parameters: j.p, ellipsoid: el)
        guard j.unit > 0.1, j.unit < 10 else { throw CrsError("単位が範囲外です") }
        shift = definition.datumOp?.p
        if let shift, shift.count != 7 || shift.contains(where: { !$0.isFinite }) { throw CrsError("測地系変換の値が7つありません") }
        if let refH = definition.refH, !refH.isFinite { throw CrsError("代表の高さが数ではありません") }
        self.geoid = try geoid?.checked()
        self.definition = definition
    }

    /// 測位値 → 現場の座標。ジオイドが要るのに無い・範囲外なら高さは nil（黙って楕円体高にしない）。
    public func forward(latitude: Double, longitude: Double, height: Double? = nil) -> CrsSitePoint? {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) < 90 else { return nil }
        var a = latitude, b = longitude
        if let shift {
            let x = CrsDatum.toEcef(latitude: latitude, longitude: longitude, height: definition.refH ?? height ?? 0, .wgs84)
            let q = CrsDatum.fromEcef(CrsDatum.wgs84ToLocal(x, shift), el)
            a = q.latitude
            b = q.longitude
        }
        guard let plane = projection.forward(latitude: a, longitude: b) else { return nil }
        var kind = CrsHeightKind.ellipsoidal
        var h = height
        if let measured = height, definition.geoid != nil {
            if let g = geoid?.height(latitude: latitude, longitude: longitude) {
                h = measured - g
                kind = .orthometric
            } else {
                h = nil
                kind = .geoidMissing
            }
        }
        var n = plane.north, e = plane.east
        if let calib = definition.calib {
            let r = calib.apply(n: n, e: e, h: h)
            n = r.north
            e = r.east
            h = r.height
            if h != nil, calib.vn > 0 { kind = .site }
        }
        return CrsSitePoint(north: n, east: e, height: h, heightKind: h != nil || kind == .geoidMissing ? kind : nil)
    }

    private func flatInverse(north: Double, east: Double) -> CrsGeo? {
        let p = definition.calib?.remove(north: north, east: east) ?? CrsPlane(north: north, east: east)
        guard let q = projection.inverse(north: p.north, east: p.east) else { return nil }
        guard let shift else { return q }
        let w = CrsDatum.fromEcef(CrsDatum.localToWgs84(CrsDatum.toEcef(latitude: q.latitude, longitude: q.longitude, height: 0, el), shift), .wgs84)
        return CrsGeo(latitude: w.latitude, longitude: w.longitude)
    }

    /// 現場の座標 → 測位の緯度経度。`height` はその場所の楕円体高（代表の高さ refH があればそちらを使う）。
    public func inverse(north: Double, east: Double, height: Double = 0) -> CrsGeo? {
        guard north.isFinite, east.isFinite, let base = flatInverse(north: north, east: east) else { return nil }
        guard shift != nil else { return base }
        var a = base.latitude, b = base.longitude
        for _ in 0..<3 {
            guard let f = forward(latitude: a, longitude: b, height: height), let c = flatInverse(north: f.north, east: f.east) else { return nil }
            a += base.latitude - c.latitude
            b += crsWrapDegrees(base.longitude - c.longitude)
        }
        return CrsGeo(latitude: a, longitude: b)
    }
}

/// 日本の平面直角（1〜19）の現場の標高。系の番号も式も変えず、国のジオイドだけを足す。
/// 広く動く現場では、切り出しが増えていく。
public struct SiteHeights: Codable, Equatable, Sendable {
    public var geoid: CrsGeoidRef
    public var grids: [CrsGeoidGrid]

    public init(geoid: CrsGeoidRef, grids: [CrsGeoidGrid]) {
        self.geoid = geoid
        self.grids = grids
    }

    /// ジオイド高。持っている範囲の外は nil。
    public func undulation(latitude: Double, longitude: Double) -> Double? {
        for grid in grids {
            if let height = grid.height(latitude: latitude, longitude: longitude) { return height }
        }
        return nil
    }
}

/// 系番号（1〜19）と同じ所で、世界の座標系も番号で引けるようにする。
/// 1000万以上=現場の座標系。知らない番号は nil のまま（違う座標を黙って出さない）。
public enum WorldCrsRegistry {
    private final class Table: @unchecked Sendable {
        let lock = NSLock()
        var sites: [Int: SiteCrs] = [:]
        func with<T>(_ body: (inout [Int: SiteCrs]) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(&sites)
        }
    }

    private static let table = Table()

    public static func register(_ site: SiteCrs) throws {
        guard site.definition.id >= SiteCrsDefinition.firstID else { throw CrsError("現場の座標系の番号が正しくありません") }
        table.with { $0[site.definition.id] = site }
    }

    public static func find(_ id: Int) -> SiteCrs? {
        guard id >= SiteCrsDefinition.firstID else { return nil }
        return table.with { $0[id] }
    }

    static func clear() {
        table.with { $0 = [:] }
        heights = nil
    }

    private final class Held: @unchecked Sendable {
        let lock = NSLock()
        var heights: SiteHeights?
    }

    private static let held = Held()

    /// 開いている現場の標高。日本の平面直角の現場でだけ使う。
    public static var heights: SiteHeights? {
        get {
            held.lock.lock()
            defer { held.lock.unlock() }
            return held.heights
        }
        set {
            held.lock.lock()
            defer { held.lock.unlock() }
            held.heights = newValue
        }
    }

    /// 測った楕円体高から、標高か現場の高さを出す。決めていない・範囲の外は nil（黙って楕円体高にしない）。
    public static func siteHeight(zone: Int, latitude: Double, longitude: Double, ellipsoidal: Double?) -> (meters: Double, kind: CrsHeightKind)? {
        guard let ellipsoidal, ellipsoidal.isFinite else { return nil }
        if zone < SiteCrsDefinition.firstID {
            return heights?.undulation(latitude: latitude, longitude: longitude).map { (ellipsoidal - $0, .orthometric) }
        }
        guard let point = find(zone)?.forward(latitude: latitude, longitude: longitude, height: ellipsoidal),
              let height = point.height, let kind = point.heightKind, kind == .orthometric || kind == .site else { return nil }
        return (height, kind)
    }

    /// 今ある番号と重ならない新しい番号。Android と同じ 32bit に収める。
    public static func newID() -> Int {
        while true {
            let id = Int.random(in: SiteCrsDefinition.firstID..<Int(Int32.max))
            if find(id) == nil { return id }
        }
    }

    /// 画面用。1〜19 は「7系」、それ以外は座標系の名前。
    public static func label(_ id: Int) -> String {
        PlaneRectangular.zone(id)?.label ?? find(id)?.definition.name ?? "不明な座標系"
    }
}

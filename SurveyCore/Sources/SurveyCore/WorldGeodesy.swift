import Foundation

/// 世界の座標系の計算。サーバーの geodesy.py・Android の WorldGeodesy.kt と同じ決まりで、共通の問題集で照合する。
/// 緯度経度は度（グリニッジ基準）、長さはすべて m、N=北・E=東。フィート等は表示と入出力の時だけ換算する。
/// 日本の平面直角1〜19系はここを通さず、いままでの `PlaneRectangular` の式を使う。
public struct CrsError: LocalizedError, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

func crsRad(_ d: Double) -> Double { d * .pi / 180 }
func crsDeg(_ r: Double) -> Double { r * 180 / .pi }
func crsMod(_ x: Double, _ m: Double) -> Double {
    let r = x.truncatingRemainder(dividingBy: m)
    return r < 0 ? r + m : r
}
func crsWrapRadians(_ x: Double) -> Double { remainder(x, 2 * .pi) }
func crsWrapDegrees(_ x: Double) -> Double { crsMod(x + 540, 360) - 180 }

public struct CrsEllipsoid: Equatable, Sendable {
    public var a: Double
    public var inverseFlattening: Double
    public init(a: Double, inverseFlattening: Double) {
        self.a = a
        self.inverseFlattening = inverseFlattening
    }

    var f: Double { inverseFlattening == 0 ? 0 : 1 / inverseFlattening }
    var e2: Double { f * (2 - f) }
    var e: Double { e2.squareRoot() }
    public static let wgs84 = CrsEllipsoid(a: 6_378_137, inverseFlattening: 298.257223563)
}

public struct CrsPlane: Equatable, Sendable {
    public var north: Double
    public var east: Double
    public init(north: Double, east: Double) {
        self.north = north
        self.east = east
    }

    var finite: CrsPlane? { north.isFinite && east.isFinite ? self : nil }
}

public struct CrsGeo: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    var finite: CrsGeo? { latitude.isFinite && longitude.isFinite ? self : nil }
}

private func psi(_ phi: Double, _ e: Double) -> Double { asinh(tan(phi)) - e * atanh(e * sin(phi)) }

/// 等長緯度から緯度へ。
private func phiOf(_ psi: Double, _ e: Double) -> Double {
    var p = atan(sinh(psi))
    for _ in 0..<30 {
        let next = atan(sinh(psi + e * atanh(e * sin(p))))
        if abs(next - p) < 1e-15 { return next }
        p = next
    }
    return p
}

public protocol CrsProjection: Sendable {
    /// 使えない場所（中央子午線から遠すぎる等）は nil。
    func forward(latitude: Double, longitude: Double) -> CrsPlane?
    func inverse(north: Double, east: Double) -> CrsGeo?
}

public enum CrsProjections {
    private static let need: [String: [String]] = [
        "tm": ["lat0", "lon0", "k0", "fe", "fn"],
        "lcc1": ["lat0", "lon0", "k0", "fe", "fn"],
        "lcc2": ["lat0", "lon0", "sp1", "sp2", "fe", "fn"],
        "sterea": ["lat0", "lon0", "k0", "fe", "fn"],
        "omercA": ["lat0", "lon0", "az", "gamma", "k0", "fe", "fn"],
        "omercB": ["lat0", "lon0", "az", "gamma", "k0", "fe", "fn"]
    ]

    public static func make(method: String, parameters: [String: Double], ellipsoid: CrsEllipsoid) throws -> any CrsProjection {
        guard let keys = need[method] else { throw CrsError("対応していない投影です: \(method.prefix(40))") }
        for key in keys {
            guard let value = parameters[key], value.isFinite else { throw CrsError("\(key) が数ではありません") }
        }
        let rf = ellipsoid.inverseFlattening
        guard ellipsoid.a > 6.3e6, ellipsoid.a < 6.4e6, rf == 0 || (rf > 280 && rf < 310) else { throw CrsError("楕円体の値が範囲外です") }
        let p = parameters
        let k0 = keys.contains("k0") ? p["k0"]! : 1
        let lat0 = p["lat0"]!
        guard abs(lat0) <= 90, k0 > 0.5, k0 < 2 else { throw CrsError("投影の値が範囲外です") }
        if method.hasPrefix("lcc") {
            let first = method == "lcc2" ? p["sp1"]! : lat0
            let second = method == "lcc2" ? p["sp2"]! : lat0
            if abs(first + second) < 1e-9 { throw CrsError("投影の値が範囲外です") }
        }
        switch method {
        case "tm": return TransverseMercator(ellipsoid, p)
        case "lcc1": return LambertConic(ellipsoid, p, two: false)
        case "lcc2": return LambertConic(ellipsoid, p, two: true)
        case "sterea": return ObliqueStereographic(ellipsoid, p)
        default: return HotineOblique(ellipsoid, p, variantB: method == "omercB")
        }
    }
}

/// 横メルカトル。Krüger の級数を n の6次まで。
private struct TransverseMercator: CrsProjection {
    let e: Double, l0: Double, fe: Double, fn: Double, radius: Double
    let alpha: [Double], beta: [Double]
    var x0 = 0.0

    init(_ el: CrsEllipsoid, _ p: [String: Double]) {
        e = el.e
        l0 = crsRad(p["lon0"]!)
        fe = p["fe"]!
        fn = p["fn"]!
        let n = el.f / (2 - el.f)
        let n2 = n * n, n3 = n2 * n, n4 = n2 * n2, n5 = n4 * n, n6 = n3 * n3
        radius = el.a / (1 + n) * (1 + n2 / 4 + n4 / 64 + n6 / 256) * p["k0"]!
        // 型推論が重くならないように、項ごとの係数の表から足す。
        func sum(_ terms: [(Double, Double)]) -> Double { terms.reduce(0) { $0 + $1.0 * $1.1 } }
        alpha = [
            sum([(1.0 / 2, n), (-2.0 / 3, n2), (5.0 / 16, n3), (41.0 / 180, n4), (-127.0 / 288, n5), (7891.0 / 37800, n6)]),
            sum([(13.0 / 48, n2), (-3.0 / 5, n3), (557.0 / 1440, n4), (281.0 / 630, n5), (-1983433.0 / 1935360, n6)]),
            sum([(61.0 / 240, n3), (-103.0 / 140, n4), (15061.0 / 26880, n5), (167603.0 / 181440, n6)]),
            sum([(49561.0 / 161280, n4), (-179.0 / 168, n5), (6601661.0 / 7257600, n6)]),
            sum([(34729.0 / 80640, n5), (-3418889.0 / 1995840, n6)]),
            sum([(212378941.0 / 319334400, n6)])
        ]
        beta = [
            sum([(1.0 / 2, n), (-2.0 / 3, n2), (37.0 / 96, n3), (-1.0 / 360, n4), (-81.0 / 512, n5), (96199.0 / 604800, n6)]),
            sum([(1.0 / 48, n2), (1.0 / 15, n3), (-437.0 / 1440, n4), (46.0 / 105, n5), (-1118711.0 / 3870720, n6)]),
            sum([(17.0 / 480, n3), (-37.0 / 840, n4), (-209.0 / 4480, n5), (5569.0 / 90720, n6)]),
            sum([(4397.0 / 161280, n4), (-11.0 / 504, n5), (-830251.0 / 7257600, n6)]),
            sum([(4583.0 / 161280, n5), (-108847.0 / 3991680, n6)]),
            sum([(20648693.0 / 638668800, n6)])
        ]
        x0 = series(crsRad(p["lat0"]!), 0).0
    }

    private func series(_ phi: Double, _ dl: Double) -> (Double, Double) {
        let t = sinh(psi(phi, e)), c = cos(dl)
        let xi = atan2(t, c), eta = asinh(sin(dl) / hypot(t, c))
        var x = xi, y = eta
        for j in 1...6 {
            let k = Double(2 * j)
            x += alpha[j - 1] * sin(k * xi) * cosh(k * eta)
            y += alpha[j - 1] * cos(k * xi) * sinh(k * eta)
        }
        return (x, y)
    }

    func forward(latitude: Double, longitude: Double) -> CrsPlane? {
        let dl = crsWrapRadians(crsRad(longitude) - l0)
        guard abs(dl) <= crsRad(60) else { return nil }
        let (x, y) = series(crsRad(latitude), dl)
        return CrsPlane(north: fn + radius * (x - x0), east: fe + radius * y).finite
    }

    func inverse(north: Double, east: Double) -> CrsGeo? {
        let x = (north - fn) / radius + x0, y = (east - fe) / radius
        var xi = x, eta = y
        for j in 1...6 {
            let k = Double(2 * j)
            xi -= beta[j - 1] * sin(k * x) * cosh(k * y)
            eta -= beta[j - 1] * cos(k * x) * sinh(k * y)
        }
        let t = sin(xi) / hypot(sinh(eta), cos(xi))
        return CrsGeo(latitude: crsDeg(phiOf(asinh(t), e)), longitude: crsDeg(crsWrapRadians(l0 + atan2(sinh(eta), cos(xi))))).finite
    }
}

/// ランベルト正角円錐（標準緯線1本・2本）。
private struct LambertConic: CrsProjection {
    let e: Double, l0: Double, fe: Double, fn: Double, n: Double, big: Double, r0: Double

    init(_ el: CrsEllipsoid, _ p: [String: Double], two: Bool) {
        let e = el.e, e2 = el.e2
        func m(_ x: Double) -> Double { cos(x) / (1 - e2 * sin(x) * sin(x)).squareRoot() }
        let p1: Double, k: Double, n: Double
        if two {
            p1 = crsRad(p["sp1"]!)
            let p2 = crsRad(p["sp2"]!)
            k = 1
            n = abs(p1 - p2) < 1e-12 ? sin(p1) : (log(m(p1)) - log(m(p2))) / (psi(p2, e) - psi(p1, e))
        } else {
            p1 = crsRad(p["lat0"]!)
            k = p["k0"]!
            n = sin(p1)
        }
        self.e = e
        self.n = n
        l0 = crsRad(p["lon0"]!)
        fe = p["fe"]!
        fn = p["fn"]!
        big = el.a * k * m(p1) * exp(n * psi(p1, e)) / n
        r0 = big * exp(-n * psi(crsRad(p["lat0"]!), e))
    }

    func forward(latitude: Double, longitude: Double) -> CrsPlane? {
        let r = big * exp(-n * psi(crsRad(latitude), e))
        let t = n * crsWrapRadians(crsRad(longitude) - l0)
        return CrsPlane(north: fn + r0 - r * cos(t), east: fe + r * sin(t)).finite
    }

    func inverse(north: Double, east: Double) -> CrsGeo? {
        var x = east - fe, y = r0 - (north - fn)
        if n < 0 {
            x = -x
            y = -y
        }
        let r = hypot(x, y) * (n > 0 ? 1 : -1)
        return CrsGeo(latitude: crsDeg(phiOf(-log(r / big) / n, e)), longitude: crsDeg(crsWrapRadians(l0 + atan2(x, y) / n))).finite
    }
}

/// 斜軸メルカトル（Hotine A・B）。マレーシア、スイス、アラスカ等。
private struct HotineOblique: CrsProjection {
    let e: Double, fe: Double, fn: Double, g: Double, b: Double, a: Double, logH: Double, g0: Double, l0: Double, uc: Double

    init(_ el: CrsEllipsoid, _ p: [String: Double], variantB: Bool) {
        let e2 = el.e2
        e = el.e
        fe = p["fe"]!
        fn = p["fn"]!
        g = crsRad(p["gamma"]!)
        let pc = crsRad(p["lat0"]!), az = p["az"]!, lc = crsRad(p["lon0"]!)
        let ac = crsRad(az), si = sin(pc), sg = pc >= 0 ? 1.0 : -1.0
        b = (1 + e2 * pow(cos(pc), 4) / (1 - e2)).squareRoot()
        a = el.a * b * p["k0"]! * (1 - e2).squareRoot() / (1 - e2 * si * si)
        let d = max(1, b * (1 - e2).squareRoot() / (cos(pc) * (1 - e2 * si * si).squareRoot()))
        let q = (d * d - 1).squareRoot()
        let f = d + q * sg
        logH = log(f) - b * psi(pc, el.e)
        let gg = (f - 1 / f) / 2
        g0 = asin(sin(ac) / d)
        l0 = lc - asin(max(-1, min(1, gg * tan(g0)))) / b
        uc = !variantB ? 0 : abs(abs(az) - 90) < 1e-9 ? a * (lc - l0) : a / b * atan2(q, cos(ac)) * sg
    }

    func forward(latitude: Double, longitude: Double) -> CrsPlane? {
        let lq = logH + b * psi(crsRad(latitude), e)
        let s = sinh(lq), w = b * crsWrapRadians(crsRad(longitude) - l0), v0 = sin(w)
        let uu = (-v0 * cos(g0) + s * sin(g0)) / cosh(lq)
        let v = -a * atanh(uu) / b
        let u = a * atan2(s * cos(g0) + v0 * sin(g0), cos(w)) / b - uc
        return CrsPlane(north: fn + u * cos(g) - v * sin(g), east: fe + v * cos(g) + u * sin(g)).finite
    }

    func inverse(north: Double, east: Double) -> CrsGeo? {
        let x = east - fe, y = north - fn
        let v = x * cos(g) - y * sin(g), u = y * cos(g) + x * sin(g) + uc
        let s = sinh(-b * v / a), w = b * u / a, v0 = sin(w)
        let uu = (v0 * cos(g0) + s * sin(g0)) / cosh(b * v / a)
        return CrsGeo(
            latitude: crsDeg(phiOf((atanh(uu) - logH) / b, e)),
            longitude: crsDeg(crsWrapRadians(l0 - atan2(s * cos(g0) - v0 * sin(g0), cos(w)) / b))
        ).finite
    }
}

/// 斜軸ステレオ（二重投影）。オランダ、ルーマニア等。
private struct ObliqueStereographic: CrsProjection {
    let e: Double, lat0: Double, lon0: Double, l0: Double, fe: Double, fn: Double, r2: Double, n: Double, lc: Double, c0: Double

    init(_ el: CrsEllipsoid, _ p: [String: Double]) {
        let e = el.e, e2 = el.e2
        self.e = e
        lat0 = p["lat0"]!
        lon0 = p["lon0"]!
        l0 = crsRad(lon0)
        fe = p["fe"]!
        fn = p["fn"]!
        let p0 = crsRad(lat0), si = sin(p0)
        r2 = 2 * p["k0"]! * el.a * (1 - e2).squareRoot() / (1 - e2 * si * si)
        n = (1 + e2 * pow(cos(p0), 4) / (1 - e2)).squareRoot()
        let x = tanh(n * psi(p0, e))
        lc = 0.5 * log((n + si) * (1 - x) / ((n - si) * (1 + x)))
        c0 = asin(tanh(n * psi(p0, e) + lc))
    }

    func forward(latitude: Double, longitude: Double) -> CrsPlane? {
        let c = asin(tanh(n * psi(crsRad(latitude), e) + lc))
        let l = n * crsWrapRadians(crsRad(longitude) - l0)
        let b = 1 + sin(c) * sin(c0) + cos(c) * cos(c0) * cos(l)
        return CrsPlane(north: fn + r2 * (sin(c) * cos(c0) - cos(c) * sin(c0) * cos(l)) / b, east: fe + r2 * cos(c) * sin(l) / b).finite
    }

    func inverse(north: Double, east: Double) -> CrsGeo? {
        let x = (east - fe) / r2, y = (north - fn) / r2
        let r = hypot(x, y)
        if r == 0 { return CrsGeo(latitude: lat0, longitude: lon0) }
        let k = 2 * atan(r)
        let c = asin(cos(k) * sin(c0) + y * sin(k) * cos(c0) / r)
        let l = atan2(x * sin(k), r * cos(c0) * cos(k) - y * sin(c0) * sin(k))
        return CrsGeo(latitude: crsDeg(phiOf((atanh(sin(c)) - lc) / n, e)), longitude: crsDeg(crsWrapRadians(l0 + l / n))).finite
    }
}

/// 測地系の変換。7値は「現地→WGS84」（m・秒・ppm、EPSG 9606 の符号）。
public enum CrsDatum {
    static func toEcef(latitude: Double, longitude: Double, height: Double, _ el: CrsEllipsoid) -> [Double] {
        let p = crsRad(latitude), l = crsRad(longitude)
        let n = el.a / (1 - el.e2 * sin(p) * sin(p)).squareRoot()
        return [(n + height) * cos(p) * cos(l), (n + height) * cos(p) * sin(l), (n * (1 - el.e2) + height) * sin(p)]
    }

    static func fromEcef(_ x: [Double], _ el: CrsEllipsoid) -> (latitude: Double, longitude: Double, height: Double) {
        let e2 = el.e2, r = hypot(x[0], x[1])
        var p = atan2(x[2], r * (1 - e2))
        for _ in 0..<20 {
            let n = el.a / (1 - e2 * sin(p) * sin(p)).squareRoot()
            let q = atan2(x[2] + e2 * n * sin(p), r)
            let done = abs(q - p) < 1e-15
            p = q
            if done { break }
        }
        let n = el.a / (1 - e2 * sin(p) * sin(p)).squareRoot()
        return (crsDeg(p), crsDeg(atan2(x[1], x[0])), r * cos(p) + x[2] * sin(p) - el.a * el.a / n)
    }

    private static func matrix(_ p: [Double]) -> [[Double]] {
        let s = Double.pi / 648_000
        let x = p[3] * s, y = p[4] * s, z = p[5] * s
        return [[1, -z, y], [z, 1, -x], [-y, x, 1]]
    }

    static func localToWgs84(_ x: [Double], _ p: [Double]) -> [Double] {
        let k = 1 + p[6] * 1e-6, m = matrix(p)
        return (0..<3).map { i in
            let turned = m[i][0] * x[0] + m[i][1] * x[1] + m[i][2] * x[2]
            return p[i] + k * turned
        }
    }

    /// 3×3 を厳密に解くので、往復で狂わない。
    static func wgs84ToLocal(_ x: [Double], _ p: [Double]) -> [Double] {
        let k = 1 + p[6] * 1e-6, m = matrix(p)
        let b = (0..<3).map { (x[$0] - p[$0]) / k }
        func det(_ q: [[Double]]) -> Double {
            let first = q[0][0] * (q[1][1] * q[2][2] - q[1][2] * q[2][1])
            let second = q[0][1] * (q[1][0] * q[2][2] - q[1][2] * q[2][0])
            let third = q[0][2] * (q[1][0] * q[2][1] - q[1][1] * q[2][0])
            return first - second + third
        }
        let d = det(m)
        return (0..<3).map { c in
            var q = m
            for i in 0..<3 { q[i][c] = b[i] }
            return det(q) / d
        }
    }
}

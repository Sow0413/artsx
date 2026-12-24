import Foundation

/// 項目ごとの「使える・使えない」。status は yes / no / pending / unknown。
public struct CrsStatus: Codable, Equatable, Sendable {
    public var status: String
    public var note: String?
    public var source: String?
    public var count: Int?
    public var accM: Double?
    public var ids: [String]?
    public var names: [String]?

    public var label: String {
        switch status {
        case "yes": return "あり"
        case "no": return "なし"
        case "pending": return "許諾待ち"
        default: return "未確認"
        }
    }
}

public struct CrsCountry: Codable, Equatable, Sendable {
    public var ja: String
    public var en: String
    public var sha256: String?
    public var bytes: Int?
    public var count: Int?
    /// crs=座標系、datum=測地系の変換、geoid=国のジオイド、dist=配布の条件。
    public var status: [String: CrsStatus]?

    /// 国の座標系が無い国も UTM では測れる。
    public var onlyUtm: Bool { status?["crs"]?.status != "yes" }
}

/// 国別の表。端末は最初にこれだけを取り、国の中身は選んだ時に取る。
public struct CrsIndex: Codable, Equatable, Sendable {
    public static let schema = "artsx-crs-index/1"
    public var schema: String
    public var version: String
    public var source: String?
    public var owner: String?
    public var countries: [String: CrsCountry]

    public static func parse(_ data: Data) throws -> CrsIndex {
        let index = try JSONDecoder().decode(CrsIndex.self, from: data)
        guard index.schema == schema else { throw CrsError("国別の表の形式が違います") }
        return index
    }
}

public struct CrsGeoidInfo: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var country: String?
    /// このジオイドの高さの基準になる測地系。補正の測地系と違うと高さがずれる国がある。
    public var frame: String?
    public var license: String?
    public var owner: String?
    public var sha256: String?
    public var area: [Double]?
    /// 公式の配布元が1点ずつしか答えない国で、一度に取れる広さ(現場からの km)。普通の国は無い。
    public var radiusKm: Double?

    public init(id: String, name: String, country: String? = nil, frame: String? = nil, license: String? = nil,
                owner: String? = nil, sha256: String? = nil, area: [Double]? = nil, radiusKm: Double? = nil) {
        self.id = id
        self.name = name
        self.country = country
        self.frame = frame
        self.license = license
        self.owner = owner
        self.sha256 = sha256
        self.area = area
        self.radiusKm = radiusKm
    }

    func contains(latitude: Double, longitude: Double) -> Bool {
        guard let area, area.count == 4, latitude >= area[1], latitude <= area[3] else { return false }
        return area[2] - area[0] >= 359 || crsMod(longitude - area[0], 360) <= crsMod(area[2] - area[0], 360)
    }
}

public struct CrsGeoidIndex: Codable, Equatable, Sendable {
    public static let schema = "artsx-geoid-index/1"
    public var schema: String
    public var geoids: [CrsGeoidInfo]

    public static func parse(_ data: Data) throws -> CrsGeoidIndex {
        let index = try JSONDecoder().decode(CrsGeoidIndex.self, from: data)
        guard index.schema == schema else { throw CrsError("ジオイドの一覧の形式が違います") }
        return index
    }

    /// その場所で使えるジオイド。国のものを先、世界モデルを後に出す。
    public func candidates(iso: String?, latitude: Double, longitude: Double) -> [CrsGeoidInfo] {
        let found = geoids.filter { $0.contains(latitude: latitude, longitude: longitude) }
        return found.filter { $0.country == iso && $0.country != "world" } + found.filter { $0.country == "world" }
    }
}

/// 国のデータをどこから出したか。
public enum CrsPackOrigin: Sendable { case server, saved, bundled }

/// 座標系データの置き場。国の分だけをサーバーから取って保存し、圏外では保存済み → 同梱（日本）の順で使う。
/// 届いたデータは表の sha256 と照らし、合わない物は採らない。
public final class CrsLibrary: @unchecked Sendable {
    /// 状態コードと本文。通信できなければ 0。
    public typealias Download = @Sendable (_ path: String, _ etag: String?) async -> (Int, Data)

    private let folder: URL
    private let download: Download
    /// 準備中の返事のあと、聞き直すまでの時間。
    private let retryNanoseconds: UInt64
    private let lock = NSLock()
    private var heldIndex: CrsIndex?
    private var heldGeoids: CrsGeoidIndex?

    public static let borders: CrsBorders = {
        // 同梱のデータ。試験で読めることを確かめている。
        guard let borders = try? CrsBorders(Data(WorldCrsBundled.borders.utf8)) else { fatalError("同梱の国境データが壊れています") }
        return borders
    }()

    public init(folder: URL, retryNanoseconds: UInt64 = 1_000_000_000, download: @escaping Download) {
        self.folder = folder
        self.retryNanoseconds = retryNanoseconds
        self.download = download
        heldIndex = (try? Data(contentsOf: folder.appendingPathComponent("index.json"))).flatMap { try? CrsIndex.parse($0) }
        heldGeoids = (try? Data(contentsOf: folder.appendingPathComponent("geoids.json"))).flatMap { try? CrsGeoidIndex.parse($0) }
    }

    public static func defaultFolder() -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return root.appendingPathComponent("crs", isDirectory: true)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public var index: CrsIndex? { locked { heldIndex } }
    public var geoids: CrsGeoidIndex? { locked { heldGeoids } }

    /// 測位した場所から国の候補を出す。通信は要らない。
    public func locate(latitude: Double, longitude: Double) -> [CrsCountryHit] {
        Self.borders.locate(latitude: latitude, longitude: longitude)
    }

    /// 国名で探す。日本語・英語・2文字の国コード。空なら全部。
    public func search(_ text: String) -> [(iso: String, country: CrsCountry)] {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let borders = Self.borders
        let all = index?.countries ?? Dictionary(uniqueKeysWithValues: borders.codes.map {
            ($0, CrsCountry(ja: borders.japaneseName($0), en: borders.englishName($0)))
        })
        return all
            .filter { key.isEmpty || $0.value.ja.contains(key) || $0.value.en.lowercased().contains(key) || $0.key.lowercased() == key }
            .map { (iso: $0.key, country: $0.value) }
            .sorted { ($0.country.ja, $0.iso) < ($1.country.ja, $1.iso) }
    }

    public func savedCountries() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("packs").path)) ?? []
        return Set(files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) } + ["JP"]).sorted()
    }

    private func packFile(_ iso: String) throws -> URL {
        guard iso.count == 2, iso.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) else { throw CrsError("国の記号が正しくありません") }
        return folder.appendingPathComponent("packs/\(iso).json")
    }

    /// 端末にある国のデータ。無ければ nil。通信しない。
    public func local(_ iso: String) throws -> (pack: CrsPack, origin: CrsPackOrigin)? {
        let file = try packFile(iso)
        if let data = try? Data(contentsOf: file), let pack = try? CrsPack.parse(data), pack.iso == iso { return (pack, .saved) }
        guard iso == "JP" else { return nil }
        return (try CrsPack.parse(Data(WorldCrsBundled.japan.utf8)), .bundled)
    }

    /// 国別の表とジオイドの一覧を取り直す。変わっていない・圏外なら今のまま。表が使えるなら true。
    @discardableResult
    public func refresh() async -> Bool {
        let (code, data) = await download("crs/countries", index?.version)
        if code == 200, let next = try? CrsIndex.parse(data) {
            locked { heldIndex = next }
            write(data, to: folder.appendingPathComponent("index.json"))
        }
        let (geoidCode, geoidData) = await download("crs/geoids", nil)
        if geoidCode == 200, let next = try? CrsGeoidIndex.parse(geoidData) {
            locked { heldGeoids = next }
            write(geoidData, to: folder.appendingPathComponent("geoids.json"))
        }
        return index != nil
    }

    /// 国のデータを取って保存する。圏外・不一致なら端末にある分を返す。どこにも無ければ nil（UTM だけ使える）。
    public func country(_ iso: String) async throws -> (pack: CrsPack, origin: CrsPackOrigin)? {
        let here = try local(iso)
        let file = try packFile(iso)
        let expected = index?.countries[iso]?.sha256 ?? ""
        let saved = (try? Data(contentsOf: file)).map(SHA256.hex)
        if here != nil, !expected.isEmpty, saved == expected { return here }
        let (code, data) = await download("crs/countries/\(iso)", saved)
        guard code == 200, expected.isEmpty || SHA256.hex(data) == expected, let pack = try? CrsPack.parse(data), pack.iso == iso else { return here }
        write(data, to: file)
        return (pack, .server)
    }

    /// 使わない国を消す。確定した現場は値を自分で持つので影響しない。
    public func remove(_ iso: String) throws {
        try? FileManager.default.removeItem(at: packFile(iso))
    }

    /// 一覧にあるジオイド。無ければ nil。広さの限り（radiusKm）もここに書いてある。
    public func listedGeoid(_ id: String) -> CrsGeoidInfo? {
        geoids?.geoids.first { $0.id == id }
    }

    /// 現場の設定が持つジオイド。一覧の広さの限りを使って取る。一覧に無ければ id と名前だけで聞く。
    public func geoid(for ref: CrsGeoidRef, latitude: Double, longitude: Double) async -> CrsGeoidGrid? {
        if geoids == nil { await refresh() }
        let info = listedGeoid(ref.id) ?? CrsGeoidInfo(id: ref.id, name: ref.name)
        return await geoid(info, latitude: latitude, longitude: longitude)
    }

    /// 現場のまわりだけのジオイド。範囲は 0.1 度の刻みに広げて送る。取れなければ nil。
    public func geoid(_ info: CrsGeoidInfo, latitude: Double, longitude: Double, radiusKm: Int = 50) async -> CrsGeoidGrid? {
        guard info.id.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }) else { return nil }
        let dLat = Double(min(max(radiusKm, 5), 100)) / 111
        let dLon = min(dLat / max(cos(crsRad(latitude)), 0.05), 20)
        let south = max(floor((latitude - dLat) * 10) / 10, -90)
        let north = min(ceil((latitude + dLat) * 10) / 10, 90)
        let west = crsWrapDegrees(floor((longitude - dLon) * 10) / 10)
        let east = crsWrapDegrees(ceil((longitude + dLon) * 10) / 10)
        var query = String(format: "w=%.1f&s=%.1f&e=%.1f&n=%.1f", west, south, east, north)
        if let narrow = info.radiusKm {
            let a = min(max(narrow, 0.1), 100) / 111
            let o = min(a / max(cos(crsRad(latitude)), 0.05), 20)
            query = String(
                format: "w=%.3f&s=%.3f&e=%.3f&n=%.3f",
                crsWrapDegrees(floor((longitude - o) * 1000) / 1000), max(floor((latitude - a) * 1000) / 1000, -90),
                crsWrapDegrees(ceil((longitude + o) * 1000) / 1000), min(ceil((latitude + a) * 1000) / 1000, 90)
            )
        }
        let path = "crs/geoids/\(info.id)/clip?\(query)"
        var (code, data) = await download(path, nil)
        // 配布元が1点ずつ答える国は、集め終わるまで 503（準備中）が返る。聞き直すと続きから進む。
        var left = info.radiusKm == nil ? 0 : 5
        while code == 503, left > 0, !Task.isCancelled {
            left -= 1
            try? await Task.sleep(nanoseconds: retryNanoseconds)
            (code, data) = await download(path, nil)
        }
        guard code == 200, let grid = try? JSONDecoder().decode(CrsGeoidGrid.self, from: data).checked(),
              grid.height(latitude: latitude, longitude: longitude) != nil else { return nil }
        return grid
    }

    private func write(_ data: Data, to file: URL) {
        // 残せなくても今回は使う。次に取り直す。
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

extension ArtsAccount {
    /// 座標系データなど、届いたバイトのまま照合する物を取る。通信できなければ 0。
    public func download(_ path: String, etag: String? = nil) async -> (Int, Data) {
        var headers: [String: String] = [:]
        if let me = identity { headers["Authorization"] = "Device \(me.deviceId) \(me.token)" }
        if let etag { headers["If-None-Match"] = "\"\(etag)\"" }
        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        let reply = try? await http.exchange(method: "GET", url: root + "\(ArtsServer.fieldPath)/v1/\(path)", headers: headers, body: nil)
        return reply ?? (0, Data())
    }
}

/// 確定した現場の座標系。設定は project.json に、ジオイドの切り出しは現場のフォルダに置く。圏外でもそのまま開ける。
public enum SiteCrsStore {
    private static func folder(_ directory: URL) -> URL { directory.appendingPathComponent("座標系", isDirectory: true) }
    private static func geoidFile(_ directory: URL, id: Int) -> URL { folder(directory).appendingPathComponent("ジオイド_\(id).json") }
    private static func definitionFile(_ directory: URL, id: Int) -> URL { folder(directory).appendingPathComponent("定義_\(id).json") }

    /// 利用者が確認して確定した時だけ呼ぶ。GPS の位置が変わっても自動では呼ばない。
    /// 変えるたびに新しい番号になるので、前の番号で残した記録が違う座標に化けない。
    public static func confirm(_ project: SurveyProject, definition: SiteCrsDefinition, geoid: CrsGeoidGrid?, directory: URL) throws -> SurveyProject {
        if definition.geoid != nil, geoid == nil { throw CrsError("ジオイドのデータがありません") }
        let site = try SiteCrs(definition, geoid: geoid)
        try FileManager.default.createDirectory(at: folder(directory), withIntermediateDirectories: true)
        if let geoid {
            try JSONEncoder().encode(geoid).write(to: geoidFile(directory, id: definition.id), options: .atomic)
        }
        try JSONEncoder().encode(definition).write(to: definitionFile(directory, id: definition.id), options: .atomic)
        try WorldCrsRegistry.register(site)
        var next = project
        next.zone = definition.id
        next.crs = definition
        return next
    }

    /// 現場の一覧を読む時に呼ぶ。前に確定した座標系も登録し、その番号で残した図面の合わせなどを読めるようにする。
    /// 壊れた設定は登録しない（違う座標を出さず、座標が出ない状態で止まる）。
    public static func activate(_ project: SurveyProject, directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(directory), includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("定義_") {
            guard let data = try? Data(contentsOf: file), let definition = try? JSONDecoder().decode(SiteCrsDefinition.self, from: data) else { continue }
            if definition.id != project.crs?.id { register(definition, directory: directory) }
        }
        if let definition = project.crs { register(definition, directory: directory) }
    }

    private static func register(_ definition: SiteCrsDefinition, directory: URL) {
        if let current = WorldCrsRegistry.find(definition.id), current.definition == definition, definition.geoid == nil || current.hasGeoid { return }
        var geoid: CrsGeoidGrid?
        if definition.geoid != nil, let data = try? Data(contentsOf: geoidFile(directory, id: definition.id)) {
            geoid = try? JSONDecoder().decode(CrsGeoidGrid.self, from: data).checked()
        }
        if let site = try? SiteCrs(definition, geoid: geoid) { try? WorldCrsRegistry.register(site) }
    }

    private static func heightsFile(_ directory: URL) -> URL { folder(directory).appendingPathComponent("標高.json") }

    /// 日本の平面直角の現場で使う標高のデータ。決めていない・壊れている時は nil。
    public static func heights(_ directory: URL) -> SiteHeights? {
        guard let data = try? Data(contentsOf: heightsFile(directory)), let held = try? JSONDecoder().decode(SiteHeights.self, from: data),
              held.grids.allSatisfy({ (try? $0.checked()) != nil }) else { return nil }
        return held
    }

    /// nil なら外す。
    public static func saveHeights(_ heights: SiteHeights?, directory: URL) throws {
        let file = heightsFile(directory)
        guard let heights else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: folder(directory), withIntermediateDirectories: true)
        try JSONEncoder().encode(heights).write(to: file, options: .atomic)
    }

    /// 保存する前に、系の番号と設定の中身をそろえる。日本の系へ戻した現場には残さない。
    static func aligned(_ project: SurveyProject) -> SurveyProject {
        guard project.crs != nil || (project.zone ?? 0) >= SiteCrsDefinition.firstID else { return project }
        var next = project
        if let zone = project.zone, zone >= SiteCrsDefinition.firstID {
            if zone != project.crs?.id, let site = WorldCrsRegistry.find(zone) { next.crs = site.definition }
        } else {
            next.crs = nil
        }
        return next
    }
}

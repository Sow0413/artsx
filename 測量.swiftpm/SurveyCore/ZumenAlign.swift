import Foundation

/// 図面の位置合わせ（F-54）。画面の流れはウィザード仕様、口の形は本番の API。
public enum ZumenAlignCopy {
    public static let button = "図面の位置を合わせる"
    public static let reading = "図面を読んでいます"
    public static let readingHint = "大きい図面では数分かかります。この画面を閉じても、読み取りは続きます。"
    public static let placePrefecture = "工事の場所の県を選んでください。"
    public static func placeTown(_ prefecture: String) -> String { "\(prefecture)の市町村を選んでください。" }
    public static let useHere = "この位置で使う"
    public static let notMatching = "合っていない"
    public static let remembered = "この位置を覚えました"
    public static let worldDatum = "世界測地系"
    public static let oldDatum = "日本測地系"
    public static let unknownDatum = "分からない"
    public static let measured = "現地で測った点"
    public static let needFix = "今はFIXではありません。FIXになると測れます。"
    public static let fieldUnchanged = "ここで測っても、図面の位置は変わりません。"
    public static let noPlace = "この図面だけでは、地図のどこに置くか分かりませんでした。"
    public static let addPoints = "座標データを足す"
    public static let noPoints = "持っていない（現地で測る）"
    public static let layers = "非表示のレイヤー"
    public static let checkTitle = "現地に入る前の確認"
    public static let fieldTitle = "現地で確かめる"
}

public struct ZumenLayer: Equatable, Sendable, Identifiable {
    public var id: String { na }
    public var na: String
    public var jotai: String
    public var kazu: Int
    public var yakuwari: String

    public init(na: String, jotai: String = "", kazu: Int = 0, yakuwari: String = "分からない") {
        self.na = na
        self.jotai = jotai
        self.kazu = kazu
        self.yakuwari = yakuwari
    }

    public var hidden: Bool { !jotai.isEmpty && kazu > 0 }
}

public struct ZumenInside: Equatable, Sendable {
    public var sou: [ZumenLayer]
    public var left: [String]
    public var kijunWariai: Double?

    public init(sou: [ZumenLayer] = [], left: [String] = [], kijunWariai: Double? = nil) {
        self.sou = sou
        self.left = left
        self.kijunWariai = kijunWariai
    }

    public var hidden: [ZumenLayer] { sou.filter(\.hidden).sorted { $0.kazu > $1.kazu } }
}

public struct ZumenEvidence: Equatable, Sendable {
    public var nani: String
    public var kekka: String
    public var bun: String
    public var oita: Bool
    public var ichibu: Bool
    public var hanareta: Int

    public init(nani: String, kekka: String, bun: String, oita: Bool = false, ichibu: Bool = false, hanareta: Int = 0) {
        self.nani = nani
        self.kekka = kekka
        self.bun = bun
        self.oita = oita
        self.ichibu = ichibu
        self.hanareta = hanareta
    }

    public var partly: String { ichibu ? "（一部だけ合わない）" : "" }
}

public struct ZumenAim: Equatable, Sendable {
    public var ten: String?
    public var north: Double
    public var east: Double
    public var drawingX: Double?
    public var drawingY: Double?

    public init(ten: String?, north: Double, east: Double, drawingX: Double? = nil, drawingY: Double? = nil) {
        self.ten = ten
        self.north = north
        self.east = east
        self.drawingX = drawingX
        self.drawingY = drawingY
    }
}

public struct ZumenCheck: Equatable, Sendable {
    public var matome: String
    public var terashita: [ZumenEvidence]
    public var mada: [String]
    public var sokuru: [ZumenAim]
    public var shirase: [String]
    public var nozoku: [String]
    public var yokeru: [[Double]]

    public init(
        matome: String = "",
        terashita: [ZumenEvidence] = [],
        mada: [String] = [],
        sokuru: [ZumenAim] = [],
        shirase: [String] = [],
        nozoku: [String] = [],
        yokeru: [[Double]] = []
    ) {
        self.matome = matome
        self.terashita = terashita
        self.mada = mada
        self.sokuru = sokuru
        self.shirase = shirase
        self.nozoku = nozoku
        self.yokeru = yokeru
    }

    public var trouble: [ZumenEvidence] { terashita.filter { $0.kekka == "合わない" } }
}

public struct ZumenFrame: Equatable, Sendable, Identifiable {
    public var id: String { key }
    public var zumen: Int
    public var na: String
    public var ban: Int
    public var waku: String?
    public var shurui: String
    public var kiku: String?
    public var riyuu: String
    public var kei: Int?
    public var ichi: Int?
    public var ima: Int?
    public var kakutei: Bool
    public var houhou: String?
    public var tsukatta: Int
    public var saidaiZureMm: Double?
    public var mikomiZureM: Double?
    public var chui: [String]
    public var chiisai: Bool
    public var kakunin: ZumenCheck?

    public init(
        zumen: Int,
        na: String,
        ban: Int = 1,
        waku: String? = nil,
        shurui: String = "分からない",
        kiku: String? = nil,
        riyuu: String = "",
        kei: Int? = nil,
        ichi: Int? = nil,
        ima: Int? = nil,
        kakutei: Bool = false,
        houhou: String? = nil,
        tsukatta: Int = 0,
        saidaiZureMm: Double? = nil,
        mikomiZureM: Double? = nil,
        chui: [String] = [],
        chiisai: Bool = false,
        kakunin: ZumenCheck? = nil
    ) {
        self.zumen = zumen
        self.na = na
        self.ban = ban
        self.waku = waku
        self.shurui = shurui
        self.kiku = kiku
        self.riyuu = riyuu
        self.kei = kei
        self.ichi = ichi
        self.ima = ima
        self.kakutei = kakutei
        self.houhou = houhou
        self.tsukatta = tsukatta
        self.saidaiZureMm = saidaiZureMm
        self.mikomiZureM = mikomiZureM
        self.chui = chui
        self.chiisai = chiisai
        self.kakunin = kakunin
    }

    public var key: String { "\(zumen)/\(waku ?? "")" }
    public var skipped: Bool { shurui == "置かない" || shurui == "位置図" || waku == nil || scrap }
    public var scrap: Bool { chiisai && ichi == nil }
    public var placed: Bool { ichi != nil && !skipped }

    public var reason: String {
        if riyuu.hasPrefix("国家座標でも、"), riyuu.hasSuffix("でも置けません") {
            return ZumenAlignCopy.noPlace
        }
        return riyuu
    }

    public func label(among frames: [ZumenFrame]) -> String {
        if let waku, !waku.isEmpty, frames.filter({ $0.zumen == zumen }).count >= 2 {
            return "\(na)　\(waku)"
        }
        return na
    }
}

public struct ZumenFrames: Equatable, Sendable {
    public var waku: [ZumenFrame]
    public var zumen: [String: ZumenInside]

    public init(waku: [ZumenFrame] = [], zumen: [String: ZumenInside] = [:]) {
        self.waku = waku
        self.zumen = zumen
    }
}

public struct ZumenLines: Equatable, Sendable {
    public var sen: [[Double]]
    public var en: [[Double]]
    public var ten: [(name: String, x: Double, y: Double)]
    public var habuita: Int

    public init(sen: [[Double]] = [], en: [[Double]] = [], ten: [(name: String, x: Double, y: Double)] = [], habuita: Int = 0) {
        self.sen = sen
        self.en = en
        self.ten = ten
        self.habuita = habuita
    }

    public static func == (lhs: ZumenLines, rhs: ZumenLines) -> Bool {
        lhs.sen == rhs.sen && lhs.en == rhs.en && lhs.habuita == rhs.habuita
            && lhs.ten.map(\.name) == rhs.ten.map(\.name)
            && lhs.ten.map(\.x) == rhs.ten.map(\.x)
            && lhs.ten.map(\.y) == rhs.ten.map(\.y)
    }
}

public struct ZumenFit: Equatable, Sendable {
    public var ichi: Int
    public var ima: Int?
    public var zureMm: [Double]
    public var hazure: [String]
    public var mikomiZureM: Double?
    public var chui: [String]

    public init(ichi: Int, ima: Int? = nil, zureMm: [Double] = [], hazure: [String] = [], mikomiZureM: Double? = nil, chui: [String] = []) {
        self.ichi = ichi
        self.ima = ima
        self.zureMm = zureMm
        self.hazure = hazure
        self.mikomiZureM = mikomiZureM
        self.chui = chui
    }
}

public struct ZumenVerdict: Equatable, Sendable {
    public var hantei: String
    public var bun: String
    public var zureMm: [Double]
    public var idouM: [Double]

    public init(hantei: String, bun: String, zureMm: [Double] = [], idouM: [Double] = []) {
        self.hantei = hantei
        self.bun = bun
        self.zureMm = zureMm
        self.idouM = idouM
    }
}

public struct ZumenPlace: Equatable, Sendable, Identifiable {
    public var id: Int { ichi }
    public var ichi: Int
    public var zumen: Int
    public var na: String
    public var ban: Int
    public var waku: String?
    public var kei: Int
    public var a: [Double]
    public var b: [Double]
    public var uragaeshi: Bool
    public var hani: [[Double]]
    public var atarashiiBanAri: Bool

    public init(
        ichi: Int,
        zumen: Int,
        na: String,
        ban: Int = 1,
        waku: String? = nil,
        kei: Int = 0,
        a: [Double] = [],
        b: [Double] = [],
        uragaeshi: Bool = false,
        hani: [[Double]] = [],
        atarashiiBanAri: Bool = false
    ) {
        self.ichi = ichi
        self.zumen = zumen
        self.na = na
        self.ban = ban
        self.waku = waku
        self.kei = kei
        self.a = a
        self.b = b
        self.uragaeshi = uragaeshi
        self.hani = hani
        self.atarashiiBanAri = atarashiiBanAri
    }

    public var hasTransform: Bool {
        a.count >= 2 && b.count >= 2 && (a[0] * a[0] + a[1] * a[1]) > 0
    }

    /// 地上(東+北i) = a×(x+yi)+b。uragaeshi なら y の符号を先に変える。
    public func ground(x: Double, y: Double) -> PlanarPoint? {
        guard hasTransform else { return nil }
        let v = uragaeshi ? -y : y
        return PlanarPoint(x: a[0] * x - a[1] * v + b[0], y: a[0] * v + a[1] * x + b[1])
    }

    /// ground の逆。地上の点が図面のどこか。
    public func drawing(east: Double, north: Double) -> PlanarPoint? {
        guard hasTransform else { return nil }
        let size = a[0] * a[0] + a[1] * a[1]
        let x = east - b[0]
        let y = north - b[1]
        let v = (a[0] * y - a[1] * x) / size
        return PlanarPoint(x: (a[0] * x + a[1] * y) / size, y: uragaeshi ? -v : v)
    }
}

public struct ZumenPack: Equatable, Sendable {
    public var katachi: Int
    public var genba: String
    public var han: String
    public var zumen: [ZumenPlace]
    public var kawariNashi: Bool

    public init(katachi: Int = 1, genba: String = "", han: String = "", zumen: [ZumenPlace] = [], kawariNashi: Bool = false) {
        self.katachi = katachi
        self.genba = genba
        self.han = han
        self.zumen = zumen
        self.kawariNashi = kawariNashi
    }
}

public struct ZumenAlignDraft: Equatable, Sendable, Codable {
    public var shichouson: String?
    public var sokuchi: String?
    public var hakatta: [String: [[Double]]]

    public init(shichouson: String? = nil, sokuchi: String? = nil, hakatta: [String: [[Double]]] = [:]) {
        self.shichouson = shichouson
        self.sokuchi = sokuchi
        self.hakatta = hakatta
    }
}

public enum ZumenJSON {
    public static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func int(_ raw: Any?) -> Int? {
        if let n = raw as? Int { return n }
        if let n = raw as? Double { return Int(n) }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    public static func double(_ raw: Any?) -> Double? {
        if let n = raw as? Double { return n }
        if let n = raw as? Int { return Double(n) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    public static func bool(_ raw: Any?) -> Bool {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        return false
    }

    public static func string(_ raw: Any?) -> String? {
        guard let text = raw as? String else { return nil }
        return text
    }

    public static func doubles(_ raw: Any?) -> [Double] {
        guard let items = raw as? [Any] else { return [] }
        return items.compactMap(double)
    }

    public static func rows(_ raw: Any?) -> [[Double]] {
        guard let items = raw as? [Any] else { return [] }
        return items.map(doubles)
    }
}

public enum ZumenAlignParse {
    public static func towns(_ data: Data) -> [String: [String]]? {
        guard let obj = ZumenJSON.object(data) else { return nil }
        var out: [String: [String]] = [:]
        for (key, value) in obj {
            out[key] = (value as? [Any])?.compactMap { $0 as? String } ?? []
        }
        return out
    }

    public static func nearTowns(_ data: Data) -> [String] {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return items.compactMap { $0 as? String }
    }

    public static func frames(_ data: Data) -> ZumenFrames? {
        guard let obj = ZumenJSON.object(data) else { return nil }
        let waku = (obj["waku"] as? [Any] ?? []).compactMap { item -> ZumenFrame? in
            guard let row = item as? [String: Any] else { return nil }
            return frame(row)
        }
        var insides: [String: ZumenInside] = [:]
        if let map = obj["zumen"] as? [String: Any] {
            for (key, value) in map {
                if let row = value as? [String: Any] {
                    insides[key] = inside(row)
                }
            }
        }
        return ZumenFrames(waku: waku, zumen: insides)
    }

    public static func frame(_ row: [String: Any]) -> ZumenFrame? {
        guard let zumen = ZumenJSON.int(row["zumen"]), let na = ZumenJSON.string(row["na"]) else { return nil }
        return ZumenFrame(
            zumen: zumen,
            na: na,
            ban: ZumenJSON.int(row["ban"]) ?? 1,
            waku: ZumenJSON.string(row["waku"]),
            shurui: ZumenJSON.string(row["shurui"]) ?? "分からない",
            kiku: ZumenJSON.string(row["kiku"]),
            riyuu: ZumenJSON.string(row["riyuu"]) ?? "",
            kei: ZumenJSON.int(row["kei"]),
            ichi: ZumenJSON.int(row["ichi"]),
            ima: ZumenJSON.int(row["ima"]),
            kakutei: ZumenJSON.bool(row["kakutei"]),
            houhou: ZumenJSON.string(row["houhou"]),
            tsukatta: ZumenJSON.int(row["tsukatta"]) ?? 0,
            saidaiZureMm: ZumenJSON.double(row["saidai_zure_mm"]),
            mikomiZureM: ZumenJSON.double(row["mikomi_zure_m"]),
            chui: ZumenReply.stringList(row["chui"]),
            chiisai: ZumenJSON.bool(row["chiisai"]),
            kakunin: (row["kakunin"] as? [String: Any]).flatMap(check)
        )
    }

    public static func inside(_ row: [String: Any]) -> ZumenInside {
        let sou = (row["sou"] as? [Any] ?? []).compactMap { item -> ZumenLayer? in
            guard let layer = item as? [String: Any], let na = ZumenJSON.string(layer["na"]) else { return nil }
            return ZumenLayer(
                na: na,
                jotai: ZumenJSON.string(layer["jotai"]) ?? "",
                kazu: ZumenJSON.int(layer["kazu"]) ?? 0,
                yakuwari: ZumenJSON.string(layer["yakuwari"]) ?? "分からない"
            )
        }
        var left: [String] = []
        if let omosa = row["omosa"] as? [String: Any], let breakdown = omosa["内訳"] as? [String: Any] {
            for kind in ["ハッチングと塗り", "立体", "画像と埋め込み"] {
                guard let pair = breakdown[kind] as? [Any], let count = ZumenJSON.double(pair.first), count > 0 else { continue }
                let size = pair.count > 1 ? ZumenJSON.double(pair[1]) : nil
                var text = "\(kind) \(Int(count))個"
                if let size, size >= 1 { text += "（\(Int(size))MB）" }
                left.append(text)
            }
        }
        return ZumenInside(sou: sou, left: left, kijunWariai: ZumenJSON.double(row["kijun_wariai"]))
    }

    public static func lines(_ data: Data) -> ZumenLines? {
        guard let obj = ZumenJSON.object(data) else { return nil }
        let ten = (obj["ten"] as? [Any] ?? []).compactMap { item -> (String, Double, Double)? in
            guard let row = item as? [Any], row.count >= 3,
                  let name = row[0] as? String,
                  let x = ZumenJSON.double(row[1]),
                  let y = ZumenJSON.double(row[2]) else { return nil }
            return (name, x, y)
        }
        return ZumenLines(
            sen: ZumenJSON.rows(obj["sen"]),
            en: ZumenJSON.rows(obj["en"]),
            ten: ten,
            habuita: ZumenJSON.int(obj["habuita"]) ?? 0
        )
    }

    public static func fit(_ data: Data) -> ZumenFit? {
        guard let obj = ZumenJSON.object(data), let ichi = ZumenJSON.int(obj["ichi"]) else { return nil }
        return ZumenFit(
            ichi: ichi,
            ima: ZumenJSON.int(obj["ima"]),
            zureMm: ZumenJSON.doubles(obj["zure_mm"]),
            hazure: ZumenReply.stringList(obj["hazure"]),
            mikomiZureM: ZumenJSON.double(obj["mikomi_zure_m"]),
            chui: ZumenReply.stringList(obj["chui"])
        )
    }

    public static func confirmIma(_ data: Data) -> Int? {
        ZumenJSON.int(ZumenJSON.object(data)?["ima"])
    }

    public static func checkReply(_ data: Data) -> (ZumenCheck, [ZumenVerdict])? {
        guard let obj = ZumenJSON.object(data) else { return nil }
        let check = (obj["kakunin"] as? [String: Any]).flatMap(Self.check) ?? ZumenCheck(matome: "座標データなどと照らした記録は、この図面にはありません。合わせるのに使った点とは別の点を現地で測ると、確かめられます")
        let genchi = (obj["genchi"] as? [Any] ?? []).compactMap { item -> ZumenVerdict? in
            guard let row = item as? [String: Any] else { return nil }
            return verdict(row)
        }
        return (check, genchi)
    }

    public static func check(_ row: [String: Any]) -> ZumenCheck {
        let terashita = (row["terashita"] as? [Any] ?? []).compactMap { item -> ZumenEvidence? in
            guard let ev = item as? [String: Any] else { return nil }
            return ZumenEvidence(
                nani: ZumenJSON.string(ev["nani"]) ?? "",
                kekka: ZumenJSON.string(ev["kekka"]) ?? "",
                bun: ZumenJSON.string(ev["bun"]) ?? "",
                oita: ZumenJSON.bool(ev["oita"]),
                ichibu: ZumenJSON.bool(ev["ichibu"]),
                hanareta: ZumenJSON.int(ev["hanareta"]) ?? 0
            )
        }
        return ZumenCheck(
            matome: ZumenJSON.string(row["matome"]) ?? "",
            terashita: terashita,
            mada: ZumenReply.stringList(row["mada"]),
            sokuru: aims(row["sokuru"]),
            shirase: ZumenReply.stringList(row["shirase"]),
            nozoku: ZumenReply.stringList(row["nozoku"]),
            yokeru: ZumenJSON.rows(row["yokeru"])
        )
    }

    public static func aimsReply(_ data: Data) -> [ZumenAim] {
        aims(ZumenJSON.object(data)?["sokuru"])
    }

    public static func aims(_ raw: Any?) -> [ZumenAim] {
        (raw as? [Any] ?? []).compactMap { item in
            guard let row = item as? [String: Any] else { return nil }
            // サーバーの測る点は X が北、Y が東。図面の座標は zu: [x, y]。
            let north = ZumenJSON.double(row["X"]) ?? 0
            let east = ZumenJSON.double(row["Y"]) ?? 0
            let zu = ZumenJSON.doubles(row["zu"])
            return ZumenAim(
                ten: ZumenJSON.string(row["ten"]),
                north: north,
                east: east,
                drawingX: zu.count >= 2 ? zu[0] : nil,
                drawingY: zu.count >= 2 ? zu[1] : nil
            )
        }
    }

    public static func verdict(_ data: Data) -> ZumenVerdict? {
        guard let obj = ZumenJSON.object(data) else { return nil }
        return verdict(obj)
    }

    public static func verdict(_ row: [String: Any]) -> ZumenVerdict? {
        guard let bun = ZumenJSON.string(row["bun"]) else { return nil }
        return ZumenVerdict(
            hantei: ZumenJSON.string(row["hantei"]) ?? "",
            bun: bun,
            zureMm: ZumenJSON.doubles(row["zure_mm"]),
            idouM: ZumenJSON.doubles(row["idou_m"])
        )
    }

    public static func pack(_ data: Data) -> ZumenPack? {
        guard let obj = ZumenJSON.object(data) else { return nil }
        if obj["kawari_nashi"] != nil {
            return ZumenPack(han: ZumenJSON.string(obj["han"]) ?? "", kawariNashi: true)
        }
        let places = (obj["zumen"] as? [Any] ?? []).compactMap { item -> ZumenPlace? in
            guard let row = item as? [String: Any], let ichi = ZumenJSON.int(row["ichi"]) else { return nil }
            return ZumenPlace(
                ichi: ichi,
                zumen: ZumenJSON.int(row["zumen"]) ?? ichi,
                na: ZumenJSON.string(row["na"]) ?? "",
                ban: ZumenJSON.int(row["ban"]) ?? 1,
                waku: ZumenJSON.string(row["waku"]),
                kei: ZumenJSON.int(row["kei"]) ?? 0,
                a: ZumenJSON.doubles(row["a"]),
                b: ZumenJSON.doubles(row["b"]),
                uragaeshi: ZumenJSON.bool(row["uragaeshi"]),
                hani: ZumenJSON.rows(row["hani"]),
                atarashiiBanAri: ZumenJSON.bool(row["atarashii_ban_ari"])
            )
        }
        return ZumenPack(
            katachi: ZumenJSON.int(obj["katachi"]) ?? 1,
            genba: ZumenJSON.string(obj["genba"]) ?? "",
            han: ZumenJSON.string(obj["han"]) ?? "",
            zumen: places
        )
    }
}

public enum ZumenAlignRoute {
    public static func waiting(_ frames: [ZumenFrame]) -> [ZumenFrame] {
        frames.filter { !$0.skipped && !$0.kakutei }
    }

    public static func ready(_ frames: [ZumenFrame]) -> [ZumenFrame] {
        waiting(frames).filter { $0.kiku == nil && $0.ichi != nil && ($0.kakunin?.trouble.isEmpty ?? true) }
    }

    /// 1枚だけなら一覧を出さず、その図面へ。置けていれば重ねて確かめる。
    public static func afterRead(_ frames: [ZumenFrame], fresh: Bool) -> ZumenFrame? {
        let rest = waiting(frames)
        guard rest.count == 1, fresh, frames.filter({ !$0.kakutei }).count == 1 else { return nil }
        return rest[0]
    }

    public static func needsDatum(_ frame: ZumenFrame) -> Bool {
        frame.houhou != ZumenAlignCopy.measured && frame.houhou?.hasPrefix("前の版") != true
    }

    public static func holdReason(
        frame: ZumenFrame,
        datum: String?,
        reason: String
    ) -> String? {
        if frame.houhou == ZumenAlignCopy.measured, frame.tsukatta < 3 {
            return "2点だけの位置は、まだ使えません。もう1点測ってください"
        }
        if frame.kakunin?.trouble.isEmpty == false, reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "合わない物があります。それでも使う時は、訳を書いてください"
        }
        if needsDatum(frame), datum == nil {
            return "上の「測地系」に答えてください"
        }
        if needsDatum(frame), datum == ZumenAlignCopy.oldDatum {
            return "日本測地系の図面は、まだ地図に置けません（約400mずれます）。世界測地系に直した図面か座標データを足してください"
        }
        if needsDatum(frame), datum == ZumenAlignCopy.unknownDatum {
            return "図面の注記に「世界測地系」「JGD2011」などが無いか見てください。無ければ「合っていない」から現地で測ると、確かめられます"
        }
        return nil
    }

    public static func facts(_ frame: ZumenFrame) -> [String] {
        var lines: [String] = []
        if let houhou = frame.houhou {
            lines.append("合わせ方: \(houhou == "図面の座標" ? "図面に書かれた座標" : houhou)")
        }
        if frame.tsukatta > 0 {
            lines.append("使った点: \(frame.tsukatta)点")
            if let mm = frame.saidaiZureMm {
                lines.append(String(format: "いちばん大きいずれ: %.0fmm", mm))
            }
        }
        if let meters = frame.mikomiZureM, meters >= 0.001 {
            lines.append(String(format: "図面の端で見込むずれ: 約%.0fcm", max(1.0, meters * 100)))
        }
        return lines
    }
}

public enum ZumenAlignDraw {
    public static func mapPaths(_ lines: ZumenLines) -> [GeographicPath] {
        var paths: [GeographicPath] = []
        let color = DrawingColor(red: 0.12, green: 0.12, blue: 0.12)
        for row in lines.sen where row.count >= 4 {
            paths.append(GeographicPath(
                coordinates: [
                    GeoCoord(latitudeDegrees: row[1], longitudeDegrees: row[0]),
                    GeoCoord(latitudeDegrees: row[3], longitudeDegrees: row[2]),
                ],
                color: color
            ))
        }
        for row in lines.en where row.count >= 3 {
            paths.append(GeographicPath(coordinates: circle(lon: row[0], lat: row[1], radiusMeters: row[2]), color: color))
        }
        for point in lines.ten {
            let arm = 0.00002
            paths.append(GeographicPath(coordinates: [
                GeoCoord(latitudeDegrees: point.y, longitudeDegrees: point.x - arm),
                GeoCoord(latitudeDegrees: point.y, longitudeDegrees: point.x + arm),
            ], color: color))
            paths.append(GeographicPath(coordinates: [
                GeoCoord(latitudeDegrees: point.y - arm, longitudeDegrees: point.x),
                GeoCoord(latitudeDegrees: point.y + arm, longitudeDegrees: point.x),
            ], color: color))
        }
        return paths
    }

    /// 図面画面と同じ扱い。暗い地では明るい線、屋外の白い地では図面画面が黒くする。
    public static let canvasInk = DrawingColor(red: 0.95, green: 0.96, blue: 0.98)

    public static func document(_ lines: ZumenLines) -> DrawingDocument {
        var entities: [DrawingEntity] = []
        var id = 0
        let color = canvasInk
        for row in lines.sen where row.count >= 4 {
            let a = PlanarPoint(x: row[0], y: row[1])
            let b = PlanarPoint(x: row[2], y: row[3])
            entities.append(DrawingEntity(
                id: id,
                layer: "0",
                color: color,
                primitive: .line(a, b),
                bounds: DrawingBounds(enclosing: [a, b])
            ))
            id += 1
        }
        for row in lines.en where row.count >= 3 {
            let center = PlanarPoint(x: row[0], y: row[1])
            entities.append(DrawingEntity(
                id: id,
                layer: "0",
                color: color,
                primitive: .circle(center: center, radius: row[2]),
                bounds: DrawingBounds(
                    minX: center.x - row[2],
                    minY: center.y - row[2],
                    maxX: center.x + row[2],
                    maxY: center.y + row[2]
                )
            ))
            id += 1
        }
        for point in lines.ten {
            let origin = PlanarPoint(x: point.x, y: point.y)
            entities.append(DrawingEntity(
                id: id,
                layer: "0",
                color: color,
                primitive: .text(origin: origin, string: point.name, height: 1, rotationDegrees: 0),
                bounds: DrawingBounds(enclosing: [origin])
            ))
            id += 1
            entities.append(DrawingEntity(
                id: id,
                layer: "0",
                color: color,
                primitive: .point(origin),
                bounds: DrawingBounds(enclosing: [origin])
            ))
            id += 1
        }
        let bounds = entities.reduce(DrawingBounds.empty) { $0.union($1.bounds) }
        return DrawingDocument(
            layers: [DrawingLayer(name: "0", color: color, isVisible: true)],
            entities: entities,
            bounds: bounds.isEmpty ? DrawingBounds(minX: 0, minY: 0, maxX: 1, maxY: 1) : bounds,
            unsupportedCounts: [:],
            codePage: "utf-8",
            unitWarning: nil,
            index: DrawingSpatialIndex(entities: entities)
        )
    }

    public static func nearestName(_ lines: ZumenLines, x: Double, y: Double, tolerance: Double) -> String? {
        lines.ten.min { hypot($0.x - x, $0.y - y) < hypot($1.x - x, $1.y - y) }
            .flatMap { hypot($0.x - x, $0.y - y) <= tolerance ? $0.name : nil }
    }

    private static func circle(lon: Double, lat: Double, radiusMeters: Double) -> [GeoCoord] {
        let metersPerDegLat = 111_320.0
        let metersPerDegLon = max(1.0, 111_320.0 * cos(lat * .pi / 180))
        return (0...24).map { step in
            let angle = Double(step) / 24 * 2 * .pi
            return GeoCoord(
                latitudeDegrees: lat + (radiusMeters * sin(angle)) / metersPerDegLat,
                longitudeDegrees: lon + (radiusMeters * cos(angle)) / metersPerDegLon
            )
        }
    }
}

public enum ZumenAlignStore {
    public static let folderName = "図面の位置"

    public static func folder(projectName: String, at root: URL) throws -> URL {
        let directory = try ProjectStore.projectDirectory(projectName, at: root)
        let folder = directory.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    public static func saveDraft(_ draft: ZumenAlignDraft, projectName: String, at root: URL) throws {
        let url = try folder(projectName: projectName, at: root).appendingPathComponent("draft.json")
        try JSONEncoder().encode(draft).write(to: url, options: .atomic)
    }

    public static func loadDraft(projectName: String, at root: URL) -> ZumenAlignDraft {
        guard let url = try? folder(projectName: projectName, at: root).appendingPathComponent("draft.json"),
              let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(ZumenAlignDraft.self, from: data) else {
            return ZumenAlignDraft()
        }
        return draft
    }

    public static func savePack(_ data: Data, projectName: String, at root: URL) throws {
        let url = try folder(projectName: projectName, at: root).appendingPathComponent("pack.json")
        try data.write(to: url, options: .atomic)
    }

    public static func loadPack(projectName: String, at root: URL) -> ZumenPack? {
        guard let url = try? folder(projectName: projectName, at: root).appendingPathComponent("pack.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ZumenAlignParse.pack(data)
    }

    public static func saveLines(_ data: Data, ichi: Int, projectName: String, at root: URL) throws {
        let url = try folder(projectName: projectName, at: root).appendingPathComponent("sen-\(ichi).json")
        try data.write(to: url, options: .atomic)
    }

    public static func loadLines(ichi: Int, projectName: String, at root: URL) -> ZumenLines? {
        guard let url = try? folder(projectName: projectName, at: root).appendingPathComponent("sen-\(ichi).json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ZumenAlignParse.lines(data)
    }

    public static func overlayPaths(projectName: String, at root: URL) -> [GeographicPath] {
        guard let pack = loadPack(projectName: projectName, at: root) else { return [] }
        return pack.zumen.flatMap { place in
            loadLines(ichi: place.ichi, projectName: projectName, at: root).map(ZumenAlignDraw.mapPaths) ?? []
        }
    }
}

/// 図面のタップを、点・線の端・交点・円の中心へ寄せる。線の上だけでは測らない。
public enum ZumenAlignSnap {
    public static let miss = "点・線の端・交点・円の中心を押してください"

    public static func hit(in document: DrawingDocument, at point: PlanarPoint, tolerance: Double) -> PlanarPoint? {
        let named = document.entities.compactMap { entity -> PlanarPoint? in
            if case let .point(vertex) = entity.primitive { return vertex }
            return nil
        }.min { $0.distance(to: point) < $1.distance(to: point) }
        if let named, named.distance(to: point) <= tolerance { return named }
        if let center = circleCenter(in: document, at: point, tolerance: tolerance) { return center }
        guard let snap = DrawingSnap.nearest(in: document, to: point, tolerance: tolerance), snap.kind != .onLine else { return nil }
        return snap.point
    }

    private static func circleCenter(in document: DrawingDocument, at point: PlanarPoint, tolerance: Double) -> PlanarPoint? {
        document.entities.compactMap { entity -> PlanarPoint? in
            if case let .circle(center, _) = entity.primitive { return center }
            return nil
        }
        .filter { $0.distance(to: point) <= tolerance }
        .min { $0.distance(to: point) < $1.distance(to: point) }
    }
}

/// 置いた後の図面は平面直角。x が東、y が北。押した点と印は同じ地上の点で、図面の座標へは送る時だけ戻す。
public enum ZumenFieldTarget {
    public static func ground(fromHit hit: PlanarPoint) -> (east: Double, north: Double) {
        (hit.x, hit.y)
    }

    public static func highlight(east: Double, north: Double) -> PlanarPoint {
        PlanarPoint(x: east, y: north)
    }
}

/// 現地で測った組 [図面x, 図面y, 東, 北] と、置いた位置の比べ。位置は変えない。
public enum ZumenFieldCheck {
    public static let allowance = 0.05

    public static func pair(place: ZumenPlace, east: Double, north: Double, measuredEast: Double, measuredNorth: Double) -> [Double]? {
        guard let drawing = place.drawing(east: east, north: north) else { return nil }
        return [drawing.x, drawing.y, measuredEast, measuredNorth]
    }

    public static func compare(place: ZumenPlace, kumi: [[Double]]) -> ZumenVerdict? {
        guard !kumi.isEmpty, kumi.allSatisfy({ $0.count >= 4 }) else { return nil }
        let placed = kumi.compactMap { place.ground(x: $0[0], y: $0[1]) }
        guard placed.count == kumi.count else { return nil }
        let delta = zip(kumi, placed).map { measured, ground in
            (east: measured[2] - ground.x, north: measured[3] - ground.y)
        }
        let gaps = delta.map { hypot($0.east, $0.north) }
        let east = delta.map(\.east).reduce(0, +) / Double(delta.count)
        let north = delta.map(\.north).reduce(0, +) / Double(delta.count)
        let shift = hypot(east, north)
        let spread = delta.map { hypot($0.east - east, $0.north - north) }.max() ?? 0
        let count = kumi.count
        let worst = gaps.max() ?? 0
        let verdict: String
        let text: String
        if worst <= allowance {
            verdict = "合った"
            text = "\(count)点とも\(Int((100 * allowance).rounded()))cm以内で合いました" + (count == 1 ? "。1点では向きを確かめられません。離れたもう1点も測ってください" : "")
        } else if count >= 2, spread <= allowance {
            verdict = "合わない"
            text = String(format: "全部の点が同じ向きに%.2fmずれています。基準局の座標か、図面の座標の年の違いの疑いがあります。別の基準点で受信機を確かめてください", shift)
        } else if count == 1 {
            verdict = "合わない"
            text = String(format: "%.2fmずれています。点の取り違えか、位置の違いかは1点では分かりません。離れたもう1点を測ってください", shift)
        } else {
            verdict = "合わない"
            text = String(format: "点ごとにずれが違います(最大%.2fm)。点の取り違えか、図面と現地の違いか、図面の向きの違いがあります", worst)
        }
        return ZumenVerdict(
            hantei: verdict,
            bun: text,
            zureMm: gaps.map { ($0 * 1000 * 10).rounded() / 10 },
            idouM: [east, north].map { ($0 * 10000).rounded() / 10000 }
        )
    }
}

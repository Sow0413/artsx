import Foundation
import SurveyCore

/// 世界の座標系の現場。業務口の `crs` には `artsx-crs/1:EPSG:3123:v1` のような文字が入り、中身は `/v1/sites/<id>/crs` で取る。
/// 文字は現場をまたぐと同じになり得るので、覚えるのは今開いている現場の1つだけ。
public enum WorldSiteCRS {
    public static let prefix = "artsx-crs/"

    private final class Current: @unchecked Sendable {
        let lock = NSLock()
        var label: String?
        var id: Int?
    }
    private static let current = Current()

    public static func isWorld(_ crs: String?) -> Bool { crs?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(prefix) ?? false }

    /// 今の現場の座標系として登録し、系番号の代わりの番号を返す。端末の別の現場と番号が重なる時は、写しに新しい番号を付ける。
    @discardableResult
    public static func adopt(label: String, definition: SiteCrsDefinition) throws -> Int {
        var own = definition
        if let known = WorldCrsRegistry.find(definition.id) {
            if known.definition != definition {
                own.id = WorldCrsRegistry.newID()
                try WorldCrsRegistry.register(SiteCrs(own))
            }
        } else {
            try WorldCrsRegistry.register(SiteCrs(own))
        }
        current.lock.lock()
        defer { current.lock.unlock() }
        current.label = label
        current.id = own.id
        return own.id
    }

    /// 現場を替える時に呼ぶ。前の現場の設定で計算しない。
    public static func forget() {
        current.lock.lock()
        defer { current.lock.unlock() }
        current.label = nil
        current.id = nil
    }

    /// まだ取れていない時は nil（座標を出さない）。
    public static func zone(_ crs: String?) -> Int? {
        guard let label = crs?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        current.lock.lock()
        defer { current.lock.unlock() }
        return current.label == label ? current.id : nil
    }

    /// 画面用の名前。例「PRS92 / Philippines zone 3」。世界の座標系でなければ nil。
    public static func name(_ crs: String?) -> String? {
        guard isWorld(crs) else { return nil }
        return zone(crs).map(WorldCrsRegistry.label) ?? "座標系を取得中"
    }
}

/// 業務口が返す、現場の座標系。`definition` が nil なら今までどおりの現場（日本の系など）。
public struct SiteCrsReply: Equatable, Sendable {
    public var version: Int
    public var label: String?
    public var definition: SiteCrsDefinition?

    /// `crs_json` の文字そのものを `sha256` と照らしてから読む。
    public static func parse(_ j: [String: Any]) throws -> SiteCrsReply {
        let version = (j["version"] as? NSNumber)?.intValue ?? 0
        let label = j["label"] as? String
        guard version > 0 else { return SiteCrsReply(version: 0, label: label, definition: nil) }
        guard let text = j["crs_json"] as? String, let want = j["sha256"] as? String, label != nil,
              SHA256Hex.of(Data(text.utf8)) == want.lowercased() else { throw GatewayError.badResponse(-7) }
        guard var fields = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw GatewayError.badResponse(-7) }
        // 端末の中だけの番号。管理側で作った設定には無いことがある。
        if !(fields["id"] is NSNumber) { fields["id"] = WorldCrsRegistry.newID() }
        let definition = try JSONDecoder().decode(SiteCrsDefinition.self, from: JSONSerialization.data(withJSONObject: fields))
        _ = try SiteCrs(definition)
        return SiteCrsReply(version: version, label: label, definition: definition)
    }
}

public extension Child {
    /// 子機が、現場パックの系の文字とサーバーの設定を照らすために取る。
    func fetchSiteCRS(site: String) async throws -> SiteCrsReply {
        try SiteCrsReply.parse(try await client.call("GET", "/v1/sites/\(site)/crs"))
    }
}

public extension Commander {
    func fetchSiteCRS() async throws -> SiteCrsReply {
        let sid = try requireSite()
        return try SiteCrsReply.parse(try await client.call("GET", "/v1/sites/\(sid)/crs"))
    }

    /// 現場の座標系を決める・変える。版が古ければ 409 をそのまま投げる（他の画面の設定を黙って上書きしない）。
    /// 観測がある現場では `reason` が要る（無ければ業務口が断る）。
    func saveSiteCRS(_ definition: SiteCrsDefinition, baseVersion: Int, reason: String? = nil) async throws -> SiteCrsReply {
        let sid = try requireSite()
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(definition))
        var body: [String: Any] = ["base_version": baseVersion, "crs": object]
        if let reason { body["reason"] = reason }
        try await client.call("PUT", "/v1/sites/\(sid)/crs", json: body)
        let saved = try await fetchSiteCRS()
        try use(saved)
        return saved
    }

    /// ボードの `crs` に合わせる。世界の座標系で、まだ持っていない版の時だけ取りに行く。
    func followSiteCRS(_ label: String?) async throws {
        guard WorldSiteCRS.isWorld(label) || WorldSiteCRS.isWorld(crs) else { return }
        guard WorldSiteCRS.isWorld(label) else { WorldSiteCRS.forget(); setCRS(label); return }
        if WorldSiteCRS.zone(label) != nil, crs == label { return }
        try use(try await fetchSiteCRS())
    }

    private func use(_ reply: SiteCrsReply) throws {
        guard let definition = reply.definition, let label = reply.label else { WorldSiteCRS.forget(); setCRS(reply.label); return }
        try WorldSiteCRS.adopt(label: label, definition: definition)
        setCRS(label)
    }
}

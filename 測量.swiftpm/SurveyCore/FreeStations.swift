import Foundation

/// 近くの無料公開基準局。POST /v1/nearest の答え。
public struct FreeStation: Equatable, Sendable, Identifiable {
    public var network: String
    public var host: String
    public var port: Int
    public var tls: Bool
    public var mount: String
    public var place: String
    public var login: String
    public var terms: String
    public var relay: Bool
    public var km: Double

    public var id: String { "\(host):\(port)/\(mount)" }

    public init(
        network: String, host: String, port: Int, tls: Bool, mount: String,
        place: String, login: String, terms: String, relay: Bool, km: Double
    ) {
        self.network = network
        self.host = host
        self.port = port
        self.tls = tls
        self.mount = mount
        self.place = place
        self.login = login
        self.terms = terms
        self.relay = relay
        self.km = km
    }

    /// 案内の文が「不要」と言っている局は、ID とパスワード無しでつなげる。
    public var loginLooksOptional: Bool {
        login.contains("不要")
    }
}

public struct FreeStationReply: Equatable, Sendable {
    public var stations: [FreeStation]
    public var maxKm: Double?
    public var listDate: String?
    public var reason: String

    public init(stations: [FreeStation], maxKm: Double?, listDate: String?, reason: String) {
        self.stations = stations
        self.maxKm = maxKm
        self.listDate = listDate
        self.reason = reason
    }
}

public enum FreeStations {
    public static let endpoint = URL(string: "https://ik1-424-44363.vs.sakura.ne.jp/field/v1/nearest")!

    /// 本番の口は `lat` と `lon` だけを受ける。`latitude` では 400 になる。
    public static func requestBody(latitude: Double, longitude: Double) -> Data {
        let body: [String: Double] = ["lat": latitude, "lon": longitude]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    public static func parse(_ data: Data) -> FreeStationReply? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rows = root["stations"] as? [[String: Any]] ?? []
        let stations = rows.compactMap(station(from:))
        let maxKm = number(root["max_km"])
        let listDate = root["list_date"] as? String
        let reason = root["reason"] as? String ?? ""
        return FreeStationReply(stations: stations, maxKm: maxKm, listDate: listDate, reason: reason)
    }

    private static func station(from row: [String: Any]) -> FreeStation? {
        guard let host = row["host"] as? String, !host.isEmpty,
              let mount = row["mount"] as? String, !mount.isEmpty,
              let port = int(row["port"]) else { return nil }
        return FreeStation(
            network: row["network"] as? String ?? "",
            host: host,
            port: port,
            tls: row["tls"] as? Bool ?? false,
            mount: mount,
            place: row["place"] as? String ?? "",
            login: row["login"] as? String ?? "",
            terms: row["terms"] as? String ?? "",
            relay: row["relay"] as? Bool ?? false,
            km: number(row["km"]) ?? 0
        )
    }

    private static func int(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let n = value as? Double { return Int(n) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? Double { return n }
        if let n = value as? Int { return Double(n) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }
}

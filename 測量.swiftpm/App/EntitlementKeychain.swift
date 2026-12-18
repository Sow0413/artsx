import Foundation
import Security
import SurveyCore

/// 権利票の水位と、購入に添える appAccountToken。NTRIP の鍵とは別のサービス。
enum EntitlementKeychain {
    static let service = "jp.oshiro.survey.entitlement"

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        guard updated == errSecItemNotFound else { return }
        var insert = query
        for (key, value) in attributes {
            insert[key] = value
        }
        SecItemAdd(insert as CFDictionary, nil)
    }
}

final class KeychainServerClockStore: ServerClockStoring {
    static let account = "server-clock"

    func loadCheckpoint() -> ServerClockCheckpoint? {
        guard let data = EntitlementKeychain.load(account: Self.account) else { return nil }
        return try? ServerClockCheckpoint.decode(data)
    }

    func saveCheckpoint(_ checkpoint: ServerClockCheckpoint) {
        guard let data = try? checkpoint.encode() else { return }
        EntitlementKeychain.save(data, account: Self.account)
    }
}

/// インストールごとに一つの UUID。購入の appAccountToken と、権利票の device_id に使う。
enum InstallTokenStore {
    static let account = "app-account-token"
    private static var memory: UUID?

    static func token() -> UUID {
        if let existing = read() { return existing }
        let created = memory ?? UUID()
        memory = created
        if let data = created.uuidString.data(using: .utf8) {
            EntitlementKeychain.save(data, account: account)
        }
        return read() ?? created
    }

    private static func read() -> UUID? {
        guard let data = EntitlementKeychain.load(account: account),
              let string = String(data: data, encoding: .utf8) else { return memory }
        return UUID(uuidString: string) ?? memory
    }
}

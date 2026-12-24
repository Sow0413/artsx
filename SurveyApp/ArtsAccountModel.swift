import Foundation
import Security
import SwiftUI
import UIKit
import SurveyCore

/// 端末の名乗り・利用券の置き場。キーチェーンの「この端末だけ」（バックアップ・別端末へ移らない）。
/// 鍵の平文はここにだけある。サーバーへは sha256 と、HTTPS の Authorization だけ。
final class KeychainAccountStore: AccountStoring {
    static let service = "jp.oshiro.survey.artsaccount"

    func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func put(_ key: String, _ value: String?) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key,
        ]
        guard let value else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }
}

/// URLSession の一往復。転送（リダイレクト）は追わない。
struct URLSessionServerHTTP: ServerHTTP {
    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    func exchange(method: String, url: String, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: target)
        request.httpMethod = method
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = body
        let (data, response) = try await Self.session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// 画面から見る、この端末のアーツXの名乗りと立場。
/// 起動で名乗り（初回だけ）と利用券の取り直しをし、券を `EntitlementController` に入れて有料機能を開け閉めする。
@MainActor
final class ArtsAccountModel: ObservableObject {
    let account: ArtsAccount
    private weak var gate: EntitlementController?
    @Published private(set) var ticket: ArtsTicket?
    @Published private(set) var registered = false
    @Published private(set) var lastMessage = ""
    @Published private(set) var busy = false
    private var started = false
    /// 国ごとの座標系。選んだ国の分だけをサーバーから取り、端末に残す。
    let crs: CrsLibrary

    /// 画面試験（`-surveyUITest`）では本番へ名乗りに行かない。
    nonisolated static var networkAllowed: Bool {
        !ProcessInfo.processInfo.arguments.contains("-surveyUITest")
    }

    init(gate: EntitlementController?, store: AccountStoring = KeychainAccountStore()) {
        var base = ArtsServer.production
        #if DEBUG
        // 試験置き場へ向ける時だけ（起動引数。画面にも配布物にも出さない）。
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-artsServer"),
           i + 1 < ProcessInfo.processInfo.arguments.count {
            base = ProcessInfo.processInfo.arguments[i + 1]
        }
        #endif
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        account = ArtsAccount(store: store, kind: kind, base: base, http: URLSessionServerHTTP())
        let account = account
        crs = CrsLibrary(folder: CrsLibrary.defaultFolder()) { path, etag in
            guard Self.networkAllowed else { return (0, Data()) }
            return await account.download(path, etag: etag)
        }
        self.gate = gate
        ticket = account.ticket
        registered = account.identity != nil
        gate?.applySeat(ticket)
    }

    var role: ArtsRole { ticket?.standing ?? .free }

    var deviceName: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    /// 起動時。名乗り→利用券。通信できなければ前の券のまま（圏外 7 日）。
    func start() async {
        guard !started, Self.networkAllowed else { return }
        started = true
        await refresh()
    }

    func refresh() async {
        guard Self.networkAllowed else { return }
        if let r = await account.ensureRegistered(name: deviceName), !r.ok {
            lastMessage = ArtsAccount.message(r)
        }
        registered = account.identity != nil
        guard registered else { return }
        if account.enrollWaiting { _ = await account.enrollPickup() }
        var r = await account.refreshTicket()
        // サーバーの一時的な失敗（5xx）は1回だけ取り直す。
        if (500..<600).contains(r.code) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            r = await account.refreshTicket()
        }
        if r.ok {
            lastMessage = ""
        } else if r.code != 0 {
            lastMessage = ArtsAccount.message(r)
        }
        adopt()
        await account.refreshReceivers()
        await account.refreshReceiverDrivers()
    }

    /// 購入の印。利用券がまだなら一度取りに行く。
    func appleAccountToken() async -> UUID? {
        if account.appleAccountToken == nil { await refresh() }
        return account.appleAccountToken
    }

    /// 署名つき取引（JWS）を送って席を付ける。別の端末に付いている購入なら、この端末へ移す（購入の復元）。
    @discardableResult
    func sendPurchase(jws: String, moveIfElsewhere: Bool) async -> ServerReply {
        if !registered { await refresh() }
        var r = await account.sendApplePurchase(signedTransaction: jws)
        if !r.ok, moveIfElsewhere, ["seat_in_use_by_other_device", "account_mismatch"].contains(r.error) {
            r = await account.transferByApplePurchase(signedTransaction: jws)
        }
        if !r.ok { lastMessage = ArtsAccount.message(r) }
        adopt()
        return r
    }

    /// 画面から QR の処理をした後に、名乗り・券の変化を拾う。
    func adopt() {
        ticket = account.ticket
        registered = account.identity != nil
        gate?.applySeat(ticket)
        objectWillChange.send()
    }

    func run<T>(_ work: () async -> T) async -> T {
        busy = true
        defer { busy = false }
        return await work()
    }
}

extension ArtsRole {
    var color: Color {
        Color(
            red: Double((colorHex >> 16) & 0xff) / 255,
            green: Double((colorHex >> 8) & 0xff) / 255,
            blue: Double(colorHex & 0xff) / 255
        )
    }

    var textColor: Color { darkText ? Color(red: 0.08, green: 0.1, blue: 0.14) : .white }
}

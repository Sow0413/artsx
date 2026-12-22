import CryptoKit
import Foundation
import SurveyCore

/// Ed25519 の検証。公開鍵は起動時に渡す。このリポジトリに本番の鍵は置かない。
/// 鍵が空のあいだは、未設定として拒否する。署名が通った JSON だけを権利にする。
struct Ed25519TicketVerifier: EntitlementTicketVerifier, Sendable {
    private let rawPublicKeys: [String: Data]

    init(rawPublicKeys: [String: Data]) {
        self.rawPublicKeys = rawPublicKeys
    }

    var isConfigured: Bool { !rawPublicKeys.isEmpty }

    func verify(signedPayload: Data, signature: Data) -> TicketVerificationResult {
        if rawPublicKeys.isEmpty { return .rejected(.verifierNotConfigured) }
        guard let ticket = try? EntitlementTicket.decode(signedPayload) else {
            return .rejected(.malformedPayload)
        }
        guard ticket.ver == EntitlementTicket.supportedVersion else {
            return .rejected(.unsupportedVersion)
        }
        guard let raw = rawPublicKeys[ticket.kid] else { return .rejected(.unknownKey) }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
            return .rejected(.unknownKey)
        }
        guard key.isValidSignature(signature, for: signedPayload) else {
            return .rejected(.invalidSignature)
        }
        return .verified(ticket)
    }
}

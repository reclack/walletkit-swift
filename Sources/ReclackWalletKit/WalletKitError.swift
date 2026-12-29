import Foundation

/// Why a call failed, as Reclack's own error codes where it has one.
public enum WalletKitReason: String, Sendable {
    /// The sign-in request was never minted, or was already spent. Ask again.
    case challengeExpired
    /// The signature did not recover to the address that claimed it.
    case signatureInvalid
    /// This address already belongs to another account.
    case walletLinkedElsewhere
    /// The refresh token was presented twice, so the family was revoked. The
    /// person signs in again; there is no recovery that keeps the session.
    case sessionReplayed
    /// The session was signed out or the account suspended.
    case sessionRevoked
    case sessionExpired
    /// No session is stored, so there is nothing to authenticate with.
    case notSignedIn
    /// The person dismissed the wallet prompt, or the wallet refused.
    case walletRejected
    case walletNotConnected
    /// Billing has not shipped the endpoint this call needs. Not a failure the
    /// person caused, and not one retrying fixes.
    case contractMissing
    case rateLimited
    /// The call was wrong before it left: a missing key, a malformed amount.
    case invalidRequest
    /// Reclack could not be reached, or answered 5xx.
    case unavailable
    case unknown
}

/// A failure from Reclack, a wallet, or this package.
public struct WalletKitError: Error, Sendable {
    public let reason: WalletKitReason
    /// Written for a person where Reclack wrote one. Safe to show.
    public let message: String
    /// Reclack's own error code, where it sent one.
    public let code: String?
    public let status: Int?

    public init(_ reason: WalletKitReason, _ message: String, code: String? = nil, status: Int? = nil) {
        self.reason = reason
        self.message = message
        self.code = code
        self.status = status
    }

    /// Whether signing in again is the only way forward.
    public var needsSignIn: Bool {
        switch reason {
        case .sessionReplayed, .sessionRevoked, .sessionExpired, .notSignedIn:
            return true
        default:
            return false
        }
    }

    /// Maps Reclack's error code onto a reason. Unknown codes fall through to
    /// the status, so a new refusal is still classified as something sensible.
    public static func reason(forCode code: String?, status: Int?) -> WalletKitReason {
        switch code {
        case "challenge_expired": return .challengeExpired
        case "signature_invalid": return .signatureInvalid
        case "wallet_linked_elsewhere": return .walletLinkedElsewhere
        case "session_replayed": return .sessionReplayed
        case "session_revoked": return .sessionRevoked
        case "session_expired": return .sessionExpired
        default: break
        }
        switch status {
        case 401: return .sessionExpired
        case 429: return .rateLimited
        case .some(let s) where s >= 500: return .unavailable
        default: return .unknown
        }
    }
}

extension WalletKitError: LocalizedError {
    public var errorDescription: String? { message }
}

import Foundation

/// What the wallet is asked to sign, and the nonce it is bound to.
public struct Challenge: Decodable, Sendable {
    /// The exact text to sign. Echoed back to /verify unchanged: Reclack
    /// compares it against what it minted, and a rebuilt message will not match.
    public let message: String
    public let nonce: String
    public let expiresAt: Date
}

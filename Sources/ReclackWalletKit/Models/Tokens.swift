import Foundation

/// One session's tokens. The refresh token is returned once and never again.
public struct Tokens: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// Treated as expired a little early, so a request is not sent with a token
    /// that dies in flight.
    public var isFresh: Bool {
        expiresAt > Date().addingTimeInterval(30)
    }
}

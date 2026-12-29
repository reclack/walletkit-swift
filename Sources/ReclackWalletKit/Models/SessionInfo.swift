import Foundation

/// One live session, for the Security screen.
public struct SessionInfo: Decodable, Sendable, Identifiable, Equatable {
    public let id: String
    public let deviceName: String
    public let expiresAt: Date
    public let createdAt: Date
}

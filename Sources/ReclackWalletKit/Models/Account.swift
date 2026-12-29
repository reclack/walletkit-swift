import Foundation

/// The signed-in person.
public struct Account: Decodable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    /// Somewhere to send a receipt, never a way to sign in.
    public let email: String
    public let createdAt: Date
}

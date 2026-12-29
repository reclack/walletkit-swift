import Foundation

/// An address this account has proved it holds.
public struct Wallet: Decodable, Sendable, Identifiable, Equatable {
    public let id: String
    public let address: String
    public let chainFamily: String
    public let label: String
    public let connector: String
    public let verifiedAt: Date
    public let lastUsedAt: Date?

    /// 0x1234…abcd, the form an address is shown in.
    public var short: String {
        guard address.count > 10 else { return address }
        return "\(address.prefix(6))…\(address.suffix(4))"
    }
}

import Foundation

/// What this account chose. Display state: nothing here authorizes a charge.
public struct Preferences: Decodable, Sendable, Equatable {
    /// The wallet reference a payment sheet opens on, or empty for none chosen.
    public let defaultWallet: String
    public let chainId: Int64
    public let tokenAddress: String
    public let tokenSymbol: String
    public let theme: String
    public let notifications: [String: Bool]

    // Declared because a hand-written init(from:) suppresses the synthesized
    // keys. The decoder converts from snake_case, so these stay camelCase.
    private enum CodingKeys: String, CodingKey {
        case defaultWallet, chainId, tokenAddress, tokenSymbol, theme, notifications
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultWallet = try c.decodeIfPresent(String.self, forKey: .defaultWallet) ?? ""
        chainId = try c.decodeIfPresent(Int64.self, forKey: .chainId) ?? 0
        tokenAddress = try c.decodeIfPresent(String.self, forKey: .tokenAddress) ?? ""
        tokenSymbol = try c.decodeIfPresent(String.self, forKey: .tokenSymbol) ?? ""
        theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "system"
        notifications = try c.decodeIfPresent([String: Bool].self, forKey: .notifications) ?? [:]
    }
}

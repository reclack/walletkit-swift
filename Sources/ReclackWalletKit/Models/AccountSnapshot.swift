import Foundation

/// Everything the first screen needs, in one read.
public struct AccountSnapshot: Decodable, Sendable, Equatable {
    public let account: Account
    public let wallets: [Wallet]
    public let preferences: Preferences
    /// The wallet this session was opened with, which is not always the default.
    public let activeWallet: String

    private enum CodingKeys: String, CodingKey {
        case account, wallets, preferences, activeWallet
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        account = try c.decode(Account.self, forKey: .account)
        wallets = try c.decodeIfPresent([Wallet].self, forKey: .wallets) ?? []
        preferences = try c.decode(Preferences.self, forKey: .preferences)
        activeWallet = try c.decodeIfPresent(String.self, forKey: .activeWallet) ?? ""
    }
}

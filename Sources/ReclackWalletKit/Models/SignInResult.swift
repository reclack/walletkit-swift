import Foundation

/// What a sign-in produced.
public struct SignInResult: Decodable, Sendable {
    public let account: Account
    public let wallet: Wallet
    public let tokens: Tokens
    public let isNewAccount: Bool

    private enum CodingKeys: String, CodingKey {
        case account, wallet, tokens
        case isNewAccount = "newAccount"
    }
}

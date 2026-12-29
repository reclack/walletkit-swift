import Foundation

/// A merchant's payment session, as the payer sees it.
public struct Checkout: Decodable, Sendable {
    public let reference: String
    public let merchantName: String
    public let amount: String

    /// The amount in the token's own units, which is what gets signed.
    public let amountAtomic: String
    public let currency: String
    public let status: String

    /// Which rail pays this: `transfer`, `subscription`, or `once` for the
    /// relayed one-off that only the browser can sign today.
    public let rail: String

    /// How long the agreement runs, in seconds. Zero is no end.
    public let termSeconds: Int

    /// How often it charges, in seconds.
    public let intervalSeconds: Int

    /// `fixed` or `metered`.
    public let mode: String

    /// How many charges an approval should cover, as billing decided.
    public let approvalPeriods: Int

    public let networks: [CheckoutNetwork]

    public var isSubscription: Bool { rail == "subscription" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reference = try c.decodeIfPresent(String.self, forKey: .id)
            ?? c.decodeIfPresent(String.self, forKey: .reference) ?? ""
        merchantName = try c.decodeIfPresent(String.self, forKey: .merchantName) ?? ""
        amount = try c.decodeIfPresent(String.self, forKey: .amount) ?? "0"
        amountAtomic = try c.decodeIfPresent(String.self, forKey: .amountAtomic) ?? ""
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        rail = try c.decodeIfPresent(String.self, forKey: .rail) ?? "transfer"
        termSeconds = try c.decodeIfPresent(Int.self, forKey: .termSeconds) ?? 0
        intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 0
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "fixed"
        approvalPeriods = try c.decodeIfPresent(Int.self, forKey: .approvalPeriods) ?? 0
        networks = try c.decodeIfPresent([CheckoutNetwork].self, forKey: .networks) ?? []
    }

    // Plain names: the decoder converts snake_case for us, so spelling the
    // wire form here would mean converting twice and matching nothing.
    enum CodingKeys: String, CodingKey {
        case id, reference, amount, currency, status, networks, rail, mode
        case merchantName, amountAtomic, termSeconds, intervalSeconds
        case approvalPeriods
    }
}

/// One chain this checkout can be paid on, and the terms for it.
public struct CheckoutNetwork: Decodable, Sendable {
    public let network: String
    public let chainId: Int
    public let tokenAddress: String
    public let tokenSymbol: String
    public let tokenDecimals: Int

    /// The subscription manager, where this network has one deployed.
    public let contractAddress: String

    /// Who gets paid.
    public let recipient: String

    /// The amount in token units, where it differs per network.
    public let amountAtomic: String

    public let feeBps: Int
    public let feeRecipient: String

    /// Whether this network carries what a payment needs. A network that
    /// does not is offered by nobody: it would fail at the wallet.
    public var isPayable: Bool {
        !tokenAddress.isEmpty && !recipient.isEmpty
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        network = try c.decodeIfPresent(String.self, forKey: .network) ?? ""
        chainId = try c.decodeIfPresent(Int.self, forKey: .chainId) ?? 0
        tokenAddress = try c.decodeIfPresent(String.self, forKey: .tokenAddress) ?? ""
        tokenSymbol = try c.decodeIfPresent(String.self, forKey: .tokenSymbol) ?? ""
        tokenDecimals = try c.decodeIfPresent(Int.self, forKey: .tokenDecimals) ?? 6
        contractAddress = try c.decodeIfPresent(String.self, forKey: .contractAddress) ?? ""
        recipient = try c.decodeIfPresent(String.self, forKey: .recipient) ?? ""
        amountAtomic = try c.decodeIfPresent(String.self, forKey: .amountAtomic) ?? ""
        feeBps = try c.decodeIfPresent(Int.self, forKey: .feeBps) ?? 0
        feeRecipient = try c.decodeIfPresent(String.self, forKey: .feeRecipient) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case network, recipient, chainId, tokenAddress, tokenSymbol
        case tokenDecimals, contractAddress, amountAtomic, feeBps, feeRecipient
    }
}

/// What Reclack says about a transaction it has been handed.
///
/// Usually pending: a submitted transaction is not a payment until the chain
/// has the confirmations the merchant requires.
public struct Confirmation: Decodable, Sendable {
    public let status: String
    public let confirmations: Int
    public let required: Int
    public let txHash: String

    /// Whether the merchant has actually been paid.
    public var settled: Bool { status == "active" }
    public var pending: Bool { !settled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        confirmations = try c.decodeIfPresent(Int.self, forKey: .confirmations) ?? 0
        required = try c.decodeIfPresent(Int.self, forKey: .required) ?? 0
        txHash = try c.decodeIfPresent(String.self, forKey: .txHash) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case status, confirmations, required, txHash
    }
}

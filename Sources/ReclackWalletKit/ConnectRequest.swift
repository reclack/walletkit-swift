import Foundation

/// Which address shape a wallet uses.
///
/// The same choice the browser package offers: restricting the picker to
/// one family where your checkout only settles on one.
public enum ChainFamily: String, Sendable {
    case evm, svm

    /// The CAIP-2 namespace this family connects under.
    public var namespace: String {
        switch self {
        case .evm: "eip155"
        case .svm: "solana"
        }
    }
}

/// What a caller wants out of the connection.
public enum ConnectIntent: String, Sendable {
    /// The address, which every connection gives.
    case address

    /// The balance of an asset, read after connecting.
    case balance
}

/// A token to read a balance of.
///
/// An intent of `.balance` needs something to be a balance of, which is more
/// than a flag can carry: a chain, a token and the decimals it is written in.
public struct ConnectAsset: Sendable, Equatable {
    public init(
        chainId: Int,
        token: String,
        decimals: Int,
        family: ChainFamily = .evm,
        symbol: String = ""
    ) {
        self.chainId = chainId
        self.token = token
        self.decimals = decimals
        self.family = family
        self.symbol = symbol
    }

    public let chainId: Int

    /// The token's contract address.
    public let token: String

    /// How many decimals the token is written in. Kept beside the amount
    /// rather than guessed from it: six and eighteen look the same in raw
    /// units and differ by a factor of a trillion.
    public let decimals: Int

    public let family: ChainFamily
    public let symbol: String
}

/// What a connection is being asked for.
///
/// The mobile counterpart of the browser package's `<reclack-connect>`
/// attributes, minus the ones that only mean something in a page: there is
/// no `variant`, because a wallet picker on a phone is always a sheet.
public struct ConnectRequest: Sendable {
    public init(
        family: ChainFamily = .evm,
        chainId: Int? = nil,
        intent: [ConnectIntent] = [.address],
        assets: [ConnectAsset] = []
    ) {
        self.family = family
        self.chainId = chainId
        self.intent = intent
        self.assets = assets
    }

    /// Restricts the picker to one chain family.
    public let family: ChainFamily

    /// The chain the wallet must end up on. A wallet sitting on another one
    /// is asked to switch before it signs; without this, no switch is forced.
    public let chainId: Int?

    /// What the caller actually needs. A list because an address and a
    /// balance are not alternatives.
    ///
    /// Address is always included whatever this says: a connection that does
    /// not yield one is not a connection.
    public let intent: [ConnectIntent]

    /// What to read a balance of, where `.balance` was asked for. Asking for
    /// a balance with no asset reads nothing.
    public let assets: [ConnectAsset]

    public var wantsBalance: Bool {
        intent.contains(.balance) && !assets.isEmpty
    }
}

/// What a wallet holds of one token.
public struct AssetBalance: Sendable {
    public init(asset: ConnectAsset, amount: String) {
        self.asset = asset
        self.amount = amount
    }

    public let asset: ConnectAsset

    /// Raw token units, as decimal text. A uint256 does not fit an Int, and
    /// through a Double it is quietly the wrong number.
    public let amount: String
}

/// A wallet that connected, and what was learned from it.
public struct ConnectResult: Sendable {
    public init(
        address: String,
        chainId: Int,
        connector: String,
        family: ChainFamily = .evm,
        balances: [AssetBalance] = [],
        chain: String = ""
    ) {
        self.address = address
        self.chainId = chainId
        self.connector = connector
        self.family = family
        self.balances = balances
        self.chain = chain
    }

    public let address: String

    /// The chain as a CAIP-2 id. The one to read on Solana, which has no
    /// numeric id at all.
    public let chain: String

    /// Zero where the family has no numeric id.
    public let chainId: Int

    /// How the wallet named itself, for the person's recognition. Never used
    /// to decide anything.
    public let connector: String

    public let family: ChainFamily

    /// One entry per asset that answered. An asset the chain would not
    /// answer for is absent rather than zero: not knowing and holding
    /// nothing are different facts.
    public let balances: [AssetBalance]
}

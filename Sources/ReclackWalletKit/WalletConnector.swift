import Foundation

/// A connected wallet, as the connector sees it.
public struct WalletConnection: Sendable, Equatable {
    public init(
        address: String,
        chain: String,
        connector: String,
        family: ChainFamily = .evm
    ) {
        self.address = address
        self.chain = chain
        self.connector = connector
        self.family = family
    }

    public let address: String

    /// The chain, as a CAIP-2 id: "eip155:8453", "solana:mainnet".
    ///
    /// A string rather than a number because not every chain has a numeric
    /// id. Solana names its clusters, and an integer cannot hold one.
    public let chain: String

    /// How the wallet named itself, for the person's recognition. Never used to
    /// decide anything.
    public let connector: String

    /// Which address shape this is.
    public let family: ChainFamily

    /// The numeric chain id where there is one, else nil.
    public var chainId: Int64? {
        guard family == .evm, let tail = chain.split(separator: ":").last else {
            return nil
        }
        return Int64(tail)
    }

    /// 0x1234…abcd.
    public var short: String {
        guard address.count > 10 else { return address }
        return "\(address.prefix(6))…\(address.suffix(4))"
    }
}

/// How the app introduces itself in a wallet's approval prompt.
public struct WalletAppIdentity: Sendable {
    public init(
        name: String,
        description: String,
        url: String,
        icons: [String],
        nativeScheme: String,
        universalLink: String
    ) {
        self.name = name
        self.description = description
        self.url = url
        self.icons = icons
        self.nativeScheme = nativeScheme
        self.universalLink = universalLink
    }

    public let name: String
    public let description: String
    public let url: String
    public let icons: [String]
    /// Where a wallet sends the person back to, as "reclack://".
    public let nativeScheme: String
    public let universalLink: String
}

/// A wallet this package can ask for a signature.
///
/// A protocol and no implementation, deliberately: an iOS app brings its own
/// wallet SDK, and shipping one here would make this package an opinion about
/// which. Everything else in the kit talks to this.
public protocol WalletConnector: Sendable {
    /// The connected address, lowercased, or nil when nothing is connected.
    var address: String? { get async }
    /// The chain the wallet is on as a CAIP-2 id, or nil when disconnected.
    var chain: String? { get async }
    /// Which address shape this connector speaks. Defaulted to evm, so a
    /// connector written before Solana existed still conforms.
    var family: ChainFamily { get async }
    /// How the wallet named itself.
    var name: String { get async }

    /// Opens the wallet picker and waits for a choice.
    func connect() async throws -> WalletConnection

    /// Ends the wallet session. Does not end the Reclack session: signing out
    /// is a separate call, because a disconnected wallet is still a proved one.
    func disconnect() async throws

    /// Asks the wallet to sign with personal_sign, returning 0x-prefixed hex.
    func signPersonalMessage(_ message: String) async throws -> String
}

public extension WalletConnector {
    var family: ChainFamily { get async { .evm } }

    /// Asks the wallet to send a transaction, returning its hash.
    ///
    /// A hash is a submission, never a payment: what makes it a payment is
    /// Reclack confirming the chain accepted it. Optional, because a
    /// connector that only signs in never sends one.
    func sendTransaction(to: String, data: String, value: String?) async throws -> String {
        throw WalletKitError(
            .unavailable,
            "This connector cannot send a transaction."
        )
    }

    /// The receipt for a hash, or nil while it is still unmined.
    func receipt(_ hash: String) async throws -> [String: String]? { nil }

    /// Reads the chain through a node, for a question with an answer.
    ///
    /// Optional: a connector that cannot read says so by throwing, and the
    /// only thing that asks treats a throw as "this asset did not answer"
    /// rather than as a failed connection.
    func ethCall(to: String, data: String) async throws -> String {
        throw WalletKitError(
            .unavailable,
            "This connector cannot read the chain."
        )
    }

    /// Opens the picker and reports what happened, the way the browser
    /// package's component does.
    ///
    /// The callbacks exist so a screen does not have to wrap this in its own
    /// catch to tell a refusal from a failure: somebody closing the sheet is
    /// `onCancel`, and only a real fault is `onError`.
    @discardableResult
    func open(
        _ request: ConnectRequest = ConnectRequest(),
        onConnect: ((ConnectResult) -> Void)? = nil,
        onCancel: (() -> Void)? = nil,
        onError: ((String) -> Void)? = nil
    ) async -> ConnectResult? {
        do {
            let connection = try await connect()
            let result = ConnectResult(
                address: connection.address,
                chainId: Int(connection.chainId ?? 0),
                connector: connection.connector,
                // What connected, not what was asked for: a wallet that came
                // back on another family is a fact the screen has to show.
                family: connection.family,
                balances: await balances(of: connection.address, for: request),
                chain: connection.chain
            )
            onConnect?(result)
            return result
        } catch let error as WalletKitError {
            // Dismissing the sheet is a choice, not a fault, and a screen
            // that shows an error for it is a screen that nags.
            if error.reason == .walletRejected {
                onCancel?()
                return nil
            }
            onError?(error.message)
            return nil
        } catch {
            onError?("Could not connect.")
            return nil
        }
    }

    /// Reads what the wallet holds of each asset asked for.
    ///
    /// An asset the chain will not answer for is left out rather than
    /// reported as zero: a connection must not fail because one token's node
    /// was unreachable, and nor should it claim an empty wallet.
    private func balances(
        of owner: String,
        for request: ConnectRequest
    ) async -> [AssetBalance] {
        guard request.wantsBalance else { return [] }

        var out: [AssetBalance] = []
        for asset in request.assets where asset.family == .evm {
            // balanceOf(address), with the address right-aligned in a word.
            let padded = String(
                repeating: "0",
                count: max(0, 64 - owner.replacingOccurrences(of: "0x", with: "").count)
            ) + owner.replacingOccurrences(of: "0x", with: "").lowercased()

            guard
                let raw = try? await ethCall(
                    to: asset.token,
                    data: "0x70a08231" + padded
                )
            else { continue }

            let hex = raw.hasPrefix("0x") ? String(raw.dropFirst(2)) : raw
            guard !hex.isEmpty, let amount = decimalString(fromHex: hex) else {
                continue
            }
            out.append(AssetBalance(asset: asset, amount: amount))
        }
        return out
    }
}

/// A uint256 as decimal text.
///
/// Done by hand because no Swift integer holds one: through `Int` or
/// `Double` the number comes back wrong, and on somebody's balance that is
/// the worst kind of wrong.
func decimalString(fromHex hex: String) -> String? {
    var digits: [UInt8] = [0]
    for character in hex {
        guard let value = character.hexDigitValue else { return nil }
        var carry = value
        for index in digits.indices {
            let product = Int(digits[index]) * 16 + carry
            digits[index] = UInt8(product % 10)
            carry = product / 10
        }
        while carry > 0 {
            digits.append(UInt8(carry % 10))
            carry /= 10
        }
    }
    return String(digits.reversed().map { Character(String($0)) })
}

// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import CoinbaseWalletSDK
import Foundation
import ReclackWalletKit

/// Coinbase Wallet, over Coinbase's own SDK.
///
/// Not WalletConnect, which they stopped supporting, and not a hand-rolled
/// client either. Their Mobile Wallet Protocol is an encrypted envelope inside
/// a structured payload, and a client written from the shape of the problem
/// rather than from their own opens their app to a blank screen. Their client
/// knows the format, so it writes it.
///
/// Two pieces of setup no package can do for you:
///
///  * `cbwallet` in `LSApplicationQueriesSchemes`.
///  * A universal link your app owns, passed as `callback`, served with an
///    `apple-app-site-association` that claims its path. For Coinbase this is
///    not optional: the callback is that link.
public actor CoinbaseWalletConnector: WalletConnector {
    public init(
        callback: URL,
        chainId: Int64 = 8453,
        rpcUrl: URL? = nil,
        host: URL = URL(string: "cbwallet://wsegue")!,
        session: URLSession = .shared
    ) {
        self.callback = callback
        self.chainId = chainId
        self.rpcUrl = rpcUrl
        self.host = host
        self.session = session
    }

    /// Where Coinbase hands the answer back: a universal link your app owns,
    /// as `https://wallet.yourapp.com/connect/`.
    private let callback: URL
    private let chainId: Int64

    /// Where to read the chain. Their SDK carries requests a wallet signs, not
    /// questions a node answers, so a balance needs a node.
    private let rpcUrl: URL?
    private let host: URL
    private let session: URLSession

    private var connected: String?

    // MARK: - WalletConnector

    public var address: String? { connected }

    public var chain: String? {
        connected == nil ? nil : "eip155:\(chainId)"
    }

    public var family: ChainFamily { .evm }

    public var name: String { "Coinbase Wallet" }

    /// Whether the wallet is on this phone, as their SDK reports it. More
    /// reliable than probing the scheme, which another app can register.
    public var isInstalled: Bool {
        CoinbaseWalletSDK.isCoinbaseWalletInstalled()
    }

    public func connect() async throws -> WalletConnection {
        try await connect(fresh: false)
    }

    /// `fresh` drops the session in hand first, so somebody adding a second
    /// wallet is asked again rather than handed the one they are already on.
    public func connect(fresh: Bool) async throws -> WalletConnection {
        configure()
        if fresh { try await disconnect() }

        if !fresh, let connected, CoinbaseWalletSDK.shared.isConnected() {
            return connection(for: connected)
        }

        // The handshake carries its first request with it, so connecting and
        // reading the account are one trip to the wallet rather than two.
        let account: CoinbaseAccount? = try await withCheckedThrowingContinuation {
            continuation in
            CoinbaseWalletSDK.shared.initiateHandshake(
                initialActions: [Action(jsonRpc: .eth_requestAccounts)]
            ) { result, account in
                switch result {
                case .success:
                    continuation.resume(returning: account)
                case .failure(let error):
                    continuation.resume(throwing: Self.refusal(error))
                }
            }
        }

        guard let address = account?.address.lowercased(), !address.isEmpty
        else {
            throw WalletKitError(
                .walletRejected, "Coinbase Wallet returned no account."
            )
        }

        connected = address
        return connection(for: address)
    }

    public func disconnect() async throws {
        if CoinbaseWalletSDK.isConfigured {
            // Already gone is the state being asked for, so a refusal here
            // is not worth passing on.
            _ = CoinbaseWalletSDK.shared.resetSession()
        }
        connected = nil
    }

    public func signPersonalMessage(_ message: String) async throws -> String {
        let from = try requireAddress("signing")
        // The typed case rather than a dictionary: the protocol names its
        // parameters, and a hand-written pair is a pair in the wrong order.
        return try await request(
            .personal_sign(address: from, message: message),
            missing: "No signature"
        )
    }

    public func sendTransaction(
        to: String, data: String, value: String?
    ) async throws -> String {
        let from = try requireAddress("paying")

        return try await request(
            .eth_sendTransaction(
                fromAddress: from,
                toAddress: to,
                // Their protocol counts wei in decimal, and everything on this
                // side of the kit speaks hex.
                weiValue: Self.decimal(value) ?? "0",
                data: data,
                nonce: nil,
                gasPriceInWei: nil,
                maxFeePerGas: nil,
                maxPriorityFeePerGas: nil,
                gasLimit: nil,
                chainId: String(chainId),
                actionSource: nil
            ),
            missing: "No transaction"
        )
    }

    /// Reading the chain goes through a node, never the wallet: a balance is a
    /// question with an answer, and a prompt in front of one teaches people to
    /// approve things without reading them.
    public func ethCall(to: String, data: String) async throws -> String {
        guard let rpcUrl else {
            throw WalletKitError(
                .unavailable, "Give this connector an rpcUrl to read the chain."
            )
        }

        var request = URLRequest(url: rpcUrl)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "eth_call",
            "params": [["to": to, "data": data], "latest"],
        ])

        // An unreachable node is not a failed connection: a balance nobody
        // could read is empty rather than an error on a connect screen.
        guard
            let (body, _) = try? await session.data(for: request),
            let json = try? JSONSerialization.jsonObject(with: body)
                as? [String: Any],
            let result = json["result"] as? String
        else { return "0x" }
        return result
    }

    // MARK: - Links

    /// Hands an incoming link to their SDK. Call it from `onOpenURL`.
    ///
    /// True where it was theirs. False means the link belongs to something
    /// else in the app, which is a fact the caller needs, not an error.
    @discardableResult
    public nonisolated static func complete(_ url: URL) -> Bool {
        guard CoinbaseWalletSDK.isConfigured else { return false }
        return (try? CoinbaseWalletSDK.shared.handleResponse(url)) ?? false
    }

    // MARK: - Private

    /// Configures their SDK, once. Theirs asserts on a second call.
    private func configure() {
        guard !CoinbaseWalletSDK.isConfigured else { return }
        CoinbaseWalletSDK.configure(host: host, callback: callback)
    }

    private func request(
        _ rpc: Web3JSONRPC, missing: String
    ) async throws -> String {
        let account = CoinbaseAccount(
            chain: "eth", networkId: UInt(chainId),
            address: try requireAddress("signing")
        )

        let value: JSONString = try await withCheckedThrowingContinuation {
            continuation in
            CoinbaseWalletSDK.shared.makeRequest(
                Request(actions: [Action(jsonRpc: rpc)], account: account)
            ) { result in
                switch result {
                case .success(let message):
                    switch message.content.first {
                    case .success(let json):
                        continuation.resume(returning: json)
                    case .failure(let error):
                        continuation.resume(throwing: Self.refusal(error))
                    case nil:
                        continuation.resume(
                            throwing: WalletKitError(
                                .walletRejected,
                                "\(missing) came back from Coinbase Wallet."
                            )
                        )
                    }
                case .failure(let error):
                    continuation.resume(throwing: Self.refusal(error))
                }
            }
        }

        // Their SDK answers in JSON, so a signature arrives quoted.
        if let unquoted = try? value.decode(as: String.self), !unquoted.isEmpty {
            return unquoted
        }
        guard !value.rawValue.isEmpty else {
            throw WalletKitError(
                .walletRejected, "\(missing) came back from Coinbase Wallet."
            )
        }
        return value.rawValue
    }

    private func connection(for address: String) -> WalletConnection {
        WalletConnection(
            address: address, chain: "eip155:\(chainId)", connector: name
        )
    }

    private func requireAddress(_ doing: String) throws -> String {
        guard let connected else {
            throw WalletKitError(
                .walletNotConnected,
                "Connect Coinbase Wallet before \(doing)."
            )
        }
        return connected
    }

    /// Their refusal, in their words. A wallet that says why is more use to
    /// the person holding it than anything this package could invent.
    private static func refusal(_ error: Swift.Error) -> WalletKitError {
        if let action = error as? ActionError, !action.message.isEmpty {
            return WalletKitError(.walletRejected, action.message)
        }
        let text = (error as NSError).localizedDescription
        return WalletKitError(
            .walletRejected,
            text.isEmpty ? "Coinbase Wallet refused the request." : text
        )
    }

    /// A wei amount as decimal text, from hex or from decimal.
    ///
    /// By hand because no Swift integer holds a uint256, and through a Double
    /// it is quietly the wrong number: on somebody's payment, the worst kind
    /// of wrong.
    static func decimal(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        guard value.hasPrefix("0x") || value.hasPrefix("0X") else {
            return value.allSatisfy(\.isNumber) ? value : nil
        }

        var digits: [UInt8] = [0]
        for character in value.dropFirst(2) {
            guard let hex = character.hexDigitValue else { return nil }
            var carry = hex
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
}
#endif

import Foundation

/// Reclack Wallet, as one object: connect a wallet, prove it, hold the session.
///
/// The two halves are separate on purpose. The connector signs and knows
/// nothing about Reclack; the client verifies and knows nothing about
/// wallets. This is the only place that puts the two together.
public final class ReclackWalletKit: Sendable {
    public init(connector: WalletConnector, client: ReclackClient) {
        self.connector = connector
        self.client = client
    }

    /// The usual construction: an API url, a connector, and the keychain.
    public convenience init(
        baseURL: URL,
        connector: WalletConnector,
        store: SessionStore = KeychainSessionStore(),
        appName: String? = nil
    ) {
        self.init(
            connector: connector,
            client: ReclackClient(baseURL: baseURL, store: store, appName: appName)
        )
    }

    public let connector: WalletConnector
    /// Every call to the client, for the screens that need more than sign-in.
    public let client: ReclackClient

    /// Whether a session is stored. True does not prove it still works: the
    /// Reclack decides that on the next call, which is why restore() exists.
    public func hasSession() async throws -> Bool {
        try await client.hasSession()
    }

    /// Connects a wallet if none is connected, then signs in with it.
    public func connectAndSignIn() async throws -> SignInResult {
        let connection: WalletConnection
        if let address = await connector.address {
            connection = WalletConnection(
                address: address,
                chain: await connector.chain ?? "",
                connector: await connector.name,
                family: await connector.family
            )
        } else {
            connection = try await connector.connect()
        }
        return try await signIn(connection)
    }

    /// Proves a connected wallet to Reclack and opens a session.
    ///
    /// The message is signed exactly as it was minted and echoed back
    /// unchanged: Reclack compares it against its own copy, so a rebuilt one
    /// is refused.
    public func signIn(_ connection: WalletConnection) async throws -> SignInResult {
        let challenge = try await client.challenge(
            address: connection.address,
            chainId: connection.chainId,
            family: connection.family,
            chain: connection.chain
        )
        let signature = try await sign(challenge.message)
        return try await client.verify(
            address: connection.address,
            message: challenge.message,
            signature: signature,
            connector: connection.connector
        )
    }

    /// Adds another wallet to the account that is already signed in. Takes its
    /// own signature, because a session alone is not proof of a second wallet.
    public func linkConnectedWallet(label: String? = nil) async throws -> Wallet {
        guard let address = await connector.address else {
            throw WalletKitError(.walletNotConnected, "Connect a wallet before adding it.")
        }
        // Built rather than read field by field, so the numeric id comes
        // from the same place it does at sign-in: the CAIP-2 chain.
        let connection = WalletConnection(
            address: address,
            chain: await connector.chain ?? "",
            connector: await connector.name,
            family: await connector.family
        )
        let challenge = try await client.challenge(
            address: address,
            chainId: connection.chainId,
            family: connection.family,
            chain: connection.chain
        )
        let signature = try await sign(challenge.message)
        return try await client.linkWallet(
            address: address,
            message: challenge.message,
            signature: signature,
            connector: connection.connector,
            label: label
        )
    }

    /// Reads the account behind the stored session, or nil when there is none.
    ///
    /// What a cold start calls: a stored token is not a live session, and this
    /// is the call that finds out, refreshing once if it has expired.
    public func restore() async throws -> AccountSnapshot? {
        guard try await client.hasSession() else { return nil }
        do {
            return try await client.me()
        } catch let error as WalletKitError where error.needsSignIn {
            return nil
        }
    }

    /// Ends the Reclack session, and the wallet connection with it.
    public func signOut(everywhere: Bool = false) async throws {
        try await client.signOut(everywhere: everywhere)
        try? await connector.disconnect()
    }

    private func sign(_ message: String) async throws -> String {
        do {
            return try await connector.signPersonalMessage(message)
        } catch let error as WalletKitError {
            throw error
        } catch {
            throw WalletKitError(
                .walletRejected,
                "The wallet did not sign. Open it and approve the request."
            )
        }
    }
}

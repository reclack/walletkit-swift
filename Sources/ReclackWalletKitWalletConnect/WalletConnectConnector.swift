// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import Combine
import Foundation
import ReclackWalletKit
import WalletConnectSign

#if canImport(UIKit)
import UIKit
#endif

/// WalletConnect, paired straight to the wallet somebody already chose.
///
/// The relay client, not AppKit's modal. AppKit owns a wallet picker, so
/// choosing MetaMask in the kit's sheet would open a second sheet to choose it
/// again. The browser package carries the same note beside `showQrModal:
/// false`: the bundled modal is a second design to keep in step with ours, and
/// most of the weight.
///
/// So this takes the pairing uri the relay hands back and deep-links the
/// chosen wallet with it, which is the whole of what AppKit's sheet was doing
/// after the tap.
///
/// Three pieces of setup no package can do for you, and the first will crash
/// your app if you skip it:
///
///  * **An App Group**, passed as `appGroup`, with the capability enabled on
///    the App ID. Their SDK opens `UserDefaults(suiteName:)` on it and calls
///    `fatalError` when that returns nil, and it keys the keychain on it too.
///  * **Every wallet scheme in `LSApplicationQueriesSchemes`**, or the kit's
///    picker reports nothing installed.
///  * **A `projectId`** from a Reown account. The relay refuses the socket
///    without one.
public actor WalletConnectConnector: WalletConnector {
    public init(
        projectId: String,
        identity: WalletAppIdentity,
        appGroup: String,
        walletScheme: String,
        walletName: String,
        chainId: Int64 = 8453,
        configuresSign: Bool = true
    ) {
        self.projectId = projectId
        self.identity = identity
        self.appGroup = appGroup
        self.walletScheme = walletScheme
        self.walletName = walletName
        self.chainId = chainId
        self.configuresSign = configuresSign
    }

    private let projectId: String
    private let identity: WalletAppIdentity
    private let appGroup: String

    /// The wallet's own scheme, as `metamask://`. Empty opens nothing and
    /// leaves the pairing for a wallet already watching the relay, which is
    /// what a desktop wallet does.
    private let walletScheme: String

    private let walletName: String
    private let chainId: Int64

    /// False where the app configures `Sign` itself. Their configuration is
    /// process-wide and asserts on a second call, so an app that already
    /// speaks WalletConnect elsewhere has to own it.
    private let configuresSign: Bool

    /// How long the relay has to hand back a pairing.
    ///
    /// Not somebody's wait: reaching the relay happens before anybody is
    /// asked to do anything, so a relay that never answers is a failure rather
    /// than a person taking their time. Approving in the wallet is their wait,
    /// and it is never timed.
    public static let relayTimeout: Duration = .seconds(12)

    // MARK: - WalletConnector

    public var address: String? {
        guard let session else { return nil }
        return Self.account(in: session, on: chainId)
    }

    public var chain: String? {
        session == nil ? nil : "eip155:\(chainId)"
    }

    public var family: ChainFamily { .evm }

    public var name: String { walletName }

    public func connect() async throws -> WalletConnection {
        try await connect(fresh: false)
    }

    /// `fresh` drops the session in hand first, so somebody adding a second
    /// wallet is asked again rather than handed the one they are already on.
    public func connect(fresh: Bool) async throws -> WalletConnection {
        try configureIfNeeded()
        if fresh { try await disconnect() }

        if !fresh, let connection = restored() { return connection }

        // Subscribed before the proposal goes out: a wallet already open can
        // settle before this side would otherwise be listening, and a session
        // nobody is waiting for is a session that never arrives.
        listen()

        let uri = try await withRelayTimeout {
            try await Sign.instance.connect(
                namespaces: [
                    "eip155": ProposalNamespace(
                        chains: [self.blockchain],
                        methods: [
                            "personal_sign",
                            "eth_sendTransaction",
                            "eth_signTypedData_v4",
                        ],
                        events: ["chainChanged", "accountsChanged"]
                    )
                ]
            )
        }

        try await open(pairing: uri)

        // Unbounded on purpose: what happens now is somebody reading an
        // approval screen, and a timer on that is a timer on a person.
        // `disconnect()` is the way out, which is what dismissing the kit's
        // sheet calls.
        let settled = try await waitForSession()
        session = settled

        guard let connection = restored() else {
            throw WalletKitError(
                .walletRejected, "\(walletName) returned no account."
            )
        }
        return connection
    }

    public func disconnect() async throws {
        // Anybody waiting is waiting on a screen that is going away, so they
        // are told before the session is dropped.
        fail(
            with: WalletKitError(
                .walletRejected, "The \(walletName) request was dismissed."
            )
        )

        if let topic = session?.topic {
            // Already gone is the state being asked for, and an unreachable
            // relay is not a reason to keep a session this side has dropped.
            try? await Sign.instance.disconnect(topic: topic)
        }
        session = nil
    }

    public func signPersonalMessage(_ message: String) async throws -> String {
        let from = try requireAddress("signing")
        // Order is message first, address second. Reversed, a wallet signs the
        // address and the engine recovers somebody else.
        return try await request("personal_sign", params: [message, from])
    }

    public func sendTransaction(
        to: String, data: String, value: String?
    ) async throws -> String {
        let from = try requireAddress("paying")

        var call = ["from": from, "to": to, "data": data]
        if let value { call["value"] = value }
        return try await request("eth_sendTransaction", params: [call])
    }

    /// Reading the chain goes through a node, never the wallet: a balance is a
    /// question with an answer, and a prompt in front of one teaches people to
    /// approve things without reading them.
    public func ethCall(to: String, data: String) async throws -> String {
        throw WalletKitError(
            .unavailable, "Read the chain through a node, not the wallet."
        )
    }

    // MARK: - Private

    private var session: Session?
    private var subscriptions: Set<AnyCancellable> = []
    private var pendingSession: CheckedContinuation<Session, Error>?
    private var pendingRequests: [String: CheckedContinuation<String, Error>] = [:]

    private var blockchain: Blockchain {
        // Forced because the string is built here from an integer, so the only
        // way this is nil is a chainId that is not a number.
        Blockchain("eip155:\(chainId)")!
    }

    private static let configured = Configured()

    /// Configures their three singletons, once per process.
    private func configureIfNeeded() throws {
        guard configuresSign, Self.configured.claim() else { return }

        Networking.configure(
            groupIdentifier: appGroup,
            projectId: projectId,
            socketFactory: RelaySocketFactory()
        )

        // A redirect is what sends the person back after they approve, and
        // their metadata requires one: without it the person approves in the
        // wallet and is left looking at the wallet. They validate the
        // universal link, so a bad one fails here rather than silently
        // stranding everybody who connects.
        let redirect: AppMetadata.Redirect
        do {
            redirect = try AppMetadata.Redirect(
                native: identity.nativeScheme, universal: identity.universalLink
            )
        } catch {
            throw WalletKitError(
                .invalidRequest,
                """
                This app's universal link is not one WalletConnect accepts. \
                Give WalletAppIdentity a universalLink like \
                https://wallet.yourapp.com/connect/.
                """
            )
        }

        Pair.configure(
            metadata: AppMetadata(
                name: identity.name,
                description: identity.description,
                url: identity.url,
                icons: identity.icons,
                redirect: redirect
            )
        )
        Sign.configure(crypto: SignCrypto())
    }

    /// Subscribes to the four things that end a wait, once.
    private func listen() {
        guard subscriptions.isEmpty else { return }

        Sign.instance.sessionSettlePublisher
            .sink { [weak self] settled in
                Task { await self?.settle(settled.session) }
            }
            .store(in: &subscriptions)

        Sign.instance.sessionResponsePublisher
            .sink { [weak self] response in
                Task { await self?.answer(response) }
            }
            .store(in: &subscriptions)

        // A refusal is a real answer, and the reason the wait ends. Without
        // this the person declines in the wallet, comes back, and finds a
        // spinner that outlives the decision they already made.
        Sign.instance.sessionRejectionPublisher
            .sink { [weak self] _, reason in
                Task {
                    await self?.fail(
                        with: WalletKitError(.walletRejected, reason.message)
                    )
                }
            }
            .store(in: &subscriptions)

        Sign.instance.sessionDeletePublisher
            .sink { [weak self] topic, _ in
                Task { await self?.forget(topic) }
            }
            .store(in: &subscriptions)
    }

    private func settle(_ settled: Session) {
        session = settled
        pendingSession?.resume(returning: settled)
        pendingSession = nil
    }

    private func answer(_ response: Response) {
        guard let waiting = pendingRequests.removeValue(forKey: response.id.string)
        else { return }

        switch response.result {
        case .response(let value):
            // Their envelope is JSON, so a signature arrives as a JSON string.
            if let text = try? value.get(String.self), !text.isEmpty {
                waiting.resume(returning: text)
            } else {
                waiting.resume(
                    throwing: WalletKitError(
                        .walletRejected, "\(walletName) returned nothing."
                    )
                )
            }
        case .error(let error):
            // The wallet's own words, which are more use to the person
            // holding it than anything this package could invent.
            waiting.resume(
                throwing: WalletKitError(.walletRejected, error.message)
            )
        }
    }

    private func forget(_ topic: String) {
        guard session?.topic == topic else { return }
        session = nil
        fail(
            with: WalletKitError(
                .walletNotConnected, "\(walletName) ended the session."
            )
        )
    }

    /// Ends every wait with the same reason. Called where the session goes
    /// away under them, so nothing is left holding a continuation forever.
    private func fail(with error: WalletKitError) {
        pendingSession?.resume(throwing: error)
        pendingSession = nil

        for waiting in pendingRequests.values { waiting.resume(throwing: error) }
        pendingRequests.removeAll()
    }

    private func waitForSession() async throws -> Session {
        if let session { return session }

        return try await withCheckedThrowingContinuation { continuation in
            // Only one connect can be in flight: a second would strand the
            // first, so the first is told rather than dropped.
            if let waiting = pendingSession {
                waiting.resume(
                    throwing: WalletKitError(
                        .walletRejected, "Another connection was started."
                    )
                )
            }
            pendingSession = continuation
        }
    }

    private func request(
        _ method: String, params: [some Codable & Sendable]
    ) async throws -> String {
        guard let topic = session?.topic else {
            throw WalletKitError(
                .walletNotConnected, "Connect \(walletName) first."
            )
        }

        let call = try Request(
            topic: topic,
            method: method,
            params: AnyCodable(params),
            chainId: blockchain
        )

        do {
            try await Sign.instance.request(params: call)
        } catch {
            throw WalletKitError(
                .walletRejected,
                "\(walletName) could not be reached. Check your network."
            )
        }

        // The wallet is another app: it has to be in front of the person
        // before they can approve anything.
        await openWallet()

        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[call.id.string] = continuation
        }
    }

    /// Hands the pairing to the wallet the person picked.
    ///
    /// `wc?uri=` is the form every WalletConnect wallet registers. A wallet
    /// with no scheme in the catalogue is left to find the pairing itself,
    /// which is what a desktop wallet watching the relay already does.
    private func open(pairing uri: WalletConnectURI) async throws {
        guard !walletScheme.isEmpty else { return }

        guard
            let link = URL(string: "\(walletScheme)wc?uri=\(uri.deeplinkUri)"),
            await Self.openURL(link)
        else {
            throw WalletKitError(
                .walletNotConnected,
                "\(walletName) could not be opened. Is it installed?"
            )
        }
    }

    private func openWallet() async {
        guard !walletScheme.isEmpty, let link = URL(string: walletScheme) else {
            return
        }
        // The request still goes over the relay, so a wallet that would not
        // open is not a failed request: it may already be open.
        _ = await Self.openURL(link)
    }

    @MainActor
    private static func openURL(_ url: URL) async -> Bool {
        #if canImport(UIKit)
        return await UIApplication.shared.open(url)
        #else
        return false
        #endif
    }

    /// The session their storage already holds for this chain, adopted.
    ///
    /// Their SDK persists sessions across launches, so somebody who connected
    /// yesterday should not be asked again today.
    private func restored() -> WalletConnection? {
        if session == nil {
            session = Sign.instance.getSessions().first {
                Self.account(in: $0, on: chainId) != nil
            }
        }

        guard let session, let address = Self.account(in: session, on: chainId)
        else { return nil }

        return WalletConnection(
            address: address, chain: "eip155:\(chainId)", connector: walletName
        )
    }

    private func requireAddress(_ doing: String) throws -> String {
        guard let session, let address = Self.account(in: session, on: chainId)
        else {
            throw WalletKitError(
                .walletNotConnected, "Connect \(walletName) before \(doing)."
            )
        }
        return address
    }

    private func withRelayTimeout<T: Sendable>(
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: Self.relayTimeout)
                throw WalletKitError(
                    .unavailable,
                    """
                    Could not reach the connection service. Check your \
                    network and try again.
                    """
                )
            }

            guard let first = try await group.next() else {
                throw WalletKitError(.unavailable, "The connection failed.")
            }
            group.cancelAll()
            return first
        }
    }

    /// The address this session holds on a chain, lowercased.
    ///
    /// Accounts are CAIP-10, as `eip155:8453:0xabc…`, and the address is the
    /// last field rather than the whole string.
    static func account(in session: Session, on chainId: Int64) -> String? {
        guard let namespace = session.namespaces["eip155"] else { return nil }

        let wanted = "eip155:\(chainId)"
        let matching = namespace.accounts.first {
            $0.blockchain.absoluteString == wanted
        }
        // Any account at all where the wallet settled on another chain: a
        // wallet on the wrong network is connected, and switching is a thing
        // the person can be asked to do. Nothing connected is not.
        guard let account = matching ?? namespace.accounts.first else {
            return nil
        }
        return account.address.lowercased()
    }
}

/// A one-shot latch over their process-wide configuration.
///
/// Not an actor: `configureIfNeeded` is called from inside one already, and an
/// await here would let a second connect slip past the check.
private final class Configured: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    /// True exactly once, to whoever asks first.
    func claim() -> Bool {
        lock.withLock {
            defer { taken = true }
            return !taken
        }
    }
}
#endif

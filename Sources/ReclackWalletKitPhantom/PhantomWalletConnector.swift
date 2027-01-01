// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import Foundation
import ReclackWalletKit
import TweetNacl

#if canImport(UIKit)
import UIKit
#endif

/// Phantom, over its own deep links.
///
/// Not WalletConnect: Phantom never offered it, so a picker that assumes a
/// relay opens Phantom to a screen that does nothing. This speaks the protocol
/// Phantom publishes instead, which is a browser-style hand-off with an
/// encrypted envelope either way.
///
/// How it works, because the shape is unusual: this app makes an X25519
/// keypair, sends the public half in a link, and Phantom answers with its own
/// plus a payload sealed to the shared secret. Every later request is sealed
/// the same way, so nothing between the two apps can read or forge one.
///
/// Two pieces of setup no package can do for you:
///
///  * **`phantom` in `LSApplicationQueriesSchemes`**, or the kit's picker
///    reports it missing on a phone that has it.
///  * **A scheme your app handles**, passed as `redirectScheme`, and
///    `complete(_:)` called from wherever incoming links arrive.
public actor PhantomWalletConnector: WalletConnector {
    public init(
        redirectScheme: String,
        cluster: String = "mainnet-beta",
        appUrl: String = "https://reclack.com"
    ) {
        self.redirectScheme = redirectScheme
        self.cluster = cluster
        self.appUrl = appUrl
    }

    /// Where Phantom sends the answer: your app's own scheme, as
    /// `yourapp://phantom`. It must be a link your app already handles.
    private let redirectScheme: String

    /// mainnet-beta, devnet or testnet.
    private let cluster: String

    /// The site Phantom shows on its approval screen.
    private let appUrl: String

    /// How long Phantom has to answer.
    ///
    /// Bounded, unlike the relay connectors, because a wallet that never
    /// answers leaves a spinner with no end: the person approved it over there
    /// and this side waits forever.
    public static let answerTimeout: Duration = .seconds(120)

    private static let base = "https://phantom.app/ul/v1"

    // MARK: - WalletConnector

    public var address: String? { connected }

    public var chain: String? { connected == nil ? nil : "solana:\(cluster)" }

    public var family: ChainFamily { .svm }

    public var name: String { "Phantom" }

    public func connect() async throws -> WalletConnection {
        try await connect(fresh: false)
    }

    /// `fresh` drops the session in hand first, so somebody adding a second
    /// wallet is asked again rather than handed the one they are already on.
    public func connect(fresh: Bool) async throws -> WalletConnection {
        if fresh { try await disconnect() }
        if let connection = current(), !fresh { return connection }

        let keys = try NaclBox.keyPair()
        secret = keys.secretKey
        publicKey = keys.publicKey

        let answer = try await send(
            "connect",
            params: [
                "app_url": appUrl,
                "dapp_encryption_public_key": Base58.encode(keys.publicKey),
                "cluster": cluster,
                "redirect_link": "\(redirectScheme)/connect",
            ],
            waitingOn: "connect"
        )

        // The reply is sealed to a secret only these two keys can make, so a
        // link somebody else sends this app cannot open a session in it.
        guard
            let theirKey = answer["phantom_encryption_public_key"],
            let nonce = answer["nonce"],
            let sealed = answer["data"]
        else {
            throw WalletKitError(
                .walletRejected, "Phantom did not complete the connection."
            )
        }

        let peer = try bytes(theirKey)
        let opened = try unseal(sealed, nonce: nonce, from: peer)

        peerKey = peer
        session = opened["session"] as? String
        connected = opened["public_key"] as? String

        guard let connection = current() else {
            // Cleared, so a half-open session is not left looking connected.
            peerKey = nil
            session = nil
            throw WalletKitError(
                .walletRejected, "Phantom returned no account."
            )
        }
        return connection
    }

    public func disconnect() async throws {
        // Anybody waiting is waiting on a screen that is going away, so they
        // are told before the keys are dropped.
        fail(
            with: WalletKitError(
                .walletRejected, "The Phantom request was dismissed."
            )
        )
        secret = nil
        publicKey = nil
        peerKey = nil
        session = nil
        connected = nil
    }

    public func signPersonalMessage(_ message: String) async throws -> String {
        guard let secret, let ours = publicKey, let peerKey, let session
        else {
            throw WalletKitError(
                .walletNotConnected, "Connect Phantom before signing."
            )
        }

        let payload = try seal(
            [
                "session": session,
                "message": Base58.encode(Data(message.utf8)),
                "display": "utf8",
            ],
            to: peerKey,
            from: secret
        )

        let answer = try await send(
            "signMessage",
            params: [
                "dapp_encryption_public_key": Base58.encode(ours),
                "nonce": payload.nonce,
                "payload": payload.data,
                "redirect_link": "\(redirectScheme)/sign",
            ],
            waitingOn: "sign"
        )

        guard let nonce = answer["nonce"], let sealed = answer["data"] else {
            throw WalletKitError(
                .walletRejected, "Phantom did not return a signature."
            )
        }

        let opened = try unseal(sealed, nonce: nonce, from: peerKey)
        guard
            let signature = opened["signature"] as? String, !signature.isEmpty
        else {
            throw WalletKitError(
                .walletRejected, "Phantom did not return a signature."
            )
        }
        return signature
    }

    /// Phantom is Solana, and nothing here settles there yet.
    public func sendTransaction(
        to: String, data: String, value: String?
    ) async throws -> String {
        throw WalletKitError(
            .unavailable, "Paying from Solana is not supported yet."
        )
    }

    public func ethCall(to: String, data: String) async throws -> String {
        throw WalletKitError(
            .unavailable, "Solana does not answer eth_call."
        )
    }

    // MARK: - Links

    /// Hands the answer back to whichever request is waiting for it.
    ///
    /// Call it from wherever your app receives incoming links. A link for a
    /// request nobody is waiting on is dropped rather than acted on: an app
    /// that acts on any link it is sent is an app anybody can drive.
    ///
    /// True where the link was Phantom's. False means it belongs to something
    /// else in the app, which is a fact the caller needs, not an error.
    @discardableResult
    public nonisolated func complete(_ url: URL) -> Bool {
        guard let key = Self.key(for: url) else { return false }
        Task { await deliver(key: key, from: url) }
        return true
    }

    // MARK: - Private

    private var secret: Data?
    private var publicKey: Data?
    private var peerKey: Data?
    private var session: String?
    private var connected: String?
    private var waiting: [String: CheckedContinuation<[String: String], Error>] = [:]

    /// Which request a link answers, from its last path segment.
    private nonisolated static func key(for url: URL) -> String? {
        guard let last = url.pathComponents.last, last != "/" else { return nil }
        return ["connect", "sign"].contains(last) ? last : nil
    }

    private func deliver(key: String, from url: URL) {
        guard let continuation = waiting.removeValue(forKey: key) else { return }

        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        var answer: [String: String] = [:]
        for item in fields { answer[item.name] = item.value ?? "" }

        // Phantom's own words where it refused, which are more use to the
        // person holding it than anything this package could invent.
        if let message = answer["errorMessage"], !message.isEmpty {
            continuation.resume(
                throwing: WalletKitError(.walletRejected, message)
            )
            return
        }
        continuation.resume(returning: answer)
    }

    /// Opens one request and waits for its answer.
    private func send(
        _ method: String, params: [String: String], waitingOn key: String
    ) async throws -> [String: String] {
        var components = URLComponents(string: "\(Self.base)/\(method)")
        components?.queryItems = params.map {
            URLQueryItem(name: $0.key, value: $0.value)
        }
        guard let url = components?.url else {
            throw WalletKitError(
                .invalidRequest, "Phantom could not be addressed."
            )
        }

        return try await withThrowingTaskGroup(of: [String: String].self) {
            group in
            group.addTask { [self] in try await answer(key: key, opening: url) }
            group.addTask { [self] in
                try await Task.sleep(for: Self.answerTimeout)
                await resume(key, with: Self.silence)
                throw Self.silence
            }

            guard let first = try await group.next() else {
                throw WalletKitError(.unavailable, "The request failed.")
            }
            group.cancelAll()
            return first
        }
    }

    /// Registers the wait, then opens the link.
    ///
    /// Both inside the continuation body, which runs before this actor can do
    /// anything else: Phantom can answer faster than a registration queued
    /// behind an await, and an answer nobody is waiting for is an answer that
    /// never arrives.
    private func answer(key: String, opening url: URL) async throws
        -> [String: String]
    {
        try await withCheckedThrowingContinuation { continuation in
            if let previous = waiting[key] {
                previous.resume(
                    throwing: WalletKitError(
                        .walletRejected, "Another Phantom request was started."
                    )
                )
            }
            waiting[key] = continuation

            Task {
                guard await Self.openURL(url) else {
                    resume(
                        key,
                        with: WalletKitError(
                            .walletNotConnected,
                            "Phantom could not be opened. Is it installed?"
                        )
                    )
                    return
                }
            }
        }
    }

    private static let silence = WalletKitError(
        .walletRejected, "Phantom did not answer. Open it and try again."
    )

    private func resume(_ key: String, with error: WalletKitError) {
        waiting.removeValue(forKey: key)?.resume(throwing: error)
    }

    /// Ends every wait with the same reason, so nothing is left holding a
    /// continuation forever.
    private func fail(with error: WalletKitError) {
        for continuation in waiting.values { continuation.resume(throwing: error) }
        waiting.removeAll()
    }

    private func current() -> WalletConnection? {
        guard let connected, peerKey != nil else { return nil }
        return WalletConnection(
            address: connected,
            chain: "solana:\(cluster)",
            connector: name,
            family: .svm
        )
    }

    private func seal(
        _ payload: [String: String], to peer: Data, from secret: Data
    ) throws -> (nonce: String, data: String) {
        let nonce = try NaclUtil.secureRandomData(count: 24)
        let body = try JSONSerialization.data(withJSONObject: payload)
        let sealed = try NaclBox.box(
            message: body, nonce: nonce, publicKey: peer, secretKey: secret
        )
        return (Base58.encode(nonce), Base58.encode(sealed))
    }

    private func unseal(
        _ data: String, nonce: String, from peer: Data
    ) throws -> [String: Any] {
        guard let secret else {
            throw WalletKitError(
                .walletNotConnected, "Connect Phantom before signing."
            )
        }

        guard
            let opened = try? NaclBox.open(
                message: try bytes(data),
                nonce: try bytes(nonce),
                publicKey: peer,
                secretKey: secret
            ),
            let json = try? JSONSerialization.jsonObject(with: opened)
                as? [String: Any]
        else {
            throw WalletKitError(
                .walletRejected, "Phantom sent something this app cannot read."
            )
        }
        return json
    }

    private func bytes(_ value: String) throws -> Data {
        guard let out = Base58.decode(value), !out.isEmpty else {
            throw WalletKitError(
                .walletRejected, "Phantom sent something this app cannot read."
            )
        }
        return out
    }

    @MainActor
    private static func openURL(_ url: URL) async -> Bool {
        #if canImport(UIKit)
        return await UIApplication.shared.open(url)
        #else
        return false
        #endif
    }
}
#endif

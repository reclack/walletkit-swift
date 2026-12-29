import Foundation

/// Where the API lives, unless you are pointed at a sandbox.
public let defaultAPIURL = URL(string: "https://api.reclack.com")!

/// Where the hosted checkout lives.
public let defaultCheckoutOrigin = "https://pay.reclack.com"

/// Reclack, as one object: create a checkout, open one, and know how it
/// ended. The same surface as the browser package.
public struct Reclack: Sendable {
    /// Prefixes that mean somebody has pasted the wrong key.
    private static let secretPrefixes = ["rk_live_", "rk_sandbox_", "sk_"]

    public init(
        publicKey: String? = nil,
        apiURL: URL = defaultAPIURL,
        checkoutOrigin: String = defaultCheckoutOrigin,
        appName: String? = nil,
        session: URLSession = .shared
    ) {
        let key = publicKey?.trimmingCharacters(in: .whitespaces)

        // Caught here rather than at the API, because by then it has already
        // been sent. An app bundle is readable by anybody who downloads it,
        // so a secret key in one is a secret key in everybody's hands.
        if let key, Self.secretPrefixes.contains(where: key.hasPrefix) {
            preconditionFailure(
                "That is a secret key. An app bundle is public; use the "
                    + "publishable key (pk_...)."
            )
        }

        client = ReclackClient(
            baseURL: apiURL,
            // No session: every call this type makes is anonymous, because a
            // checkout reference is the capability.
            store: InMemorySessionStore(),
            session: session,
            appName: appName
        )
        checkout = CheckoutAPI(
            client: client,
            origin: checkoutOrigin,
            publicKey: key
        )
    }

    /// The HTTP client, for calls this package does not wrap.
    public let client: ReclackClient

    /// Creating a checkout, and opening one.
    public let checkout: CheckoutAPI
}

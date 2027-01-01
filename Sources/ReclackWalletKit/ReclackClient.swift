import Foundation

/// The HTTP half of the kit: every call to the Reclack client, and the session
/// handling around it. Knows nothing about wallets.
///
/// An actor, because the refresh has to happen once: two callers expiring
/// together would both exchange, the loser would present a spent token, and the
/// Reclack would read that as theft and revoke the family.
public actor ReclackClient {
    public init(
        baseURL: URL,
        store: SessionStore,
        session: URLSession = .shared,
        appName: String? = nil
    ) {
        self.baseURL = baseURL
        self.store = store
        self.session = session
        self.appName = appName
    }

    private let baseURL: URL
    private let store: SessionStore
    private let session: URLSession
    private let appName: String?

    private var tokens: Tokens?
    private var loaded = false
    private var refreshTask: Task<Tokens?, Never>?

    /// Called when a session ends for a reason the person did not ask for: a
    /// replayed refresh token, a revoked session, an expiry past refreshing.
    public var onSignedOut: (@Sendable (WalletKitError) -> Void)?

    public func setSignedOutHandler(_ handler: @escaping @Sendable (WalletKitError) -> Void) {
        onSignedOut = handler
    }

    public func currentTokens() throws -> Tokens? {
        if !loaded {
            tokens = try store.read()
            loaded = true
        }
        return tokens
    }

    public func hasSession() throws -> Bool {
        try currentTokens() != nil
    }

    /// Drops the session locally. Does not tell the client: use signOut for that.
    public func forget() throws {
        tokens = nil
        loaded = true
        try store.clear()
    }

    // MARK: - Auth

    /// Mints the message a wallet will sign.
    ///
    /// The family is always sent and the CAIP-2 chain only on Solana: on EVM
    /// the numeric id names the chain, and a stray `chain` there is ignored
    /// rather than reconciled.
    public func challenge(
        address: String,
        chainId: Int64? = nil,
        family: ChainFamily = .evm,
        chain: String? = nil
    ) async throws -> Challenge {
        var body: [String: Any] = [
            "address": address,
            "chain_family": family.rawValue,
        ]
        if let chainId, family == .evm { body["chain_id"] = chainId }
        if family == .svm, let chain, !chain.isEmpty { body["chain"] = chain }
        return try await send(.post, "/v1/auth/challenge", body: body, authenticated: false)
    }

    public func verify(
        address: String,
        message: String,
        signature: String,
        connector: String? = nil
    ) async throws -> SignInResult {
        var body: [String: Any] = [
            "address": address,
            "message": message,
            "signature": signature,
        ]
        if let connector { body["connector"] = connector }

        let result: SignInResult = try await send(
            .post, "/v1/auth/verify", body: body, authenticated: false
        )
        try remember(result.tokens)
        return result
    }

    /// Ends this session, or every session on the account.
    public func signOut(everywhere: Bool = false) async throws {
        do {
            let _: Empty = try await send(.post, "/v1/auth/sign-out", body: ["all": everywhere])
        } catch let error as WalletKitError where error.needsSignIn {
            // A session Reclack has already ended is the state being asked for.
        }
        try forget()
    }

    // MARK: - Catalogue

    /// The wallets this app can offer, as public configuration describes them.
    ///
    /// Unauthenticated: a picker has to be drawn before anybody has signed in,
    /// which is the whole point of the row being public.
    public func walletCatalog() async throws -> [CatalogWallet] {
        let rows: CatalogRows = try await send(
            .get,
            "/v1/configurations",
            authenticated: false,
            query: ["name": "wallets"]
        )
        return rows.data.first?.value ?? []
    }

    // MARK: - Account

    public func me() async throws -> AccountSnapshot {
        try await send(.get, "/v1/account")
    }

    public func updateProfile(name: String? = nil, email: String? = nil) async throws -> Account {
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        if let email { body["email"] = email }
        return try await send(.patch, "/v1/account", body: body)
    }

    public func wallets() async throws -> [Wallet] {
        let page: Page<Wallet> = try await send(.get, "/v1/wallets")
        return page.data
    }

    /// Adds a wallet to the signed-in account, on a fresh signature from it.
    public func linkWallet(
        address: String,
        message: String,
        signature: String,
        connector: String? = nil,
        label: String? = nil
    ) async throws -> Wallet {
        var body: [String: Any] = [
            "address": address,
            "message": message,
            "signature": signature,
        ]
        if let connector { body["connector"] = connector }
        if let label { body["label"] = label }
        return try await send(.post, "/v1/wallets", body: body)
    }

    public func unlinkWallet(_ reference: String) async throws {
        let _: Empty = try await send(.delete, "/v1/wallets/\(reference)")
    }

    public func preferences() async throws -> Preferences {
        try await send(.get, "/v1/account/preferences")
    }

    public func updatePreferences(
        defaultWallet: String? = nil,
        chainId: Int64? = nil,
        tokenAddress: String? = nil,
        tokenSymbol: String? = nil,
        theme: String? = nil,
        notifications: [String: Bool]? = nil
    ) async throws -> Preferences {
        var body: [String: Any] = [:]
        if let defaultWallet { body["default_wallet"] = defaultWallet }
        if let chainId { body["chain_id"] = chainId }
        if let tokenAddress { body["token_address"] = tokenAddress }
        if let tokenSymbol { body["token_symbol"] = tokenSymbol }
        if let theme { body["theme"] = theme }
        if let notifications { body["notifications"] = notifications }
        return try await send(.patch, "/v1/account/preferences", body: body)
    }

    public func sessions() async throws -> [SessionInfo] {
        let page: Page<SessionInfo> = try await send(.get, "/v1/sessions")
        return page.data
    }

    public func revokeSession(_ uid: String) async throws {
        let _: Empty = try await send(.delete, "/v1/sessions/\(uid)")
    }

    // MARK: - Plumbing

    private func remember(_ newTokens: Tokens) throws {
        tokens = newTokens
        loaded = true
        try store.write(newTokens)
    }

    /// Exchanges the refresh token, once at a time.
    private func refresh() async -> Tokens? {
        if let refreshTask { return await refreshTask.value }

        let task = Task<Tokens?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.exchangeRefreshToken()
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func exchangeRefreshToken() async -> Tokens? {
        guard let current = try? currentTokens() else { return nil }

        do {
            let request = try build(
                .post,
                "/v1/auth/refresh",
                body: ["refresh_token": current.refreshToken],
                token: nil
            )
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0

            if (200..<300).contains(status) {
                let next = try JSONDecoder.reclack.decode(Tokens.self, from: data)
                try remember(next)
                return next
            }

            let failure = error(from: data, status: status)
            try? forget()
            onSignedOut?(failure)
            return nil
        } catch {
            return nil
        }
    }

    // MARK: Checkout

    /// Reads a merchant's payment session.
    ///
    /// Anonymous: the reference in the link is the capability, so a payment
    /// link opens for somebody who has never signed in here.
    public func checkout(_ reference: String) async throws -> Checkout {
        try await send(.get, "/v1/checkout/\(reference)", authenticated: false)
    }

    /// Hands over the transaction hash the wallet produced.
    public func confirmCheckout(
        reference: String,
        txHash: String,
        network: String? = nil,
        wallet: String? = nil
    ) async throws -> Confirmation {
        var body: [String: Any] = ["tx_hash": txHash]
        if let network { body["network"] = network }
        if let wallet { body["wallet"] = wallet }
        return try await send(
            .post,
            "/v1/checkout/\(reference)/confirm",
            body: body,
            authenticated: false
        )
    }

    /// Creates a checkout with the publishable key.
    public func createCheckout(
        _ params: CheckoutParams,
        publicKey: String
    ) async throws -> CheckoutSession {
        let encoded = try JSONEncoder.reclack.encode(params)
        let body = (try? JSONSerialization.jsonObject(with: encoded))
            as? [String: Any] ?? [:]
        return try await send(
            .post,
            "/v1/checkouts",
            body: body,
            authenticated: false,
            headers: ["API-Key": publicKey]
        )
    }

    private func send<T: Decodable>(
        _ method: Method,
        _ path: String,
        body: [String: Any]? = nil,
        authenticated: Bool = true,
        headers: [String: String]? = nil,
        query: [String: String]? = nil
    ) async throws -> T {
        var token: String?
        if authenticated {
            var current = try currentTokens()
            if let c = current, !c.isFresh { current = await refresh() }
            guard let current else {
                throw WalletKitError(.notSignedIn, "Sign in to continue.")
            }
            token = current.accessToken
        }

        var (data, status) = try await perform(
            method, path, body: body, token: token, headers: headers,
            query: query
        )

        // A 401 means the access token died in flight, so the session is
        // refreshed and the call retried exactly once. More would be a loop
        // against a session that is simply gone.
        if status == 401, authenticated {
            if let refreshed = await refresh() {
                (data, status) = try await perform(
                    method,
                    path,
                    body: body,
                    token: refreshed.accessToken,
                    headers: headers,
                    query: query
                )
            }
        }

        guard (200..<300).contains(status) else {
            throw error(from: data, status: status)
        }
        if T.self == Empty.self { return Empty() as! T }
        do {
            return try JSONDecoder.reclack.decode(T.self, from: data)
        } catch {
            throw WalletKitError(.unknown, "Reclack sent something unexpected.", status: status)
        }
    }

    private func perform(
        _ method: Method,
        _ path: String,
        body: [String: Any]?,
        token: String?,
        headers: [String: String]? = nil,
        query: [String: String]? = nil
    ) async throws -> (Data, Int) {
        let request = try build(
            method, path, body: body, token: token, headers: headers,
            query: query
        )
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw WalletKitError(
                .unavailable,
                "Reclack could not be reached. Check your connection and try again."
            )
        }
    }

    private func build(
        _ method: Method,
        _ path: String,
        body: [String: Any]?,
        token: String?,
        headers: [String: String]? = nil,
        query: [String: String]? = nil
    ) throws -> URLRequest {
        // Built with components rather than appended to the path:
        // appendingPathComponent percent-encodes a "?", which would send the
        // query as part of the path and read as a route that does not exist.
        var url = baseURL.appendingPathComponent(path)
        if let query, !query.isEmpty,
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
            url = parts.url ?? url
        }

        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let appName { request.setValue(appName, forHTTPHeaderField: "Reclack-Client") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        for (name, value) in headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body, !body.isEmpty {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func error(from data: Data, status: Int) -> WalletKitError {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = body?["error"] as? [String: Any]
        let code = error?["code"] as? String
        let message = error?["message"] as? String
        return WalletKitError(
            WalletKitError.reason(forCode: code, status: status),
            message ?? "Something went wrong. Please try again.",
            code: code,
            status: status
        )
    }

    private enum Method: String {
        case get = "GET", post = "POST", patch = "PATCH", delete = "DELETE"
    }
}

/// A response with nothing in it, so a call that returns no body still types.
public struct Empty: Decodable, Sendable {
    public init() {}
}

/// Reclack's list envelope.
struct Page<T: Decodable & Sendable>: Decodable, Sendable {
    let data: [T]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = try c.decodeIfPresent([T].self, forKey: .data) ?? []
    }

    private enum CodingKeys: String, CodingKey { case data }
}

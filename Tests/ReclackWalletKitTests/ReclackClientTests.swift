import Foundation
import Testing

@testable import ReclackWalletKit

/// Answers requests from a script, and records what it was asked.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    private static let lock = NSLock()

    static func record(_ request: URLRequest) {
        lock.withLock { requests.append(request) }
    }

    static func reset(_ handler: @escaping @Sendable (URLRequest) -> (Int, Data)) {
        lock.withLock {
            requests = []
            self.handler = handler
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        StubProtocol.record(request)
        let (status, data) = StubProtocol.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

func stubbedSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return URLSession(configuration: configuration)
}

func json(_ object: [String: Any]) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

func tokenBody(_ access: String, _ refresh: String) -> [String: Any] {
    [
        "access_token": access,
        "refresh_token": refresh,
        "expires_at": Date().addingTimeInterval(900).formatted(
            Date.ISO8601FormatStyle.withFraction
        ),
    ]
}

func errorBody(_ code: String, _ message: String) -> [String: Any] {
    ["error": ["type": "authentication_error", "code": code, "message": message]]
}

func accountBody() -> [String: Any] {
    ["id": "acc_1", "name": "", "email": "", "created_at": "2026-12-28T00:00:00Z"]
}

func walletBody() -> [String: Any] {
    [
        "id": "wlt_1", "address": "0xabc", "chain_family": "evm", "label": "",
        "connector": "MetaMask", "verified_at": "2026-12-28T00:00:00Z",
        "last_used_at": NSNull(),
    ]
}

func client(store: SessionStore) -> ReclackClient {
    ReclackClient(
        baseURL: URL(string: "https://client.test")!,
        store: store,
        session: stubbedSession()
    )
}

func expired() -> Tokens {
    Tokens(
        accessToken: "stale",
        refreshToken: "refresh-1",
        expiresAt: Date().addingTimeInterval(-60)
    )
}

@Suite(.serialized)
struct ReclackClientTests {
    @Test func aVerifiedSignatureStoresTheSession() async throws {
        StubProtocol.reset { _ in
            (200, json(["account": accountBody(), "wallet": walletBody(),
                        "tokens": tokenBody("access-1", "refresh-1"),
                        "new_account": true]))
        }

        let store = InMemorySessionStore()
        let result = try await client(store: store).verify(
            address: "0xabc",
            message: "client.test wants you to sign in",
            signature: "0xsig",
            connector: "MetaMask"
        )

        #expect(result.isNewAccount)
        #expect(result.account.id == "acc_1")
        #expect(try store.read()?.refreshToken == "refresh-1")
    }

    @Test func aFourOhOneRefreshesOnceAndRetries() async throws {
        let meCalls = Counter()
        StubProtocol.reset { request in
            if request.url?.path == "/v1/auth/refresh" {
                return (200, json(tokenBody("access-2", "refresh-2")))
            }
            if meCalls.next() == 1 {
                return (401, json(errorBody("session_expired", "expired")))
            }
            return (200, json([
                "account": accountBody(), "wallets": [], "preferences": [:],
                "active_wallet": "",
            ]))
        }

        let store = InMemorySessionStore(tokens: expired())
        let snapshot = try await client(store: store).me()

        #expect(snapshot.account.id == "acc_1")
        #expect(meCalls.value == 2, "the call is retried exactly once")
        #expect(try store.read()?.accessToken == "access-2")

        let last = StubProtocol.requests.last
        #expect(
            last?.value(forHTTPHeaderField: "Authorization") == "Bearer access-2",
            "the retry carries the new token, not the stale one"
        )
    }

    @Test func aReplayedRefreshTokenSignsOut() async throws {
        StubProtocol.reset { _ in
            (401, json(errorBody("session_replayed", "This session was signed out.")))
        }

        let store = InMemorySessionStore(tokens: expired())
        let client = client(store: store)

        let reported = Box<WalletKitError>()
        await client.setSignedOutHandler { reported.set($0) }

        await #expect(throws: WalletKitError.self) { try await client.me() }

        #expect(reported.value?.reason == .sessionReplayed)
        #expect(try store.read() == nil, "the dead session is dropped")
    }

    @Test func twoExpiredCallsRefreshOnceBetweenThem() async throws {
        let refreshes = Counter()
        StubProtocol.reset { request in
            if request.url?.path == "/v1/auth/refresh" {
                _ = refreshes.next()
                return (200, json(tokenBody("access-2", "refresh-2")))
            }
            return (200, json(["data": []]))
        }

        let client = client(store: InMemorySessionStore(tokens: expired()))
        async let wallets = client.wallets()
        async let sessions = client.sessions()
        _ = try await (wallets, sessions)

        #expect(
            refreshes.value == 1,
            "a second refresh would present a spent token and revoke the family"
        )
    }

    @Test func anUnknownRefusalIsStillClassified() {
        #expect(WalletKitError.reason(forCode: nil, status: 429) == .rateLimited)
        #expect(WalletKitError.reason(forCode: nil, status: 503) == .unavailable)
        #expect(
            WalletKitError.reason(forCode: "challenge_expired", status: 401) == .challengeExpired
        )
        #expect(WalletKitError.reason(forCode: "something_new", status: 400) == .unknown)
    }

    @Test func aTokenNearExpiryIsNotFresh() {
        let nearly = Tokens(
            accessToken: "a",
            refreshToken: "b",
            expiresAt: Date().addingTimeInterval(5)
        )
        #expect(!nearly.isFresh)
    }

    @Test func bothTimestampShapesDecode() throws {
        let withFraction = #"{"message":"m","nonce":"n","expires_at":"2026-12-28T10:00:00.123Z"}"#
        let without = #"{"message":"m","nonce":"n","expires_at":"2026-12-28T10:00:00Z"}"#

        let a = try JSONDecoder.reclack.decode(Challenge.self, from: Data(withFraction.utf8))
        let b = try JSONDecoder.reclack.decode(Challenge.self, from: Data(without.utf8))

        #expect(a.expiresAt.timeIntervalSince(b.expiresAt) < 1)
    }
}

/// Counts across the stub's closure, which runs off the test's own task.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int { lock.withLock { count += 1; return count } }
    var value: Int { lock.withLock { count } }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?

    func set(_ value: T) { lock.withLock { stored = value } }
    var value: T? { lock.withLock { stored } }
}

@Suite("Checkout")
struct CheckoutTests {
    /// A url nobody paid must never read as paid: a payer who closes the tab
    /// comes back the same way one who paid does.
    @Test @MainActor
    func anUnsaidStatusIsCancelled() async {
        let launched = LaunchedCheckout(
            reference: "chk_1",
            url: URL(string: "https://pay.reclack.com/chk_1")!,
            options: LaunchOptions()
        )
        launched.complete(URL(string: "myapp://done")!)

        let outcome = await launched.result
        #expect(outcome.status == .cancelled)
        #expect(outcome.isPaid == false)
    }

    @Test @MainActor
    func aPaidReturnCarriesItsTransaction() async {
        let launched = LaunchedCheckout(
            reference: "chk_1",
            url: URL(string: "https://pay.reclack.com/chk_1")!,
            options: LaunchOptions()
        )
        launched.complete(
            URL(string: "myapp://done?status=paid&transaction=0xabc")!
        )

        let outcome = await launched.result
        #expect(outcome.isPaid)
        #expect(outcome.transaction == "0xabc")
    }

    /// Paying and then closing the tab is still paying.
    @Test @MainActor
    func theFirstOutcomeWins() async {
        let launched = LaunchedCheckout(
            reference: "chk_1",
            url: URL(string: "https://pay.reclack.com/chk_1")!,
            options: LaunchOptions()
        )
        launched.complete(URL(string: "myapp://done?status=paid")!)
        launched.close()

        let outcome = await launched.result
        #expect(outcome.isPaid)
    }

    @Test
    func theHostedUrlCarriesTheTheme() {
        let api = CheckoutAPI(
            client: ReclackClient(
                baseURL: URL(string: "https://api.test")!,
                store: InMemorySessionStore()
            ),
            origin: "https://pay.test/"
        )
        #expect(api.url("chk_1").absoluteString == "https://pay.test/chk_1")
        #expect(
            api.url("chk_1", theme: WalletKitTheme(mode: .dark)).absoluteString
                == "https://pay.test/chk_1?theme=dark"
        )
    }

    /// An app bundle is public, so this must fail before a request leaves.
    @Test
    func initializeWithoutAKeyIsRefused() async {
        let api = CheckoutAPI(
            client: ReclackClient(
                baseURL: URL(string: "https://api.test")!,
                store: InMemorySessionStore()
            ),
            origin: "https://pay.test"
        )
        await #expect(throws: WalletKitError.self) {
            try await api.initialize(CheckoutParams(amount: "20.00"))
        }
    }
}

@Suite("Connect")
struct ConnectTests {
    /// A uint256 is past every Swift integer, so the conversion is done by
    /// hand. If it is wrong, every balance is wrong.
    @Test
    func aHugeBalanceConvertsExactly() {
        #expect(decimalString(fromHex: "00") == "0")
        #expect(decimalString(fromHex: "ff") == "255")
        #expect(
            decimalString(
                fromHex: "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
            )
            == "115792089237316195423570985008687907853269984665640564039457584007913129639935"
        )
    }

    @Test
    func aFamilyKnowsItsNamespace() {
        #expect(ChainFamily.evm.namespace == "eip155")
        #expect(ChainFamily.svm.namespace == "solana")
    }

    /// Asking for a balance with nothing to read reads nothing, rather than
    /// reporting an empty wallet.
    @Test
    func balanceWithoutAnAssetIsNotWanted() {
        let request = ConnectRequest(intent: [.address, .balance])
        #expect(request.wantsBalance == false)

        let withAsset = ConnectRequest(
            intent: [.address, .balance],
            assets: [ConnectAsset(chainId: 8453, token: "0x1", decimals: 6)]
        )
        #expect(withAsset.wantsBalance)
    }
}

@Suite("Payment planning")
struct PaymentPlannerTests {
    let usdc = "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913"
    let merchant = "0x2222222222222222222222222222222222222222"
    let manager = "0x3333333333333333333333333333333333333333"

    func network(contract: String = "") throws -> CheckoutNetwork {
        try JSONDecoder.reclack.decode(
            CheckoutNetwork.self,
            from: Data(
                """
                {"network":"base","chain_id":8453,"token_address":"\(usdc)",
                 "recipient":"\(merchant)","amount_atomic":"25000000",
                 "contract_address":"\(contract)","fee_bps":0}
                """.utf8
            )
        )
    }

    func checkout(rail: String, periods: Int = 0) throws -> Checkout {
        try JSONDecoder.reclack.decode(
            Checkout.self,
            from: Data(
                """
                {"id":"chk_1","rail":"\(rail)","amount":"25.00","currency":"USDC",
                 "amount_atomic":"25000000","interval_seconds":2592000,
                 "approval_periods":\(periods)}
                """.utf8
            )
        )
    }

    /// A one-off is one prompt against the token, and nothing else.
    @Test
    func aTransferIsOneAction() throws {
        let plan = try PaymentPlanner().plan(
            checkout: try checkout(rail: "transfer"),
            network: try network(),
            payer: merchant,
            allowance: "0"
        )

        #expect(plan.actions.count == 1)
        #expect(plan.actions[0].kind == "payment")
        #expect(plan.actions[0].to == usdc)
        #expect(plan.actions[0].data.hasPrefix(Selectors.transfer))
    }

    /// Bounded, never unlimited: the whole point of the approval step.
    @Test
    func aSubscriptionApprovesExactlyWhatItNeeds() throws {
        let plan = try PaymentPlanner().plan(
            checkout: try checkout(rail: "subscription", periods: 3),
            network: try network(contract: manager),
            payer: merchant,
            allowance: "0"
        )

        #expect(plan.actions.count == 2)
        #expect(plan.actions[0].kind == "approval")
        // 25000000 × 3 = 75000000, which is 0x47868c0.
        #expect(plan.actions[0].data.hasSuffix("47868c0"))
        #expect(plan.actions[1].data.hasPrefix(Selectors.subscribeAndPay))
    }

    /// An allowance that already covers it must not prompt again.
    @Test
    func anAllowanceThatCoversItSkipsTheApproval() throws {
        let plan = try PaymentPlanner().plan(
            checkout: try checkout(rail: "subscription", periods: 3),
            network: try network(contract: manager),
            payer: merchant,
            allowance: "75000000"
        )

        #expect(plan.actions.count == 1)
        #expect(plan.actions[0].kind == "payment")
    }

    /// The relayed rail is refused rather than paid another way: the
    /// merchant's fee comes out of that signature's terms.
    @Test
    func theRelayedRailIsRefused() throws {
        #expect(throws: WalletKitError.self) {
            try PaymentPlanner().plan(
                checkout: try checkout(rail: "once"),
                network: try network(),
                payer: merchant,
                allowance: "0"
            )
        }
    }

    @Test
    func decimalArithmeticHoldsPastEveryInteger() {
        let planner = PaymentPlanner()
        let huge = "115792089237316195423570985008687907853269984665640564039457"
        #expect(planner.multiply("25000000", by: 12) == "300000000")
        #expect(planner.compare(huge, "1") == 1)
        #expect(planner.compare("0999", "1000") == -1)
        #expect(planner.compare("100", "100") == 0)
    }

    /// The calldata has to match the hosted checkout byte for byte.
    @Test
    func encodingMatchesTheContract() throws {
        #expect(try ABI.word("255").hasSuffix("ff"))
        #expect(try ABI.word("0").allSatisfy { $0 == "0" })
        #expect(try ABI.addressWord(usdc).count == 64)
        #expect(ABI.bytes32("0xabcd").hasPrefix("abcd"))
        #expect(ABI.externalRef("chk_1").hasPrefix("63686b5f31"))
    }
}

import Foundation
import Testing

@testable import ReclackWalletKit

/// Its own protocol and its own session, not the client suite's.
///
/// Test suites run in parallel, so two of them sharing one stub answer each
/// other's requests: whichever reset last wins, and both fail for reasons
/// neither test is about.
final class CatalogStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    private static let lock = NSLock()

    static func reset(_ handler: @escaping @Sendable (URLRequest) -> (Int, Data)) {
        lock.withLock {
            requests = []
            self.handler = handler
        }
    }

    static var lastRequest: URLRequest? { lock.withLock { requests.last } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        CatalogStub.lock.withLock { CatalogStub.requests.append(request) }
        let (status, data) = CatalogStub.handler?(request) ?? (500, Data())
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

func catalogClient() -> ReclackClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [CatalogStub.self]
    return ReclackClient(
        baseURL: URL(string: "https://catalog.test")!,
        store: InMemorySessionStore(),
        session: URLSession(configuration: configuration)
    )
}

func catalogueBody(_ wallets: [[String: Any]]) -> [String: Any] {
    ["data": [["name": "wallets", "value": wallets]]]
}

func walletRow(
    id: String = "metamask",
    name: String = "MetaMask",
    transport: String = "walletconnect",
    families: [String] = ["evm"]
) -> [String: Any] {
    [
        "id": id,
        "name": name,
        "transport": transport,
        "families": families,
        "schemes": ["ios": "metamask://", "android": "metamask://"],
        "install_url": "https://metamask.io/download",
    ]
}

@Suite(.serialized)
struct CatalogTests {
    @Test func aRowReadsItsTransportAndFamilies() async throws {
        CatalogStub.reset { _ in
            (200, json(catalogueBody([
                walletRow(id: "phantom", name: "Phantom", transport: "phantom",
                          families: ["svm", "evm"]),
            ])))
        }

        let wallets = await WalletCatalog(client: catalogClient()).fetch()

        #expect(wallets.count == 1)
        #expect(wallets.first?.transport == .phantom)
        #expect(wallets.first?.signs(for: .svm) == true)
        #expect(wallets.first?.installUrl == "https://metamask.io/download")
    }

    @Test func theCatalogueIsAskedForByName() async throws {
        CatalogStub.reset { _ in (200, json(catalogueBody([walletRow()]))) }

        _ = await WalletCatalog(client: catalogClient()).fetch()

        let url = CatalogStub.lastRequest?.url?.absoluteString ?? ""
        #expect(url.contains("/v1/configurations"))
        #expect(url.contains("name=wallets"))
        // Public configuration: a picker is drawn before anybody signs in.
        #expect(CatalogStub.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func aTransportThisBuildDoesNotHaveIsNotReachable() async throws {
        CatalogStub.reset { _ in
            (200, json(catalogueBody([
                walletRow(id: "future", name: "Future", transport: "teleport"),
            ])))
        }

        let wallets = await WalletCatalog(client: catalogClient()).fetch()

        // Listed, so somebody can see it exists, and not offered.
        #expect(wallets.first?.transport == .unknown)
        #expect(wallets.first?.reachable == false)
    }

    @Test func aNamelessRowIsDropped() async throws {
        CatalogStub.reset { _ in
            (200, json(catalogueBody([
                walletRow(id: "", name: ""),
                walletRow(),
            ])))
        }

        let wallets = await WalletCatalog(client: catalogClient()).fetch()

        #expect(wallets.map(\.id) == ["metamask"])
    }

    @Test func anUnreachableClientIsAnEmptyCatalogue() async throws {
        CatalogStub.reset { _ in (500, Data()) }

        let wallets = await WalletCatalog(client: catalogClient()).fetch()

        // A picker with nothing in it, never a screen that fails to open.
        #expect(wallets.isEmpty)
    }

    @Test func aConnectionOnSolanaHasNoNumericChainId() {
        let evm = WalletConnection(
            address: "0xabc", chain: "eip155:8453", connector: "MetaMask"
        )
        let svm = WalletConnection(
            address: "So11", chain: "solana:mainnet", connector: "Phantom",
            family: .svm
        )

        #expect(evm.chainId == 8453)
        #expect(svm.chainId == nil)
    }
}

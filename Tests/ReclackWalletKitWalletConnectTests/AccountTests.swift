// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import Foundation
import Testing
import WalletConnectSign

@testable import ReclackWalletKitWalletConnect

/// The account a session holds, which arrives as CAIP-10 and has to come out
/// as an address.
@Suite("Reading the account out of a session")
struct AccountTests {
    @Test("it takes the address out of a CAIP-10 account")
    func theAddress() {
        let session = session(
            accounts: ["eip155:8453:0xAbC0000000000000000000000000000000000001"]
        )
        #expect(
            WalletConnectConnector.account(in: session, on: 8453)
                == "0xabc0000000000000000000000000000000000001"
        )
    }

    @Test("it lowercases, because the engine compares addresses as text")
    func lowercased() {
        let session = session(
            accounts: ["eip155:8453:0xDEADBEEF00000000000000000000000000000000"]
        )
        let address = WalletConnectConnector.account(in: session, on: 8453)
        #expect(address == address?.lowercased())
    }

    @Test("it picks the account on the chain asked for")
    func theRightChain() {
        let session = session(accounts: [
            "eip155:1:0x1111111111111111111111111111111111111111",
            "eip155:8453:0x8453845384538453845384538453845384538453",
        ])
        #expect(
            WalletConnectConnector.account(in: session, on: 8453)
                == "0x8453845384538453845384538453845384538453"
        )
    }

    /// A wallet on the wrong network is connected, and switching is something
    /// the person can be asked to do. Nothing connected is not.
    @Test("a wallet that settled on another chain still counts as connected")
    func anotherChain() {
        let session = session(
            accounts: ["eip155:1:0x1111111111111111111111111111111111111111"]
        )
        #expect(
            WalletConnectConnector.account(in: session, on: 8453)
                == "0x1111111111111111111111111111111111111111"
        )
    }

    @Test("a session with no eip155 namespace holds no address")
    func noNamespace() {
        let empty = Session(
            topic: "topic",
            pairingTopic: "pairing",
            peer: metadata,
            requiredNamespaces: [:],
            namespaces: [:],
            sessionProperties: nil,
            scopedProperties: nil,
            expiryDate: .distantFuture
        )
        #expect(WalletConnectConnector.account(in: empty, on: 8453) == nil)
    }

    // MARK: - Helpers

    private var metadata: AppMetadata {
        AppMetadata(
            name: "Reclack",
            description: "Tests",
            url: "https://reclack.com",
            icons: [],
            redirect: try! AppMetadata.Redirect(
                native: "reclack://", universal: "https://reclack.com"
            )
        )
    }

    private func session(accounts: [String]) -> Session {
        Session(
            topic: "topic",
            pairingTopic: "pairing",
            peer: metadata,
            requiredNamespaces: [:],
            namespaces: [
                "eip155": SessionNamespace(
                    accounts: accounts.compactMap { Account($0) },
                    methods: ["personal_sign"],
                    events: []
                )
            ],
            sessionProperties: nil,
            scopedProperties: nil,
            expiryDate: .distantFuture
        )
    }
}
#endif

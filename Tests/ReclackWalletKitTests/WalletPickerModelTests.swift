import Foundation
import Testing

@testable import ReclackWalletKit

func wallet(
    _ id: String,
    _ name: String,
    transport: WalletTransport = .walletConnect,
    families: [ChainFamily] = [.evm],
    installUrl: String = ""
) -> CatalogWallet {
    CatalogWallet(
        id: id,
        name: name,
        transport: transport,
        families: families,
        installUrl: installUrl
    )
}

struct WalletPickerModelTests {
    @Test func installedWalletsComeFirstThenAlphabetically() {
        let model = WalletPickerModel(
            wallets: [
                wallet("zerion", "Zerion"),
                wallet("metamask", "MetaMask"),
                wallet("rainbow", "Rainbow"),
            ],
            installed: ["rainbow"]
        )

        #expect(model.wallets.map(\.id) == ["rainbow", "metamask", "zerion"])
    }

    @Test func fiveAreShownAndTheRestAreCounted() {
        let model = WalletPickerModel(
            wallets: (1...8).map { wallet("w\($0)", "Wallet \($0)") }
        )

        #expect(model.top.count == 5)
        #expect(model.rest == 3)
    }

    @Test func aShortCatalogueHasNoDoorToTheRest() {
        let model = WalletPickerModel(
            wallets: (1...3).map { wallet("w\($0)", "Wallet \($0)") }
        )

        #expect(model.top.count == 3)
        #expect(model.rest == 0)
    }

    @Test func aFamilyLeavesOutTheWalletsThatCannotSignForIt() {
        let model = WalletPickerModel(
            wallets: [
                wallet("metamask", "MetaMask", families: [.evm]),
                wallet("phantom", "Phantom", transport: .phantom, families: [.svm]),
            ],
            family: .svm
        )

        #expect(model.wallets.map(\.id) == ["phantom"])
    }

    @Test func searchMatchesOnTheNameAndIgnoresCase() {
        let model = WalletPickerModel(
            wallets: [wallet("metamask", "MetaMask"), wallet("rainbow", "Rainbow")]
        )

        #expect(model.matching("  META ").map(\.id) == ["metamask"])
        #expect(model.matching("").count == 2)
        #expect(model.matching("ledger").isEmpty)
    }

    @Test func anInstalledWalletConnectsAndAMissingOneIsInstalledFirst() {
        let wallets = [
            wallet("metamask", "MetaMask", installUrl: "https://metamask.io"),
            wallet("rainbow", "Rainbow", installUrl: "https://rainbow.me"),
        ]
        let model = WalletPickerModel(wallets: wallets, installed: ["metamask"])

        #expect(model.choice(for: wallets[0]) == .connect(wallets[0]))
        #expect(
            model.choice(for: wallets[1])
                == .install(URL(string: "https://rainbow.me")!)
        )
    }

    @Test func aWalletWithNowhereToSendAnybodyIsStillOffered() {
        let only = wallet("inhouse", "In House")
        let model = WalletPickerModel(wallets: [only])

        // No install link and not detected: offering it is the right answer,
        // since detection is best effort and a wallet somebody holds must
        // still be reachable.
        #expect(model.choice(for: only) == .connect(only))
    }

    @Test func aTransportThisBuildDoesNotHaveIsDead() {
        let future = wallet("future", "Future", transport: .unknown)
        let model = WalletPickerModel(wallets: [future], installed: ["future"])

        #expect(model.choice(for: future) == .none)
    }
}

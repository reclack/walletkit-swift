// swift-tools-version: 6.0
import PackageDescription

// The kit, and the wallet transports beside it.
//
// One package, several products: the kit itself carries no wallet SDK, so an
// app that already connects wallets its own way takes `ReclackWalletKit` and
// nothing else. An app that would rather not write a connector adds the
// product for the wallet it wants, and adding Coinbase does not also link
// WalletConnect.
let package = Package(
    name: "ReclackWalletKit",
    // The client is plain Foundation, so the package builds and tests on macOS
    // as well as the platforms the app ships to. The transports are iOS only
    // and say so per dependency rather than here: a platform floor is a
    // package-wide thing, and raising it to suit one wallet SDK would cost the
    // kit its tests on a Mac.
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ReclackWalletKit", targets: ["ReclackWalletKit"]),
        .library(
            name: "ReclackWalletKitCoinbase",
            targets: ["ReclackWalletKitCoinbase"]
        ),
        .library(
            name: "ReclackWalletKitWalletConnect",
            targets: ["ReclackWalletKitWalletConnect"]
        ),
        .library(
            name: "ReclackWalletKitPhantom",
            targets: ["ReclackWalletKitPhantom"]
        ),
    ],
    dependencies: [
        .package(
            url: "https://github.com/MobileWalletProtocol/wallet-mobile-sdk.git",
            from: "1.1.2"
        ),
        // Minor-pinned, not `from`: their 2.x minors have moved the dapp API
        // more than once, and a wallet that stops connecting is not something
        // to find out about from a user.
        .package(
            url: "https://github.com/reown-com/reown-swift.git",
            .upToNextMinor(from: "2.4.2")
        ),
        // TweetNaCl's own reference C, wrapped. Phantom's envelope is NaCl
        // box, and CryptoKit has the X25519 half but not the
        // XSalsa20-Poly1305 half.
        .package(
            url: "https://github.com/bitmark-inc/tweetnacl-swiftwrap.git",
            from: "1.1.0"
        ),
    ],
    targets: [
        .target(
            name: "ReclackWalletKit",
            // The wallet artwork the picker draws, so an app ships it
            // without copying seventy files into its own asset catalogue.
            // Copied rather than processed: the loader reads them out of a
            // "wallets" subdirectory, which processing would flatten away.
            resources: [.copy("Resources/wallets")]
        ),

        // MARK: - Transports
        //
        // Every wallet SDK below is asked for on iOS alone, and the sources
        // that import one are wrapped to match. Coinbase's declares iOS and
        // nothing else, so a package claiming macOS cannot link it at all;
        // the rest are conditioned the same way for one reason each: what
        // they are for is opening another app on a phone.

        .target(
            name: "ReclackWalletKitCoinbase",
            dependencies: [
                "ReclackWalletKit",
                .product(
                    name: "CoinbaseWalletSDK",
                    package: "wallet-mobile-sdk",
                    condition: .when(platforms: [.iOS])
                ),
            ],
            // Their SDK predates strict concurrency and hands out a mutable
            // static `shared`, which Swift 6 refuses outright. The kit itself
            // stays on 6; this target is the wrapper around theirs, and the
            // actor here is what makes the state it owns safe.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ReclackWalletKitWalletConnect",
            dependencies: [
                "ReclackWalletKit",
                .product(
                    name: "WalletConnect",
                    package: "reown-swift",
                    condition: .when(platforms: [.iOS])
                ),
            ],
            // Same reason as Coinbase: `Sign.instance` is a mutable static,
            // and their types are not Sendable.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ReclackWalletKitPhantom",
            dependencies: [
                "ReclackWalletKit",
                .product(
                    name: "TweetNacl",
                    package: "tweetnacl-swiftwrap",
                    condition: .when(platforms: [.iOS])
                ),
            ]
        ),

        // MARK: - Tests

        .testTarget(
            name: "ReclackWalletKitTests",
            dependencies: ["ReclackWalletKit"]
        ),
        .testTarget(
            name: "ReclackWalletKitCoinbaseTests",
            dependencies: ["ReclackWalletKitCoinbase"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ReclackWalletKitWalletConnectTests",
            dependencies: ["ReclackWalletKitWalletConnect"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ReclackWalletKitPhantomTests",
            dependencies: ["ReclackWalletKitPhantom"]
        ),
    ]
)

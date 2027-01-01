// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReclackWalletKit",
    // The client client is plain Foundation, so the package builds and tests on
    // macOS as well as the platforms the app ships to.
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ReclackWalletKit", targets: ["ReclackWalletKit"])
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
        .testTarget(
            name: "ReclackWalletKitTests",
            dependencies: ["ReclackWalletKit"]
        ),
    ]
)

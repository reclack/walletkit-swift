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
        .target(name: "ReclackWalletKit"),
        .testTarget(
            name: "ReclackWalletKitTests",
            dependencies: ["ReclackWalletKit"]
        ),
    ]
)

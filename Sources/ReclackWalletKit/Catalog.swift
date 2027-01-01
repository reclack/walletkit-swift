import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// How a wallet is reached from inside an app.
///
/// Not every wallet speaks the same protocol, and the ones that do not are the
/// ones people actually hold: Coinbase ended WalletConnect support, and
/// Phantom never offered it. A picker that assumes one transport opens those
/// wallets to a screen that does nothing.
public enum WalletTransport: String, Sendable, Equatable {
    /// A relay session, which most wallets still speak.
    case walletConnect = "walletconnect"

    /// Coinbase's own handshake, over cbwallet://.
    case coinbase

    /// Phantom's deep links, with their own encrypted envelope.
    case phantom

    /// Named by the catalogue but not implemented here.
    case unknown = ""
}

extension WalletTransport: Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.singleValueContainer().decode(String.self)
        // A transport this build has never heard of is a row to list and not
        // to offer, which is far better than a decode that drops the wallet.
        self = WalletTransport(rawValue: wire) ?? .unknown
    }
}

extension ChainFamily: Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.singleValueContainer().decode(String.self)
        self = wire == "svm" ? .svm : .evm
    }
}

/// One wallet the app can offer, as the catalogue describes it.
public struct CatalogWallet: Decodable, Sendable, Identifiable, Equatable {
    public init(
        id: String,
        name: String,
        transport: WalletTransport,
        families: [ChainFamily],
        schemes: Schemes = Schemes(),
        installUrl: String = "",
        iconUrl: String = ""
    ) {
        self.id = id
        self.name = name
        self.transport = transport
        self.families = families
        self.schemes = schemes
        self.installUrl = installUrl
        self.iconUrl = iconUrl
    }

    /// Where a wallet app is reached, per platform. Absent for a wallet that
    /// publishes none, which is why both sides are optional strings.
    public struct Schemes: Decodable, Sendable, Equatable {
        public init(ios: String = "", android: String = "") {
            self.ios = ios
            self.android = android
        }

        enum CodingKeys: String, CodingKey { case ios, android }

        public init(from decoder: Decoder) throws {
            let row = try decoder.container(keyedBy: CodingKeys.self)
            ios = try row.decodeIfPresent(String.self, forKey: .ios) ?? ""
            android = try row.decodeIfPresent(String.self, forKey: .android) ?? ""
        }

        public var ios: String = ""
        public var android: String = ""
    }

    /// Decoded by hand because a synthesized one demands every key: a wallet
    /// that publishes no scheme, no icon or no install link is a row to read,
    /// not a row to drop.
    enum CodingKeys: String, CodingKey {
        // The decoder converts from snake_case, so install_url arrives here
        // as installUrl.
        case id, name, transport, families, schemes, installUrl, iconUrl
    }

    public init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        id = try row.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try row.decodeIfPresent(String.self, forKey: .name) ?? ""
        transport =
            try row.decodeIfPresent(WalletTransport.self, forKey: .transport)
            ?? .unknown
        families =
            try row.decodeIfPresent([ChainFamily].self, forKey: .families) ?? []
        schemes = try row.decodeIfPresent(Schemes.self, forKey: .schemes) ?? Schemes()
        installUrl = try row.decodeIfPresent(String.self, forKey: .installUrl) ?? ""
        iconUrl = try row.decodeIfPresent(String.self, forKey: .iconUrl) ?? ""
    }

    public let id: String
    public let name: String
    public let transport: WalletTransport
    public let families: [ChainFamily]
    public var schemes = Schemes()
    public var installUrl = ""
    public var iconUrl = ""

    /// The scheme this platform would open, or empty where none is published.
    public var scheme: String {
        #if os(iOS)
        schemes.ios
        #else
        schemes.android
        #endif
    }

    public func signs(for family: ChainFamily) -> Bool {
        families.contains(family)
    }

    /// Whether this build can actually reach it. A transport the catalogue
    /// names and this build does not have is listed and not offered: a row
    /// that says so is far better than one that silently does nothing.
    public var reachable: Bool { transport != .unknown }
}

/// The rows the configuration endpoint answers with.
struct CatalogRows: Decodable {
    struct Row: Decodable {
        let value: [CatalogWallet]
    }

    let data: [Row]
}

/// The wallets this app can offer, read from public configuration.
///
/// Configuration rather than a list in the bundle, for the reason the browser
/// kit's catalogue exists: copies drift, and a wallet that changes its scheme
/// should not need an app release.
public struct WalletCatalog: Sendable {
    public init(client: ReclackClient) {
        self.client = client
    }

    private let client: ReclackClient

    /// Never throws. An empty catalogue is a working picker with nothing in it
    /// rather than a screen that fails to open.
    public func fetch() async -> [CatalogWallet] {
        guard let wallets = try? await client.walletCatalog() else { return [] }
        return wallets.filter { !$0.id.isEmpty && !$0.name.isEmpty }
    }
}

/// Which of these wallets are on this phone.
///
/// Best effort, and deliberately so. iOS answers only for schemes declared in
/// LSApplicationQueriesSchemes, capped at fifty. An undeclared wallet reads as
/// not installed, so it is offered rather than hidden: a wallet somebody holds
/// that we failed to detect must still be reachable.
@MainActor
public func installedWallets(_ wallets: [CatalogWallet]) -> Set<String> {
    #if canImport(UIKit) && os(iOS)
    var out: Set<String> = []
    for wallet in wallets {
        guard !wallet.scheme.isEmpty, let url = URL(string: wallet.scheme) else {
            continue
        }
        if UIApplication.shared.canOpenURL(url) { out.insert(wallet.id) }
    }
    return out
    #else
    // Nothing to ask on a Mac, where the test suite runs and no wallet app
    // is installed. Everything is offered, which is the safe answer.
    return []
    #endif
}

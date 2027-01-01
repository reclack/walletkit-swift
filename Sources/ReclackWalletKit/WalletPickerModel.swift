import Foundation

/// What the picker shows, worked out away from the view.
///
/// The ordering and the split are the part worth being sure about, and they
/// are testable only if nothing here needs a screen to run.
public struct WalletPickerModel: Sendable, Equatable {
    public init(
        wallets: [CatalogWallet],
        installed: Set<String> = [],
        family: ChainFamily? = nil
    ) {
        let shown = family.map { want in
            wallets.filter { $0.signs(for: want) }
        } ?? wallets

        // Installed first, then the rest alphabetically: somebody holding a
        // wallet should not scroll past five they do not.
        self.wallets = shown.sorted { left, right in
            let l = installed.contains(left.id) ? 0 : 1
            let r = installed.contains(right.id) ? 0 : 1
            return l == r ? left.name < right.name : l < r
        }
        self.installed = installed
    }

    /// Every wallet that matches the family, installed ones first.
    public let wallets: [CatalogWallet]
    public let installed: Set<String>

    /// Five, then a way to the rest. A sheet that opens onto sixty-eight rows
    /// asks somebody to read a directory; almost everybody holds one of the
    /// first few, and the long tail is a search away rather than in the way.
    public static let compactCount = 5

    public var top: [CatalogWallet] {
        Array(wallets.prefix(Self.compactCount))
    }

    /// How many the search row opens onto. Counted, so nobody has to guess.
    public var rest: Int {
        max(0, wallets.count - top.count)
    }

    public func isInstalled(_ wallet: CatalogWallet) -> Bool {
        installed.contains(wallet.id)
    }

    /// The grid, filtered as somebody types. Case and spacing ignored, on the
    /// name alone: nobody searches for a wallet by its id.
    public func matching(_ query: String) -> [CatalogWallet] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !needle.isEmpty else { return wallets }
        return wallets.filter { $0.name.lowercased().contains(needle) }
    }

    /// What tapping a row does.
    public enum Choice: Sendable, Equatable {
        /// Hand it back: it is installed, or there is nowhere to send anybody.
        case connect(CatalogWallet)
        /// Send them to the store first.
        case install(URL)
        /// A transport this build does not have. The row is drawn and dead.
        case none
    }

    public func choice(for wallet: CatalogWallet) -> Choice {
        guard wallet.reachable else { return .none }
        guard !installed.contains(wallet.id), !wallet.installUrl.isEmpty,
            let url = URL(string: wallet.installUrl)
        else { return .connect(wallet) }
        return .install(url)
    }
}

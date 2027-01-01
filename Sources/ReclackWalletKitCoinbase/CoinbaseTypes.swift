// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import CoinbaseWalletSDK

/// Coinbase's `Account`, under a name of its own.
///
/// The kit has an `Account` too, and a file that imports both cannot say
/// which it means: module-qualifying it does not help, because the module and
/// their main class share a name. Aliased here, in a file that imports one
/// side only, so the connector can name it without the clash.
typealias CoinbaseAccount = Account
#endif

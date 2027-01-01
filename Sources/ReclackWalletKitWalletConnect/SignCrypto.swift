// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import Foundation
import WalletConnectSign

/// The `CryptoProvider` the Sign SDK insists on.
///
/// `Sign.configure(crypto:)` requires one, and in 2.4.x nothing on the dapp
/// path calls it: their own `SignClientFactory` takes the parameter and never
/// reads it. Supplying a trap would still be a trap, so `keccak256` is real
/// and tested; the dependency is minor-pinned so a version that starts
/// calling it is one somebody looked at.
///
/// `recoverPubKey` needs secp256k1 and is only reached by `authenticate()`,
/// the one-shot SIWE flow this connector does not use. Reclack mints its own
/// challenge and its own engine recovers the signer, which is where that
/// check belongs: a client that verifies its own signature proves nothing.
struct SignCrypto: CryptoProvider {
    func keccak256(_ data: Data) -> Data {
        Keccak256.hash(data)
    }

    func recoverPubKey(signature: EthereumSignature, message: Data) throws -> Data {
        throw WalletKitSignCryptoError.recoveryUnavailable
    }
}

enum WalletKitSignCryptoError: Error, LocalizedError {
    case recoveryUnavailable

    var errorDescription: String? {
        """
        This connector does not recover public keys. Reclack verifies \
        signatures on the server. If you need WalletConnect's one-shot \
        authenticate() flow, configure Sign yourself with a CryptoProvider \
        that implements secp256k1 recovery.
        """
    }
}
#endif

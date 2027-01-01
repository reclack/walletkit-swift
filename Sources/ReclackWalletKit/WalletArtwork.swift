import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif

/// Brand logos for the wallets Reclack can name.
///
/// Bundled rather than fetched. A picker that reaches out for sixty-eight
/// images shows sixty-eight grey squares on a slow connection, and a wallet
/// list is the first screen somebody judges this by. They are the same files
/// the browser and Flutter packages ship, so every picker shows one set of
/// artwork.
///
/// Mapped explicitly rather than derived from the wallet id: the files do not
/// follow one naming convention (crypto_com against trust-wallet), and a
/// derived path would break silently the next time one is added.
let walletLogos: [String: String] = [
    "backpack": "backpack.webp",
    "berasig": "berasig.webp",
    "bestwallet": "bestwallet.webp",
    "bifrostwallet": "bifrostwallet.webp",
    "binance": "binance.webp",
    "bitcoincom": "bitcoincom.webp",
    "bitget": "bitget.webp",
    "bitpay": "bitpay.webp",
    "bitski": "bitski.webp",
    "bitverse": "bitverse.webp",
    "blockchaincom": "blockchaincom.webp",
    "brave": "brave.webp",
    "bybit": "bybit.webp",
    "clv": "clv.webp",
    "coin98": "coin98.webp",
    "coinbase": "coinbase.webp",
    "compass": "compass.webp",
    "core": "core.webp",
    "cryptocom": "crypto_com.webp",
    "ctrl": "ctrl.webp",
    "dawn": "dawn.webp",
    "desig": "desig.webp",
    "enkrypt": "enkrypt.webp",
    "exodus": "exodus.webp",
    "foxwallet": "foxwallet.webp",
    "frame": "frame.webp",
    "frontier": "frontier.webp",
    "gate": "gate.webp",
    "gemini": "gemini.webp",
    "imtoken": "imtoken.webp",
    "iopay": "iopay.webp",
    "kaia": "kaia.webp",
    "kaikas": "kaikas.webp",
    "kraken": "kraken.webp",
    "kresuswallet": "kresuswallet.webp",
    "ledger": "ledger.webp",
    "magiceden": "magiceden.webp",
    "meco": "meco.webp",
    "metamask": "metamask.webp",
    "mew": "mew.webp",
    "nest": "nest.webp",
    "nova": "nova.webp",
    "okto": "okto.webp",
    "okx": "okx.webp",
    "oneinch": "oneinch.webp",
    "onekey": "onekey.webp",
    "phantom": "phantom.webp",
    "rabby": "rabby.webp",
    "rainbow": "rainbow.webp",
    "ramper": "ramper.webp",
    "ready": "ready.webp",
    "ronin": "ronin.webp",
    "safe": "safe.webp",
    "safepal": "safepal.webp",
    "solflare": "solflare.webp",
    "subwallet": "subwallet.webp",
    "taho": "taho.webp",
    "talisman": "talisman.webp",
    "tokenary": "tokenary.webp",
    "tokenpocket": "tokenpocket.webp",
    "trust": "trust-wallet.webp",
    "uniswap": "uniswap.webp",
    "universalprofiles": "universalprofiles.webp",
    "valora": "valora.webp",
    "wigwam": "wigwam.webp",
    "xportal": "xportal.webp",
    "zeal": "zeal.webp",
    "zerion": "zerion.webp",
]

/// The artwork file for a wallet, or nil where none ships and the monogram
/// stands instead.
public func walletLogoFile(_ id: String) -> String? {
    walletLogos[id]
}

/// The artwork as data, read from the package's own bundle.
public func walletLogoData(_ id: String) -> Data? {
    guard let file = walletLogos[id] else { return nil }
    let name = (file as NSString).deletingPathExtension
    let ext = (file as NSString).pathExtension
    guard
        let url = Bundle.module.url(
            forResource: name, withExtension: ext, subdirectory: "wallets"
        )
    else { return nil }
    return try? Data(contentsOf: url)
}

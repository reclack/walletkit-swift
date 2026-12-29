import Foundation

/// Which palette to open in.
public enum ThemeMode: String, Sendable {
    case light, dark, system
}

/// How Reclack's surfaces should look in your app.
///
/// The same four values the browser package takes. Colours must be
/// `#rrggbb`: anything else is ignored and the default stands, so a value
/// from an API response can never end up inside a style.
public struct WalletKitTheme: Sendable {
    public init(
        mode: ThemeMode = .system,
        brand: String? = nil,
        radius: Double? = nil,
        fontFamily: String? = nil
    ) {
        self.mode = mode
        self.brand = brand
        self.radius = radius
        self.fontFamily = fontFamily
    }

    /// Light, dark, or whatever the phone is set to.
    public let mode: ThemeMode

    /// Worn by the primary action, as `#rrggbb`.
    public let brand: String?

    /// The corner radius surfaces use.
    public let radius: Double?

    /// The type family. Inherited from your app when absent.
    public let fontFamily: String?

    /// The brand colour, or nil where it is not a colour.
    ///
    /// Validated rather than trusted: a merchant's theme often comes from
    /// their own API, and a string that reaches a style unchecked is a
    /// string that can carry more than a colour.
    public var validBrand: String? {
        guard let brand, brand.count == 7, brand.hasPrefix("#"),
              brand.dropFirst().allSatisfy(\.isHexDigit)
        else { return nil }
        return brand
    }

    /// What the hosted checkout understands in a url. System resolves on
    /// the page itself, so it is left off rather than guessed here.
    public var hostedMode: String? {
        mode == .system ? nil : mode.rawValue
    }
}

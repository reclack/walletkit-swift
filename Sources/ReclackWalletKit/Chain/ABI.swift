import Foundation

/// Minimal ABI encoding: the four calls Reclack's payment path makes.
///
/// A port of the web SDK's `abi.ts`, byte for byte. The hosted checkout and
/// this package must produce identical calldata, because they authorize the
/// same contract against the same terms.
public enum ABI {
    /// A left-padded 32-byte word, from a decimal amount or a hex string.
    public static func word(_ decimal: String) throws -> String {
        let hex = try hexOf(decimal)
        guard hex.count <= 64 else {
            throw WalletKitError(.unknown, "value does not fit in a 32-byte word")
        }
        return String(repeating: "0", count: 64 - hex.count) + hex
    }

    public static func word(_ value: Int) throws -> String {
        try word(String(value))
    }

    /// An address as a word, refusing anything that is not one.
    public static func addressWord(_ address: String) throws -> String {
        let bare = address.hasPrefix("0x") ? String(address.dropFirst(2)) : address
        guard bare.count == 40, bare.allSatisfy(\.isHexDigit) else {
            throw WalletKitError(.unknown, "invalid address: \(address)")
        }
        return String(repeating: "0", count: 24) + bare.lowercased()
    }

    /// A bytes32 value, right-padded: the one argument that is not
    /// left-aligned.
    public static func bytes32(_ hex: String) -> String {
        let bare = (hex.hasPrefix("0x") ? String(hex.dropFirst(2)) : hex)
            .lowercased()
        let clipped = String(bare.prefix(64))
        return clipped + String(repeating: "0", count: 64 - clipped.count)
    }

    /// Concatenates a selector and its already-encoded words into calldata.
    public static func calldata(_ selector: String, _ words: [String]) -> String {
        selector + words.joined()
    }

    /// A checkout reference as bytes32, the way the hosted checkout spells
    /// it: the ASCII of the reference, right-padded.
    public static func externalRef(_ reference: String) -> String {
        let hex = reference.unicodeScalars
            .prefix(32)
            .map { String(format: "%02x", $0.value) }
            .joined()
        return bytes32(hex)
    }

    /// Decimal text to hex, by hand because no Swift integer holds a
    /// uint256 and through a Double the number comes back wrong.
    static func hexOf(_ decimal: String) throws -> String {
        if decimal.hasPrefix("0x") {
            return String(decimal.dropFirst(2)).lowercased()
        }
        guard !decimal.isEmpty, decimal.allSatisfy(\.isNumber) else {
            throw WalletKitError(.unknown, "not a number: \(decimal)")
        }

        var digits = decimal.compactMap { $0.wholeNumberValue }
        var out: [Character] = []
        let alphabet = Array("0123456789abcdef")

        while !(digits.count == 1 && digits[0] == 0) {
            var remainder = 0
            var next: [Int] = []
            for digit in digits {
                let value = remainder * 10 + digit
                next.append(value / 16)
                remainder = value % 16
            }
            while next.count > 1 && next[0] == 0 { next.removeFirst() }
            digits = next
            out.append(alphabet[remainder])
        }
        return out.isEmpty ? "0" : String(out.reversed())
    }
}

/// The selectors the payment path uses.
public enum Selectors {
    /// transfer(address,uint256)
    public static let transfer = "0xa9059cbb"
    /// approve(address,uint256)
    public static let approve = "0x095ea7b3"
    /// allowance(address,address)
    public static let allowance = "0xdd62ed3e"
    /// balanceOf(address)
    public static let balanceOf = "0x70a08231"
    /// subscribeAndPay(address,uint128,uint32,uint48,uint8,uint128,uint16,address,bytes32)
    public static let subscribeAndPay = "0xac76a733"
}

/// The contract's Mode enum.
public enum ChargeMode {
    public static let fixed = 0
    public static let metered = 1
}

/// Where a fee goes when there is no fee: the contract refuses a zero
/// address with a non-zero rate, so this is the address a zero rate uses.
public let noFeeRecipient = "0x0000000000000000000000000000000000000001"

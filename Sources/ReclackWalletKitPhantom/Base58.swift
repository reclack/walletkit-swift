import Foundation

/// Base58, in Bitcoin's alphabet, which is what Solana writes keys in.
///
/// Not base64 with characters removed: the alphabet drops 0, O, I and l
/// because they are the pairs people mistype, and the encoding is a base
/// conversion rather than a bit repack, so it cannot be done with Foundation's
/// base64 and a substitution.
enum Base58 {
    private static let alphabet = Array(
        "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".utf8
    )

    static func encode(_ data: Data) -> String {
        // Leading zero bytes are counted and set aside, never converted. They
        // carry no value, so base conversion drops them, and in a key those
        // zeros are part of the key: dropping one gives a different address
        // that still decodes.
        let zeros = data.prefix(while: { $0 == 0 }).count

        var digits: [UInt8] = []
        for byte in data.dropFirst(zeros) {
            var carry = Int(byte)
            for index in digits.indices {
                let value = (Int(digits[index]) << 8) + carry
                digits[index] = UInt8(value % 58)
                carry = value / 58
            }
            while carry > 0 {
                digits.append(UInt8(carry % 58))
                carry /= 58
            }
        }

        return String(repeating: "1", count: zeros)
            + String(
                digits.reversed().map {
                    Character(UnicodeScalar(alphabet[Int($0)]))
                }
            )
    }

    static func decode(_ string: String) -> Data? {
        let zeros = string.utf8.prefix(while: { $0 == alphabet[0] }).count

        var bytes: [UInt8] = []
        for character in string.utf8.dropFirst(zeros) {
            guard let value = alphabet.firstIndex(of: character) else {
                return nil
            }
            var carry = value
            for index in bytes.indices {
                let product = Int(bytes[index]) * 58 + carry
                bytes[index] = UInt8(product & 0xFF)
                carry = product >> 8
            }
            while carry > 0 {
                bytes.append(UInt8(carry & 0xFF))
                carry >>= 8
            }
        }

        return Data(repeating: 0, count: zeros) + Data(bytes.reversed())
    }
}

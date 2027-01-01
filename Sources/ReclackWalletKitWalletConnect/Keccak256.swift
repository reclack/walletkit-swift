import Foundation

/// Keccak-256, the hash Ethereum means when it says "sha3".
///
/// Here because the Sign SDK asks every app for a `CryptoProvider` and their
/// own examples answer it by pulling in CryptoSwift. Three hundred lines of
/// dependency for one hash is a poor trade, and this is the published
/// algorithm with published vectors, checked against them in the tests.
///
/// Keccak as submitted, not SHA3-256 as standardised: the difference is one
/// padding byte, 0x01 where FIPS-202 says 0x06. The same input through SHA3
/// gives a different digest, and an address derived from it belongs to
/// nobody.
enum Keccak256 {
    private static let rounds: [UInt64] = [
        0x0000_0000_0000_0001, 0x0000_0000_0000_8082, 0x8000_0000_0000_808a,
        0x8000_0000_8000_8000, 0x0000_0000_0000_808b, 0x0000_0000_8000_0001,
        0x8000_0000_8000_8081, 0x8000_0000_0000_8009, 0x0000_0000_0000_008a,
        0x0000_0000_0000_0088, 0x0000_0000_8000_8009, 0x0000_0000_8000_000a,
        0x0000_0000_8000_808b, 0x8000_0000_0000_008b, 0x8000_0000_0000_8089,
        0x8000_0000_0000_8003, 0x8000_0000_0000_8002, 0x8000_0000_0000_0080,
        0x0000_0000_0000_800a, 0x8000_0000_8000_000a, 0x8000_0000_8000_8081,
        0x8000_0000_0000_8080, 0x0000_0000_8000_0001, 0x8000_0000_8000_8008,
    ]

    private static let rotations: [UInt64] = [
        1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14,
        27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44,
    ]

    private static let lanes: [Int] = [
        10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4,
        15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1,
    ]

    /// The rate in bytes: 1600 bits of state less 512 of capacity.
    private static let rate = 136

    static func hash(_ input: Data) -> Data {
        var state = [UInt64](repeating: 0, count: 25)

        // Padding first, so absorbing is one loop over whole blocks rather
        // than a loop and then a special case that drifts out of step with it.
        var padded = input
        padded.append(0x01)
        while padded.count % rate != 0 { padded.append(0x00) }
        padded[padded.count - 1] |= 0x80

        for block in stride(from: 0, to: padded.count, by: rate) {
            for lane in 0..<(rate / 8) {
                var word: UInt64 = 0
                for byte in 0..<8 {
                    let index = padded.startIndex + block + lane * 8 + byte
                    word |= UInt64(padded[index]) << (8 * UInt64(byte))
                }
                state[lane] ^= word
            }
            permute(&state)
        }

        var out = Data(capacity: 32)
        for lane in 0..<4 {
            for byte in 0..<8 {
                out.append(UInt8(truncatingIfNeeded: state[lane] >> (8 * UInt64(byte))))
            }
        }
        return out
    }

    private static func permute(_ state: inout [UInt64]) {
        var scratch = [UInt64](repeating: 0, count: 5)

        for round in 0..<24 {
            // Theta
            for column in 0..<5 {
                scratch[column] = state[column] ^ state[column + 5]
                    ^ state[column + 10] ^ state[column + 15] ^ state[column + 20]
            }
            for column in 0..<5 {
                let carry = scratch[(column + 4) % 5]
                    ^ rotate(scratch[(column + 1) % 5], by: 1)
                for row in stride(from: 0, to: 25, by: 5) {
                    state[row + column] ^= carry
                }
            }

            // Rho and pi
            var held = state[1]
            for step in 0..<24 {
                let lane = lanes[step]
                let next = state[lane]
                state[lane] = rotate(held, by: rotations[step])
                held = next
            }

            // Chi
            for row in stride(from: 0, to: 25, by: 5) {
                for column in 0..<5 { scratch[column] = state[row + column] }
                for column in 0..<5 {
                    state[row + column] = scratch[column]
                        ^ (~scratch[(column + 1) % 5] & scratch[(column + 2) % 5])
                }
            }

            // Iota
            state[0] ^= rounds[round]
        }
    }

    private static func rotate(_ value: UInt64, by count: UInt64) -> UInt64 {
        (value << count) | (value >> (64 - count))
    }
}

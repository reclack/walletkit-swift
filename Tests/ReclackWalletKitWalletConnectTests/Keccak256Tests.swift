import Foundation
import Testing

@testable import ReclackWalletKitWalletConnect

/// Against the published vectors, because a hash that is subtly wrong is a
/// hash that still returns 32 plausible bytes.
@Suite("Keccak-256")
struct Keccak256Tests {
    @Test("the empty input matches the vector Ethereum uses everywhere")
    func theEmptyInput() {
        #expect(
            hex(of: "")
                == "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"
        )
    }

    @Test("short inputs match")
    func shortInputs() {
        #expect(
            hex(of: "abc")
                == "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"
        )
        #expect(
            hex(of: "testing")
                == "5f16f4c7f149ac4f9510d9cf8cf384038ad348b3bcdc01915f95de12df9d1b02"
        )
    }

    /// The rate is 136 bytes, so these three are the padding: one spare byte,
    /// none at all, and one byte into a second block. A padding mistake shows
    /// up here and nowhere else.
    @Test("the block boundary is padded correctly")
    func theBlockBoundary() {
        #expect(
            hex(of: String(repeating: "a", count: 135))
                == "34367dc248bbd832f4e3e69dfaac2f92638bd0bbd18f2912ba4ef454919cf446"
        )
        #expect(
            hex(of: String(repeating: "a", count: 136))
                == "a6c4d403279fe3e0af03729caada8374b5ca54d8065329a3ebcaeb4b60aa386e"
        )
        #expect(
            hex(of: String(repeating: "a", count: 137))
                == "d869f639c7046b4929fc92a4d988a8b22c55fbadb802c0c66ebcd484f1915f39"
        )
    }

    @Test("an input over several blocks matches")
    func severalBlocks() {
        #expect(
            hex(of: String(repeating: "a", count: 300))
                == "5b7e0e47a96f32a88b4f14ca177982790807c40e1a105742ba0fc1babe1ef826"
        )
    }

    /// Keccak as submitted, not FIPS-202 SHA3-256. The two differ by one
    /// padding byte, and an address derived from the wrong one belongs to
    /// nobody.
    @Test("it is not SHA3-256")
    func notSHA3() {
        #expect(
            hex(of: "")
                != "a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a"
        )
    }

    private func hex(of text: String) -> String {
        Keccak256.hash(Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

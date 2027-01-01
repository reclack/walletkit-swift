import Foundation
import Testing

@testable import ReclackWalletKitPhantom

@Suite("Base58")
struct Base58Tests {
    @Test("it encodes the published vectors")
    func encoding() {
        #expect(Base58.encode(Data()) == "")
        #expect(Base58.encode(Data("a".utf8)) == "2g")
        #expect(Base58.encode(Data("hello world".utf8)) == "StV1DL6CwTryKyV")
        #expect(
            Base58.encode(Data((0..<32).map { UInt8($0) }))
                == "1thX6LZfHDZZKUs92febYZhYRcXddmzfzF2NvTkPNE"
        )
    }

    /// A leading zero byte carries no value, so base conversion drops it. In a
    /// Solana key those zeros are part of the key, and a key one byte short
    /// still decodes into something that looks like a key.
    @Test("a leading zero byte survives the round trip")
    func leadingZeros() {
        #expect(Base58.encode(Data([0])) == "1")
        #expect(Base58.encode(Data([0, 0])) == "11")
        #expect(Base58.encode(Data([0]) + Data("a".utf8)) == "12g")

        #expect(Base58.decode("1") == Data([0]))
        #expect(Base58.decode("11") == Data([0, 0]))
        #expect(Base58.decode("12g") == Data([0, 0x61]))
    }

    @Test("it decodes what it encodes, for a key-sized input")
    func roundTrip() {
        let key = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        #expect(Base58.decode(Base58.encode(key)) == key)
    }

    /// Phantom's answer arrives in a link, and a link is something anybody can
    /// send this app. Rubbish has to come back as nothing rather than as
    /// bytes.
    @Test("it refuses characters outside the alphabet")
    func refusesRubbish() {
        // 0, O, I and l are left out on purpose: they are the characters
        // people mistype for one another.
        #expect(Base58.decode("0") == nil)
        #expect(Base58.decode("O") == nil)
        #expect(Base58.decode("I") == nil)
        #expect(Base58.decode("l") == nil)
        #expect(Base58.decode("not base58!") == nil)
    }

    @Test("the empty string decodes to no bytes, not to nil")
    func theEmptyString() {
        #expect(Base58.decode("") == Data())
    }
}

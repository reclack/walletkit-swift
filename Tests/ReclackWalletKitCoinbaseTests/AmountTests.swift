// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import Testing

@testable import ReclackWalletKitCoinbase

/// Their protocol counts wei in decimal and the kit speaks hex, so this is the
/// conversion a payment's amount passes through. A uint256 does not fit any
/// Swift integer, which is why it is done a digit at a time.
struct AmountTests {
    @Test func hexBecomesDecimal() {
        #expect(CoinbaseWalletConnector.decimal("0x0") == "0")
        #expect(CoinbaseWalletConnector.decimal("0xf4240") == "1000000")
        // One USDC, six decimals, as the runner writes it.
        #expect(CoinbaseWalletConnector.decimal("0xF4240") == "1000000")
    }

    @Test func aNumberPastSixtyFourBitsSurvives() {
        // 2^80, which an Int would have wrapped and a Double rounded.
        #expect(
            CoinbaseWalletConnector.decimal("0x100000000000000000000")
                == "1208925819614629174706176"
        )
    }

    @Test func decimalIsPassedThroughAndRubbishIsRefused() {
        #expect(CoinbaseWalletConnector.decimal("1000000") == "1000000")
        #expect(CoinbaseWalletConnector.decimal("0xzz") == nil)
        #expect(CoinbaseWalletConnector.decimal("ten") == nil)
        #expect(CoinbaseWalletConnector.decimal("") == nil)
        #expect(CoinbaseWalletConnector.decimal(nil) == nil)
    }
}
#endif

import XCTest
@testable import LensKit

// The same cases as app/src/test/.../LensCoreTest.kt. Keep the two files in step.
final class LensCoreTests: XCTestCase {
    private func usd(_ text: String) -> [Double] {
        LensCore.findAmounts(text).map { $0.usd }
    }

    func testFindsCommonFormats() {
        XCTAssertEqual(usd("Coffee grinder $129.99"), [129.99])
        XCTAssertEqual(usd("Subtotal: $1,650.00 Tax $132"), [1650.0, 132.0])
        XCTAssertEqual(usd("Was $89 now $59.50!"), [89.0, 59.5])
        XCTAssertEqual(usd("House listed at $1.2M"), [1_200_000.0])
        XCTAssertEqual(usd("Raise of $15k"), [15_000.0])
        XCTAssertEqual(usd("US$40 per month"), [40.0])
        XCTAssertEqual(usd("Total 12.50 USD"), [12.5])
        XCTAssertEqual(usd("$ 19.99"), [19.99])
        XCTAssertEqual(usd("§24.99"), [24.99])
        XCTAssertEqual(usd("$5 monthly"), [5.0])
        XCTAssertEqual(usd("$1,234,567.89"), [1_234_567.89])
        XCTAssertEqual(usd("$3.5 billion deal"), [3.5e9])
        XCTAssertEqual(usd("$20/mo"), [20.0])
    }

    // Issue #4. A letter after a space is a size or a word, not a multiplier.
    func testLetterAfterASpaceIsNotAMultiplier() {
        XCTAssertEqual(usd("$19.99 T-Shirt"), [19.99])
        XCTAssertEqual(usd("Tee $25 M"), [25.0])
        XCTAssertEqual(usd("$3 M&Ms"), [3.0])
        XCTAssertEqual(usd("$10 K-Cup pods"), [10.0])
        XCTAssertEqual(usd("$5 B-side"), [5.0])
        XCTAssertEqual(usd("$4 m cable"), [4.0])
        XCTAssertEqual(usd("$15k $1.2M $3B $2T"), [15_000.0, 1_200_000.0, 3e9, 2e12])
        XCTAssertEqual(usd("Round of $1.2M-$1.5M"), [1_200_000.0, 1_500_000.0])
    }

    // Issue #4. A multiplier word may follow one space, in any letter case.
    func testMultiplierWordCountsInAnyCase() {
        XCTAssertEqual(usd("$8 Billion Deal"), [8e9])
        XCTAssertEqual(usd("$5 MILLION"), [5e6])
        XCTAssertEqual(usd("$2 Trillion"), [2e12])
        XCTAssertEqual(usd("$2.5 bn"), [2.5e9])
        XCTAssertEqual(usd("$7Bn"), [7e9])
        XCTAssertEqual(usd("$5 millionaire tips"), [5.0])
    }

    // Issue #4. The unit changes where the rounded number does.
    func testSatsShortChangesUnitAtTheRoundingEdge() {
        XCTAssertEqual(LensCore.satsShort(999_499), "999k sats")
        XCTAssertEqual(LensCore.satsShort(999_500), "1M sats")
        XCTAssertEqual(LensCore.satsShort(99_949_999), "99.9M sats")
        XCTAssertEqual(LensCore.satsShort(99_950_000), "₿1")
    }

    func testIgnoresNonPrices() {
        XCTAssertEqual(usd("Galaxy S23 Ultra 256GB"), [])
        XCTAssertEqual(usd("Call 555-1234 on 12/25"), [])
        XCTAssertEqual(usd("Order #4521 qty 3"), [])
    }

    func testOffsetsAreUtf16AndRawIsTrimmed() {
        let a = LensCore.findAmounts("Café ☕️ total $7.50 today")
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].raw, "$7.50")
        let ns = NSString(string: "Café ☕️ total $7.50 today")
        XCTAssertEqual(ns.substring(with: NSRange(location: a[0].start, length: a[0].end - a[0].start)), "$7.50")
    }

    func testMapsAmountToWordBoxes() {
        let line = [
            Word("Total", Box(x0: 0, y0: 0, x1: 40, y1: 10)),
            Word("$", Box(x0: 50, y0: 0, x1: 55, y1: 10)),
            Word("1,299.99", Box(x0: 57, y0: 0, x1: 110, y1: 11)),
        ]
        let hits = LensCore.findInLines([line])
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].usd, 1299.99, accuracy: 1e-9)
        XCTAssertEqual(hits[0].box, Box(x0: 50, y0: 0, x1: 110, y1: 11))
    }

    func testSatsMathAndFormatting() {
        let p = 75_901.0
        XCTAssertEqual(LensCore.toSats(129.99, btcUsd: p), 171_263)
        XCTAssertEqual(LensCore.satsFull(LensCore.toSats(1.0, btcUsd: p)), "1,318 sats")
        XCTAssertEqual(LensCore.satsShort(LensCore.toSats(129.99, btcUsd: p)), "171k sats")
        XCTAssertEqual(LensCore.satsShort(LensCore.toSats(50.0, btcUsd: p)), "65,875 sats")
        XCTAssertEqual(LensCore.satsShort(LensCore.toSats(1650.0, btcUsd: p)), "2.17M sats")
        XCTAssertEqual(LensCore.satsShort(LensCore.toSats(12_000.0, btcUsd: p)), "15.8M sats")
        XCTAssertEqual(LensCore.satsShort(LensCore.toSats(1.2e6, btcUsd: p)), "₿15.81")
        XCTAssertEqual(LensCore.usd(129.99), "$129.99")
        XCTAssertEqual(LensCore.usd(1650.0), "$1,650")
        XCTAssertEqual(LensCore.usd(9.05), "$9.05")
        XCTAssertEqual(LensCore.usd(1_234_567.5), "$1,234,567.50")
    }

    func testVeryLargeAmountsDoNotStopTheApp() {
        // $100 trillion at $1,000 per BTC is 1e19 sats: more than Int64 can hold.
        XCTAssertEqual(LensCore.toSats(1e14, btcUsd: 1_000), Int64.max)
        XCTAssertEqual(LensCore.toSats(1, btcUsd: 0), Int64.max)
        XCTAssertEqual(LensCore.toSats(Double.nan, btcUsd: 75_901), 0)
        XCTAssertEqual(LensCore.saturated(-1e30), Int64.min)
        XCTAssertEqual(LensCore.saturated(9.2e18), 9_200_000_000_000_000_000)
        // A long digit string from the text reader goes through every formatter.
        let found = LensCore.findAmounts("ID $99999999999999999999999999 and $100 trillion")
        XCTAssertEqual(found.count, 2)
        for a in found {
            let sats = LensCore.toSats(a.usd, btcUsd: 1_000)
            XCTAssertFalse(LensCore.satsShort(sats).isEmpty)
            XCTAssertFalse(LensCore.satsFull(sats).isEmpty)
            XCTAssertFalse(LensCore.usd(a.usd).isEmpty)
        }
        XCTAssertEqual(LensCore.grouped(Int64.min), "-9,223,372,036,854,775,808")
    }

    func testGroupingAndZeroTrim() {
        XCTAssertEqual(LensCore.grouped(0), "0")
        XCTAssertEqual(LensCore.grouped(999), "999")
        XCTAssertEqual(LensCore.grouped(1000), "1,000")
        XCTAssertEqual(LensCore.grouped(1_234_567), "1,234,567")
        XCTAssertEqual(LensCore.trimZeros("2.170"), "2.17")
        XCTAssertEqual(LensCore.trimZeros("20.0"), "20")
        XCTAssertEqual(LensCore.trimZeros("100.00"), "100")
        XCTAssertEqual(LensCore.trimZeros("100"), "100")
    }
}

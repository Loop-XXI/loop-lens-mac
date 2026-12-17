import XCTest
@testable import LensKit

// The first two tests match app/src/test/.../PriceFeedTest.kt.
final class PriceMathTests: XCTestCase {
    func testNoPriceUntilAFeedOrAUserPriceExists() {
        XCTAssertNil(PriceMath.resolveUsd(override: nil, feed: nil))
        XCTAssertEqual(PriceMath.resolveUsd(override: nil, feed: 64_000), 64_000)
        XCTAssertEqual(PriceMath.resolveUsd(override: 70_000, feed: nil), 70_000)
        XCTAssertEqual(PriceMath.resolveUsd(override: 70_000, feed: 64_000), 70_000)
    }

    func testFeedAgeIsSilentUntilSixtyMinutes() {
        let at: Int64 = 1_700_000_000_000
        XCTAssertNil(PriceMath.feedAgeMinutes(asOfMillis: 0, nowMillis: at))
        XCTAssertNil(PriceMath.feedAgeMinutes(asOfMillis: at, nowMillis: at + 59 * 60_000))
        XCTAssertEqual(PriceMath.feedAgeMinutes(asOfMillis: at, nowMillis: at + 60 * 60_000), 60)
        XCTAssertEqual(PriceMath.feedAgeMinutes(asOfMillis: at, nowMillis: at + 90 * 60_000), 90)
    }

    func testMedianRequiresThreeInRangeQuotes() {
        XCTAssertNil(PriceMath.median([nil, nil, nil]))
        XCTAssertNil(PriceMath.median([0.5, 5e9]))
        XCTAssertNil(PriceMath.median([nil, 64_000, nil]))
        XCTAssertNil(PriceMath.median([64_000, 66_000, nil]))
        XCTAssertNil(PriceMath.median([nil, 104_000, 1_000]))
        XCTAssertEqual(PriceMath.median([70_000, 64_000, 66_000]), 66_000)
        XCTAssertNil(PriceMath.median([70_000, 12, 66_000]))
        XCTAssertEqual(PriceMath.median([1_000, 100_000_000, 2_000]), 2_000)
    }

    func testParsesEachSource() {
        XCTAssertEqual(PriceMath.parseMempool(Data(#"{"time":1731369600,"USD":104321,"EUR":98000}"#.utf8)), 104_321)
        XCTAssertEqual(PriceMath.parseCoinbase(Data(#"{"data":{"amount":"104321.55","base":"BTC","currency":"USD"}}"#.utf8)), 104_321.55)
        XCTAssertEqual(PriceMath.parseKraken(Data(#"{"error":[],"result":{"XXBTZUSD":{"a":["1","1","1"],"c":["104321.50000","0.00100000"]}}}"#.utf8)), 104_321.5)
        XCTAssertNil(PriceMath.parseMempool(Data("not json".utf8)))
        XCTAssertNil(PriceMath.parseCoinbase(Data(#"{"errors":[{"id":"not_found"}]}"#.utf8)))
        XCTAssertNil(PriceMath.parseKraken(Data(#"{"error":["EQuery:Unknown asset pair"]}"#.utf8)))
    }
}

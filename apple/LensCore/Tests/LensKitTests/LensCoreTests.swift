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

    // Issue #4: a letter that starts the next word is not a multiplier.
    func testALetterThatStartsTheNextWordIsNotAMultiplier() {
        XCTAssertEqual(usd("$19.99T-Shirt"), [], "$19.99T-Shirt")
        XCTAssertEqual(usd("$3M&Ms"), [], "$3M&Ms")
        XCTAssertEqual(usd("$10K-Cup pods"), [], "$10K-Cup pods")
        XCTAssertEqual(usd("$5B-side"), [], "$5B-side")
        XCTAssertEqual(usd("$20M-a-year deal"), [20000000.0], "$20M-a-year deal")
        XCTAssertEqual(usd("$1M-plus homes"), [1000000.0], "$1M-plus homes")
        XCTAssertEqual(usd("$2B-$3B"), [2000000000.0, 3000000000.0], "$2B-$3B")
        XCTAssertEqual(usd("$10K+"), [10000.0], "$10K+")
        XCTAssertEqual(usd("$5M/year"), [5000000.0], "$5M/year")
        XCTAssertEqual(usd("$1.2M - $1.5M"), [1200000.0, 1500000.0], "$1.2M - $1.5M")
    }

    // Issue #4: mn, tn and a wide space still scale the amount.
    func testMnTnAndAWideSpaceStillScaleTheAmount() {
        XCTAssertEqual(usd("$1.2 mn"), [1200000.0], "$1.2 mn")
        XCTAssertEqual(usd("$1.2mn"), [1200000.0], "$1.2mn")
        XCTAssertEqual(usd("$3 Mn"), [3000000.0], "$3 Mn")
        XCTAssertEqual(usd("$2tn"), [2000000000000.0], "$2tn")
        XCTAssertEqual(usd("$2 tn"), [2000000000000.0], "$2 tn")
        XCTAssertEqual(usd("$1.5  million"), [1500000.0], "$1.5  million")
        XCTAssertEqual(usd("$5\u{A0}million"), [5000000.0], "$5\u{A0}million")
        XCTAssertEqual(usd("$5\u{202F}billion"), [5000000000.0], "$5\u{202F}billion")
        XCTAssertEqual(usd("Memphis TN $12"), [12.0], "Memphis TN $12")
        XCTAssertEqual(usd("$12 TN"), [12.0], "$12 TN")
        XCTAssertEqual(usd("$5 hundred"), [], "$5 hundred")
        XCTAssertEqual(usd("$3 lakh"), [], "$3 lakh")
        XCTAssertEqual(usd("$2 crore"), [], "$2 crore")
    }

    // Issue #4: cents without dollars, and prices that touch a unit.
    func testCentsWithoutDollarsAndPricesThatTouchAUnit() {
        XCTAssertEqual(usd("$.99"), [0.99], "$.99")
        XCTAssertEqual(usd("$ .50"), [0.5], "$ .50")
        XCTAssertEqual(usd("$.5M"), [500000.0], "$.5M")
        XCTAssertEqual(usd("$.995"), [], "$.995")
        XCTAssertEqual(usd("$1.50ea"), [1.5], "$1.50ea")
        XCTAssertEqual(usd("$5each"), [5.0], "$5each")
        XCTAssertEqual(usd("$20OFF"), [20.0], "$20OFF")
        XCTAssertEqual(usd("$5easy"), [], "$5easy")
        XCTAssertEqual(usd("$5ea CAD"), [], "$5ea CAD")
        XCTAssertEqual(usd("$1.50ea CAD"), [], "$1.50ea CAD")
        XCTAssertEqual(usd("$5OFF MXN"), [], "$5OFF MXN")
        XCTAssertEqual(usd("$10OFF CAD"), [], "$10OFF CAD")
        XCTAssertEqual(usd("$5each AUD"), [], "$5each AUD")
        XCTAssertEqual(usd("$5each (CAD)"), [], "$5each (CAD)")
        XCTAssertEqual(usd("$5 ea. CAD"), [], "$5 ea. CAD")
        XCTAssertEqual(usd("$5/ea CAD"), [], "$5/ea CAD")
        XCTAssertEqual(usd("$5/100 g CAD"), [], "$5/100 g CAD")
        XCTAssertEqual(usd("$9.99/mo CAD"), [], "$9.99/mo CAD")
        XCTAssertEqual(usd("$5 per month, CAD"), [], "$5 per month, CAD")
        XCTAssertEqual(usd("$5ea-$10ea CAD"), [], "$5ea-$10ea CAD")
        XCTAssertEqual(usd("$5ea USD"), [5.0], "$5ea USD")
        XCTAssertEqual(usd("$20OFF ALL items"), [20.0], "$20OFF ALL items")
        XCTAssertEqual(usd("$9.99/mo"), [9.99], "$9.99/mo")
        XCTAssertEqual(usd("$5ea can"), [5.0], "$5ea can")
    }

    // Issue #4: another currency on the line means no US dollar label.
    func testAnotherCurrencyOnTheLineMeansNoLabel() {
        XCTAssertEqual(usd("$1.50ea - CAD"), [], "$1.50ea - CAD")
        XCTAssertEqual(usd("$5each - AUD"), [], "$5each - AUD")
        XCTAssertEqual(usd("$5.99ea: CAD"), [], "$5.99ea: CAD")
        XCTAssertEqual(usd("$5.50ea (C$)"), [], "$5.50ea (C$)")
        XCTAssertEqual(usd("$5.50ea (CA$)"), [], "$5.50ea (CA$)")
        XCTAssertEqual(usd("$1.50ea • CAD"), [], "$1.50ea • CAD")
        XCTAssertEqual(usd("$1.50ea · CAD"), [], "$1.50ea · CAD")
        XCTAssertEqual(usd("$1.50ea – CAD"), [], "$1.50ea – CAD")
        XCTAssertEqual(usd("$1.50ea / CAD"), [], "$1.50ea / CAD")
        XCTAssertEqual(usd("$1.50ea, CAD"), [], "$1.50ea, CAD")
        XCTAssertEqual(usd("$1.50ea; CAD"), [], "$1.50ea; CAD")
        XCTAssertEqual(usd("$1.50ea | CAD"), [], "$1.50ea | CAD")
        XCTAssertEqual(usd("$1.50ea [CAD]"), [], "$1.50ea [CAD]")
        XCTAssertEqual(usd("$1.50ea = CAD"), [], "$1.50ea = CAD")
        XCTAssertEqual(usd("$1.50ea * CAD"), [], "$1.50ea * CAD")
        XCTAssertEqual(usd("$1.50ea ... CAD"), [], "$1.50ea ... CAD")
        XCTAssertEqual(usd("$1.50ea plus tax CAD"), [], "$1.50ea plus tax CAD")
        XCTAssertEqual(usd("$1.50ea - CAD 2"), [], "$1.50ea - CAD 2")
        XCTAssertEqual(usd("$1.50ea CAD$2"), [], "$1.50ea CAD$2")
        XCTAssertEqual(usd("$5ea INR"), [], "$5ea INR")
        XCTAssertEqual(usd("$1.50ea CDN"), [], "$1.50ea CDN")
        XCTAssertEqual(usd("(CAD) $1.50ea"), [], "(CAD) $1.50ea")
        XCTAssertEqual(usd("(C$) $1.50ea"), [], "(C$) $1.50ea")
        XCTAssertEqual(usd("CAD • $1.50ea"), [], "CAD • $1.50ea")
        XCTAssertEqual(usd("Prices in CAD: $1.50ea"), [], "Prices in CAD: $1.50ea")
        XCTAssertEqual(usd("$1.50ea CAD to $2.50ea"), [], "$1.50ea CAD to $2.50ea")
        XCTAssertEqual(usd("$1.50ea to $2.50ea CAD"), [], "$1.50ea to $2.50ea CAD")
        XCTAssertEqual(usd("$1.50ea CAD - $2.50ea"), [], "$1.50ea CAD - $2.50ea")
        XCTAssertEqual(usd("$1.50ea (CAD) – $2.50ea"), [], "$1.50ea (CAD) – $2.50ea")
        XCTAssertEqual(usd("$1.50ea cad to $2.50ea"), [], "$1.50ea cad to $2.50ea")
        XCTAssertEqual(usd("CAD 1.50ea to $2.50ea"), [], "CAD 1.50ea to $2.50ea")
        XCTAssertEqual(usd("C$1.50ea to $2.50ea"), [], "C$1.50ea to $2.50ea")
        XCTAssertEqual(usd("$5 to $6 to $7 CAD"), [], "$5 to $6 to $7 CAD")
        XCTAssertEqual(usd("$1.50 MXN to $2.50"), [], "$1.50 MXN to $2.50")
        XCTAssertEqual(usd("$5 - CAD"), [], "$5 - CAD")
        XCTAssertEqual(usd("$5 plus tax CAD"), [], "$5 plus tax CAD")
        XCTAssertEqual(usd("$5 and $10 CAD"), [], "$5 and $10 CAD")
        XCTAssertEqual(usd("$5/ea-10/ea CAD"), [], "$5/ea-10/ea CAD")
        XCTAssertEqual(usd("$34.99 CAN"), [], "$34.99 CAN")
        XCTAssertEqual(usd("CAN$5.99"), [], "CAN$5.99")
        XCTAssertEqual(usd("RD$500"), [], "RD$500")
        XCTAssertEqual(usd("CDN $5"), [], "CDN $5")
        XCTAssertEqual(usd("$5 - CAD 7"), [], "$5 - CAD 7")
        XCTAssertEqual(usd("$5 to CAD 7"), [], "$5 to CAD 7")
        XCTAssertEqual(usd("$5-C$7"), [], "$5-C$7")
        XCTAssertEqual(usd("CAD $5, $10"), [], "CAD $5, $10")
        XCTAssertEqual(usd("CAD: $5 / $10"), [], "CAD: $5 / $10")
        XCTAssertEqual(usd("$5 - CAD$"), [], "$5 - CAD$")
        XCTAssertEqual(usd("C$5ea to $10"), [], "C$5ea to $10")
        XCTAssertEqual(usd("C$5/mo - $10/mo"), [], "C$5/mo - $10/mo")
        XCTAssertEqual(usd("CAD 5 to $10"), [], "CAD 5 to $10")
        XCTAssertEqual(usd("CAD 5ea - $10"), [], "CAD 5ea - $10")
        XCTAssertEqual(usd("MXN 5 - $10"), [], "MXN 5 - $10")
        XCTAssertEqual(usd("MX$5 - $10"), [], "MX$5 - $10")
        XCTAssertEqual(usd("HK$5 each to $10 each"), [], "HK$5 each to $10 each")
        XCTAssertEqual(usd("5 CAD - $10"), [], "5 CAD - $10")
        XCTAssertEqual(usd("5 (CAD) to $10"), [], "5 (CAD) to $10")
        XCTAssertEqual(usd("CAD$5ea - $10"), [], "CAD$5ea - $10")
        XCTAssertEqual(usd("$1,200 CAD; $4.50"), [], "$1,200 CAD; $4.50")
        XCTAssertEqual(usd("$5 • CAD 7"), [], "$5 • CAD 7")
        XCTAssertEqual(usd("$10, CAD $12"), [], "$10, CAD $12")
        XCTAssertEqual(usd("($10), GBP £12"), [], "($10), GBP £12")
        XCTAssertEqual(usd("CAD$12, $10"), [], "CAD$12, $10")
        XCTAssertEqual(usd("1,300 CAD; $4.50"), [], "1,300 CAD; $4.50")
        XCTAssertEqual(usd("All prices in CAD: 20% off $.99"), [], "All prices in CAD: 20% off $.99")
        XCTAssertEqual(usd("CAD: 2 for $.99"), [], "CAD: 2 for $.99")
        XCTAssertEqual(usd("CAD 20% off $5"), [], "CAD 20% off $5")
        XCTAssertEqual(usd("CAD 2 for $5"), [], "CAD 2 for $5")
        XCTAssertEqual(usd("CAD: 3 x $5"), [], "CAD: 3 x $5")
        XCTAssertEqual(usd("CAD 2 items $5"), [], "CAD 2 items $5")
        XCTAssertEqual(usd("CAD 6-pack $9"), [], "CAD 6-pack $9")
        XCTAssertEqual(usd("CAD 5, $4"), [], "CAD 5, $4")
        XCTAssertEqual(usd("CAD 5 / $4"), [], "CAD 5 / $4")
        XCTAssertEqual(usd("CAD 1 000 - $2,000"), [], "CAD 1 000 - $2,000")
        XCTAssertEqual(usd("CAD 1 000 - $2,000"), [], "CAD 1 000 - $2,000")
        XCTAssertEqual(usd("EUR 1 000 - $2,000"), [], "EUR 1 000 - $2,000")
        XCTAssertEqual(usd("1 000 CAD - $2,000"), [], "1 000 CAD - $2,000")
        XCTAssertEqual(usd("C$1 000 - $2,000"), [], "C$1 000 - $2,000")
        XCTAssertEqual(usd("C$5, $10"), [], "C$5, $10")
        XCTAssertEqual(usd("2 x 5 CAD = $10"), [], "2 x 5 CAD = $10")
        XCTAssertEqual(usd("$5 = 2 CAD items"), [], "$5 = 2 CAD items")
        XCTAssertEqual(usd("CAD: 2 = $5"), [], "CAD: 2 = $5")
        XCTAssertEqual(usd("$5 eachCAD"), [], "$5 eachCAD")
        XCTAssertEqual(usd("200 pesos or $10"), [], "200 pesos or $10")
        XCTAssertEqual(usd("Canadian dollars: $5"), [], "Canadian dollars: $5")
        XCTAssertEqual(usd("CAD 5.99 ($1.20/100 g)"), [], "CAD 5.99 ($1.20/100 g)")
        XCTAssertEqual(usd("$20 CAD ($5 off)"), [], "$20 CAD ($5 off)")
        XCTAssertEqual(usd("C$20 ($5)"), [], "C$20 ($5)")
        XCTAssertEqual(usd("$5 (CAD 1,299 items)"), [], "$5 (CAD 1,299 items)")
        XCTAssertEqual(usd("$1.50ea to $2.50ea"), [1.5, 2.5], "$1.50ea to $2.50ea")
        XCTAssertEqual(usd("$1.50ea USD"), [1.5], "$1.50ea USD")
        XCTAssertEqual(usd("$1.50ea - $2.50ea"), [1.5, 2.5], "$1.50ea - $2.50ea")
        XCTAssertEqual(usd("$1.50ea (USD)"), [1.5], "$1.50ea (USD)")
        XCTAssertEqual(usd("$1.50ea USD to $2.50ea USD"), [1.5, 2.5], "$1.50ea USD to $2.50ea USD")
        XCTAssertEqual(usd("$24.99 US / $34.99 CAN"), [24.99], "$24.99 US / $34.99 CAN")
        XCTAssertEqual(usd("100 CAD = $73.12"), [73.12], "100 CAD = $73.12")
        XCTAssertEqual(usd("$73.12 (C$100)"), [73.12], "$73.12 (C$100)")
        XCTAssertEqual(usd("CAD to USD: $73.12"), [73.12], "CAD to USD: $73.12")
        XCTAssertEqual(usd("$100 USD to CAD"), [100.0], "$100 USD to CAD")
        XCTAssertEqual(usd("US$5 • CAD 7"), [5.0], "US$5 • CAD 7")
        XCTAssertEqual(usd("CAD: 20% off $.99 USD"), [0.99], "CAD: 20% off $.99 USD")
        XCTAssertEqual(usd("100 CAD = $73"), [73.0], "100 CAD = $73")
        XCTAssertEqual(usd("$73 = 100 CAD"), [73.0], "$73 = 100 CAD")
        XCTAssertEqual(usd("CAD 100 = $73"), [73.0], "CAD 100 = $73")
        XCTAssertEqual(usd("$73 (CAD 100)"), [73.0], "$73 (CAD 100)")
        XCTAssertEqual(usd("1 000 CAD = $730"), [730.0], "1 000 CAD = $730")
        XCTAssertEqual(usd("CAD 100 (≈ $73)"), [73.0], "CAD 100 (≈ $73)")
        XCTAssertEqual(usd("C$100 (= $73)"), [73.0], "C$100 (= $73)")
        XCTAssertEqual(usd("USD 2 for $5"), [5.0], "USD 2 for $5")
        XCTAssertEqual(usd("USD: 3 bottles $10"), [10.0], "USD: 3 bottles $10")
        XCTAssertEqual(usd("USD 3 bottles $10"), [10.0], "USD 3 bottles $10")
        XCTAssertEqual(usd("USD 2 x $5"), [5.0], "USD 2 x $5")
        XCTAssertEqual(usd("2 USD items"), [], "2 USD items")
        XCTAssertEqual(usd("USD 20 or $15"), [20.0, 15.0], "USD 20 or $15")
        XCTAssertEqual(usd("USD 20 for 2 nights"), [20.0], "USD 20 for 2 nights")
        XCTAssertEqual(usd("USD 20 each, $5"), [20.0, 5.0], "USD 20 each, $5")
        XCTAssertEqual(usd("USD 1,299 laptop"), [1299.0], "USD 1,299 laptop")
        XCTAssertEqual(usd("$5 can"), [5.0], "$5 can")
        XCTAssertEqual(usd("$5 AutoCAD"), [5.0], "$5 AutoCAD")
        XCTAssertEqual(usd("Hills Cop • $5"), [5.0], "Hills Cop • $5")
        XCTAssertEqual(usd("Vitamin J $5"), [5.0], "Vitamin J $5")
    }

    // Issue #4: each separator, with the code after either end of a range.
    func testEachSeparatorAndEitherEndOfARangeCarriesAnotherCurrency() {
        let seps = [" ", " - ", "-", " – ", " • ", " · ", " / ", ", ", "; ", " | ", ": ", " = ", " ("]
        let marks = ["CAD", "AUD", "MXN", "CDN", "C$", "CA$", "A$", "MX$"]
        for unit in ["", " each", "ea", "each", "/ea"] {
            for sep in seps {
                func lines(_ mark: String) -> [String] {
                    let tag = sep + mark + (sep == " (" ? ")" : ""), a = "$5" + unit, b = "$6" + unit
                    return [a + tag, a + tag + " to " + b, a + " to " + b + tag, a + tag + " - " + b, a + " - " + b + tag]
                }
                for mark in marks { for line in lines(mark) { XCTAssertEqual(usd(line), [], line) } }
                for (i, line) in lines("USD").enumerated() { XCTAssertEqual(usd(line), i == 0 ? [5] : [5, 6], line) }
            }
        }
    }

    // Issue #4: a sum is not a conversion.
    func testASumIsNotAConversion() {
        func none(_ line: String) { XCTAssertEqual(usd(line), [], line) }
        for count in ["2", "12"] { for op in [" x ", "x", " × ", " * ", " @ ", " times "] { for code in ["CAD", "AUD"] {
            func forms(_ n: Int) -> [String] {
                ["\(n) \(code)", "$\(n) \(code)", "\(code) \(n)", "\(code) $\(n)", "\(code)\(n)", "\(code.prefix(1))$\(n)", "\(code.prefix(2))$\(n)"]
            }
            for price in forms(5) { for join in [" = ", "=", " ≈ "] { none(count + op + price + join + "$30") } }
            for total in forms(30) { for end in [" = \(total)", " (\(total))"] { none(count + op + "$5" + end) } }
        } } }
    }

    func testSumsDiscountsCountsAndConversions() {
        XCTAssertEqual(usd("2 x $5 CAD = $10"), [], "2 x $5 CAD = $10")
        XCTAssertEqual(usd("2 × $5 CAD = $10"), [], "2 × $5 CAD = $10")
        XCTAssertEqual(usd("2 x 5 CAD = $10"), [], "2 x 5 CAD = $10")
        XCTAssertEqual(usd("3 @ $2.50 CAD = $7.50"), [], "3 @ $2.50 CAD = $7.50")
        XCTAssertEqual(usd("3 @ $2.50 = 7.50 CAD"), [], "3 @ $2.50 = 7.50 CAD")
        XCTAssertEqual(usd("3 @ $2.50 (7.50 CAD)"), [], "3 @ $2.50 (7.50 CAD)")
        XCTAssertEqual(usd("2 x C$5 = $10"), [], "2 x C$5 = $10")
        XCTAssertEqual(usd("2xCAD $5 = $10"), [], "2xCAD $5 = $10")
        XCTAssertEqual(usd("2xCAD 5"), [], "2xCAD 5")
        XCTAssertEqual(usd("12x$5 ($60 CAD)"), [], "12x$5 ($60 CAD)")
        XCTAssertEqual(usd("$5 x 2 = 10 CAD"), [], "$5 x 2 = 10 CAD")
        XCTAssertEqual(usd("$5 + $5 = 10 CAD"), [], "$5 + $5 = 10 CAD")
        XCTAssertEqual(usd("two x 5 CAD = $10"), [], "two x 5 CAD = $10")
        XCTAssertEqual(usd("2 bottles 5 CAD = $10"), [], "2 bottles 5 CAD = $10")
        XCTAssertEqual(usd("Qty 2 $5 CAD = $10"), [], "Qty 2 $5 CAD = $10")
        XCTAssertEqual(usd("CAD 20% off CAD 5"), [], "CAD 20% off CAD 5")
        XCTAssertEqual(usd("CAD 2 / $5"), [], "CAD 2 / $5")
        XCTAssertEqual(usd("CAD 2 / C$5"), [], "CAD 2 / C$5")
        XCTAssertEqual(usd("CAD 3 bottles for CAD 10"), [], "CAD 3 bottles for CAD 10")
        XCTAssertEqual(usd("CAD 3 bottles for 10 CAD"), [], "CAD 3 bottles for 10 CAD")
        XCTAssertEqual(usd("AUD 3 @ AUD 5"), [], "AUD 3 @ AUD 5")
        XCTAssertEqual(usd("$100 CAD = $73"), [73.0], "$100 CAD = $73")
        XCTAssertEqual(usd("CAD $100 = $73"), [73.0], "CAD $100 = $73")
        XCTAssertEqual(usd("C$100 = $73"), [73.0], "C$100 = $73")
        XCTAssertEqual(usd("Total: 100 CAD = $73"), [73.0], "Total: 100 CAD = $73")
        XCTAssertEqual(usd("Total $73 (C$100)"), [73.0], "Total $73 (C$100)")
        XCTAssertEqual(usd("Item 2 $73 (C$100)"), [73.0], "Item 2 $73 (C$100)")
        XCTAssertEqual(usd("2 x $5 CAD = US$7"), [7.0], "2 x $5 CAD = US$7")
        XCTAssertEqual(usd("USD 20 = CAD 27"), [20.0], "USD 20 = CAD 27")
        XCTAssertEqual(usd("USD 20 (CAD 27)"), [20.0], "USD 20 (CAD 27)")
        XCTAssertEqual(usd("USD 20% off $5"), [5.0], "USD 20% off $5")
        XCTAssertEqual(usd("USD 12.5% off $80"), [80.0], "USD 12.5% off $80")
        XCTAssertEqual(usd("USD 2 / $5"), [5.0], "USD 2 / $5")
        XCTAssertEqual(usd("USD 2/$5"), [5.0], "USD 2/$5")
        XCTAssertEqual(usd("USD 2 / USD 5"), [5.0], "USD 2 / USD 5")
        XCTAssertEqual(usd("USD 2 @ USD $5"), [5.0], "USD 2 @ USD $5")
        XCTAssertEqual(usd("USD 2 bottles: US$5"), [5.0], "USD 2 bottles: US$5")
        XCTAssertEqual(usd("USD 3 bottles for USD 10"), [10.0], "USD 3 bottles for USD 10")
        XCTAssertEqual(usd("USD 3 bottles for 10 USD"), [10.0], "USD 3 bottles for 10 USD")
        XCTAssertEqual(usd("USD 3 large bottles of water for $10"), [10.0], "USD 3 large bottles of water for $10")
        XCTAssertEqual(usd("USD 20 / night"), [20.0], "USD 20 / night")
        XCTAssertEqual(usd("USD 20 or USD 15"), [20.0, 15.0], "USD 20 or USD 15")
        XCTAssertEqual(usd("USD 20 plus 5 USD shipping"), [20.0, 5.0], "USD 20 plus 5 USD shipping")
    }

    // Issue #4: half of a split or foreign number is not a price.
    func testHalfOfASplitOrForeignNumberIsNotAPrice() {
        XCTAssertEqual(usd("$12 .99"), [], "$12 .99")
        XCTAssertEqual(usd("$ 1,299 .99"), [], "$ 1,299 .99")
        XCTAssertEqual(usd("$12. 99"), [], "$12. 99")
        XCTAssertEqual(usd("$12.50. 3 left"), [12.5], "$12.50. 3 left")
        XCTAssertEqual(usd("$12, 3 left"), [12.0], "$12, 3 left")
        XCTAssertEqual(usd("$1 000"), [], "$1 000")
        XCTAssertEqual(usd("$1 234 567"), [], "$1 234 567")
        XCTAssertEqual(usd("$1’000"), [], "$1’000")
        XCTAssertEqual(usd("$1'000"), [], "$1'000")
        XCTAssertEqual(usd("$5 100% cotton"), [5.0], "$5 100% cotton")
        XCTAssertEqual(usd("$1.234,56"), [], "$1.234,56")
        XCTAssertEqual(usd("1.234,56 USD"), [], "1.234,56 USD")
        XCTAssertEqual(usd("12,50 USD"), [], "12,50 USD")
        XCTAssertEqual(usd("1 234 USD"), [], "1 234 USD")
        XCTAssertEqual(usd("12.50 usd"), [12.5], "12.50 usd")
        XCTAssertEqual(usd("usd 12.50"), [12.5], "usd 12.50")
    }

    // Issue #4: "$5-to-$10" is a range.
    func testARangeWrittenWithHyphensIsARange() {
        XCTAssertEqual(usd("$5-to-$10"), [5.0, 10.0], "$5-to-$10")
        XCTAssertEqual(usd("$5-to-$10 CAD"), [], "$5-to-$10 CAD")
        XCTAssertEqual(usd("CAD $5-to-$10"), [], "CAD $5-to-$10")
        XCTAssertEqual(usd("$5/ea-to-$10/ea CAD"), [], "$5/ea-to-$10/ea CAD")
        XCTAssertEqual(usd("$5-to-10"), [], "$5-to-10")
        XCTAssertEqual(usd("How-to-guide $5"), [5.0], "How-to-guide $5")
        XCTAssertEqual(LensCore.findAmounts("$5-to-$10")[1].start, 6)
    }

    // Text on a screen can be long. No line may stop the reader.
    func testLongLinesStayFast() {
        let n = 8000
        let space = String(repeating: " ", count: n)
        let ones = String(repeating: "1", count: n)
        let ranges = String(repeating: "CAD $5-", count: n / 7)
        let more = String(repeating: "$5 to ", count: n / 6)
        let lines: [String] = ["CAD\(space)a$12", "$12\(space)/\(space)ea", "$\(ones)", ranges, "$5ea(\(space)CAD", more]
        for (i, line) in lines.enumerated() {
            let start = ProcessInfo.processInfo.systemUptime
            _ = usd(line)
            let seconds = ProcessInfo.processInfo.systemUptime - start
            XCTAssertTrue(seconds < 1.5, "line \(i) took \(seconds) s")
        }
    }

    // Issue #4: a range with one currency sign has no single price.
    func testARangeWithOneCurrencySignHasNoSinglePrice() {
        XCTAssertEqual(usd("$5-10"), [], "$5-10")
        XCTAssertEqual(usd("$5–10k"), [], "$5–10k")
        XCTAssertEqual(usd("$1-2M"), [], "$1-2M")
        XCTAssertEqual(usd("$19.99-24.99"), [], "$19.99-24.99")
        XCTAssertEqual(usd("$5 to 10"), [], "$5 to 10")
        XCTAssertEqual(usd("$100 - 12.5% off"), [100.0], "$100 - 12.5% off")
        XCTAssertEqual(usd("$100 - 12% off"), [100.0], "$100 - 12% off")
        XCTAssertEqual(usd("$100 – 12.5 % off"), [100.0], "$100 – 12.5 % off")
        XCTAssertEqual(usd("$5-10.50"), [], "$5-10.50")
        XCTAssertEqual(usd("$100 - 12.5 off"), [], "$100 - 12.5 off")
        XCTAssertEqual(usd("$1.2mn-$1.5mn CAD"), [], "$1.2mn-$1.5mn CAD")
        XCTAssertEqual(usd("$5M–$10 million AUD"), [], "$5M–$10 million AUD")
        XCTAssertEqual(usd("$5 to $10 CAD"), [], "$5 to $10 CAD")
        XCTAssertEqual(usd("$.50-$.75 CAD"), [], "$.50-$.75 CAD")
        XCTAssertEqual(usd("CAD $5-$10"), [], "CAD $5-$10")
        XCTAssertEqual(usd("C$5 to $10"), [], "C$5 to $10")
        XCTAssertEqual(usd("$1.2mn-$1.5mn"), [1200000.0, 1500000.0], "$1.2mn-$1.5mn")
        XCTAssertEqual(usd("Plan A $5-$10"), [5.0, 10.0], "Plan A $5-$10")
        XCTAssertEqual(usd("5-10 USD"), [], "5-10 USD")
        XCTAssertEqual(usd("$5-$10"), [5.0, 10.0], "$5-$10")
        XCTAssertEqual(usd("$19.99 – $24.99"), [19.99, 24.99], "$19.99 – $24.99")
        XCTAssertEqual(usd("$5 to $10"), [5.0, 10.0], "$5 to $10")
    }

    // Issue #4: other dollars are not US dollars.
    func testOtherDollarsAreNotUSDollars() {
        XCTAssertEqual(usd("C$10"), [], "C$10")
        XCTAssertEqual(usd("CA$10"), [], "CA$10")
        XCTAssertEqual(usd("A$10"), [], "A$10")
        XCTAssertEqual(usd("AU$10"), [], "AU$10")
        XCTAssertEqual(usd("NZ$10"), [], "NZ$10")
        XCTAssertEqual(usd("HK$10"), [], "HK$10")
        XCTAssertEqual(usd("S$10"), [], "S$10")
        XCTAssertEqual(usd("R$10"), [], "R$10")
        XCTAssertEqual(usd("MX$10"), [], "MX$10")
        XCTAssertEqual(usd("NT$10"), [], "NT$10")
        XCTAssertEqual(usd("CAD $10"), [], "CAD $10")
        XCTAssertEqual(usd("CAD: $10"), [], "CAD: $10")
        XCTAssertEqual(usd("$10 CAD"), [], "$10 CAD")
        XCTAssertEqual(usd("$10 cad"), [], "$10 cad")
        XCTAssertEqual(usd("$10 (CAD)"), [], "$10 (CAD)")
        XCTAssertEqual(usd("$10 MXN"), [], "$10 MXN")
        XCTAssertEqual(usd("$10-$20 MXN"), [], "$10-$20 MXN")
        XCTAssertEqual(usd("€10 USD"), [], "€10 USD")
        XCTAssertEqual(usd("US$10"), [10.0], "US$10")
        XCTAssertEqual(usd("US $10"), [10.0], "US $10")
        XCTAssertEqual(usd("USD $10"), [10.0], "USD $10")
        XCTAssertEqual(usd("$10 USD"), [10.0], "$10 USD")
        XCTAssertEqual(usd("VITAMIN C $10"), [10.0], "VITAMIN C $10")
        XCTAssertEqual(usd("$10 cadence"), [10.0], "$10 cadence")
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

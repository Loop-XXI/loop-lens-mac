import Foundation

/// Pixel box in image coordinates. The origin is the top-left corner.
public struct Box: Equatable, Codable, Sendable {
    public var x0: Double
    public var y0: Double
    public var x1: Double
    public var y1: Double

    public init(x0: Double, y0: Double, x1: Double, y1: Double) {
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1
    }

    public var width: Double { x1 - x0 }
    public var height: Double { y1 - y0 }

    public func union(_ o: Box) -> Box {
        Box(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1))
    }
}

/// One recognized word with its box.
public struct Word: Equatable, Sendable {
    public let text: String
    public let box: Box

    public init(_ text: String, _ box: Box) {
        self.text = text
        self.box = box
    }
}

/// A dollar amount found in a line of text. `start` and `end` are UTF-16 offsets.
public struct Amount: Equatable, Sendable {
    public let start: Int
    public let end: Int
    public let raw: String
    public let usd: Double
}

/// A dollar amount found on screen, with its box.
public struct Hit: Equatable, Sendable {
    public let raw: String
    public let usd: Double
    public let box: Box

    public init(raw: String, usd: Double, box: Box) {
        self.raw = raw
        self.usd = usd
        self.box = box
    }
}

/// Finds US dollar amounts in recognized text and converts them to sats.
/// Same rules as `web/core.js` and the Kotlin `LensCore`, so every platform agrees.
public enum LensCore {
    private static let mult: [String: Double] = [
        "k": 1e3, "thousand": 1e3,
        "m": 1e6, "mm": 1e6, "mn": 1e6, "million": 1e6,
        "b": 1e9, "bn": 1e9, "billion": 1e9,
        "t": 1e12, "tn": 1e12, "trillion": 1e12,
    ]
    // No price has more than 40 digits. The limits keep long lines fast.
    private static let num = #"([0-9]{1,3}(?:,[0-9]{3}){1,12}|[0-9]{1,40})(?:\.([0-9]{1,2}))?"#

    // Written out, because \s, \d and \b do not mean the same thing in JavaScript, Java and ICU.
    private static let h = #"[ \t\u00A0\u2007\u2009\u202F]"#
    private static let dash = #"[-\u2010-\u2015\u2212]"#
    private static let letters = #"[A-Za-z0-9_\u00C0-\u024F]"#
    private static let ends = "(?![A-Za-z])"

    private static func anyCase(_ word: String) -> String {
        word.map { "[\($0.lowercased())\($0.uppercased())]" }.joined()
    }

    private static func words(_ list: [String]) -> String {
        "(?:" + list.map { anyCase($0) }.joined(separator: "|") + ")"
    }

    // A letter multiplier must touch the number: "$25 M" is a price and a size, "$19.99 T-Shirt" is not trillions.
    // A word multiplier may follow a space, in any letter case: "$8 Billion", "$2.5 bn".
    // "12 TN" in capitals is a state, not trillions.
    private static let letterSuf = "(k|K|m|M|mm|MM|b|B|t|T)"
    private static let wordSuf = "(" + words(["thousand", "million", "billion", "trillion", "bn"]) + "|[mMtT]n)"
    private static let suf = "(?:" + letterSuf + "|" + h + "{0,2}" + wordSuf + ")?"

    // The amount ends here, or touches a unit: "$1.50ea", "$20OFF".
    private static let unit = words(["ea", "each", "off"]) + ends
    private static let end = "(?:(?!" + letters + ")|(?=" + unit + "))(?![.,][0-9])"
    private static let usdCode = anyCase("usd")

    // The patterns are constants. A failure here is a programming error.
    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    // $1,299.99  $15k  $1.2M  $.99  US$40  USD 12.50  12.50 USD  § (a common misread of $)
    private static let re = regex(
        "(?:US" + h + #"?\$|\$|§|"# + usdCode + h + "?)" + h + "?(?:" + num + #"|\.([0-9]{1,2}))"# + suf + end
            + "|" + num + h + "?" + usdCode + "(?!" + letters + ")")

    // The text beside a match can show that it is not a plain US dollar amount.
    // Then there is no label: a missing label is better than a wrong one.
    private static let codes = [
        "AUD", "BBD", "BMD", "BSD", "BZD", "CAD", "FJD", "GYD", "HKD", "JMD", "KYD", "LRD",
        "NAD", "NZD", "SGD", "SRD", "TTD", "TWD", "XCD", "MXN", "ARS", "CLP", "DOP",
        "UYU", "BRL", "CNY", "EUR", "GBP", "JPY", "CHF",
    ]
    private static let code = words(codes + ["COP"])
    // A unit, and the other end of a range: "$5ea CAD", "$9.99/mo CAD", "$1.2mn-$1.5mn CAD", "CAD $5-$10".
    private static let per = "(?:" + h + "*(?:(?:/|" + anyCase("per") + h + ")" + h + "*(?:[0-9]{1,4}" + h + "?)?[A-Za-z]{1,8}" + ends + "|" + unit + #")\.?(?:"# + h + "*,)?)?"
    private static let signed = #"\$"# + h + #"?(?:[0-9][0-9.,]*|\.[0-9]{1,2})"# + suf
    private static let to = h + "*(?:" + dash + "|" + anyCase("to") + ")" + h + "*"
    private static let notUsdBefore = regex(
        "(?:^|[^A-Za-z])(?:[ACJRS]|BZ|CAN|EC|RD|TT|(?:AU|CA|CDN|CN|HK|MX|NT|NZ|SG)" + h + "?|" + code + h + "*(?::" + h + "*)?)(?:"
            + signed + per + to + ")?$")
    private static let notUsdAfter = regex(
        "^" + per + "(?:" + to + signed + per + ")?" + h + #"*(?:[(\[]"# + h + "*)?" + code + ends)
    // A line that names another currency makes each plain "$" on it doubtful: "$1.50ea - CAD", "CAD: 2 for $5", "C$5, $10".
    // Codes that can be words count in capitals only.
    private static let other = "(?:" + words(codes + ["CDN"])
        + "|COP|BND|SBD|SEK|NOK|DKK|PLN|CZK|HUF|INR|IDR|KRW|MYR|PHP|THB|VND|ZAR|ILS|AED|SAR|RUB|UAH|NGN|PKR|EGP)" + ends
    private static let otherSign = #"(?:[ABCGJLNRST]|AR|AU|AUS|BB|BZ|CA|CAN|Can|CDN|CI|CN|COL|EC|HK|MEX|Mex|MX|NT|NZ|RD|SG|TT)\$(?![A-Za-z])"#
    private static let otherName = "(?:" + words(["peso", "pesos"]) + "|"
        + words(["canadian", "australian", "zealand", "kong", "singapore", "jamaican", "taiwan"]) + h + "{1,3}"
        + words(["dollar", "dollars"]) + ")" + ends
    private static let anywhere = regex(
        "(?:^|[^A-Za-z]|[0-9/ ]" + words(["ea", "each", "off", "mo", "yr", "x"]) + ")(?:" + other + "|" + otherSign + "|" + otherName + ")")
    // Only a direct conversion keeps the "$": "100 CAD = $73", "$73 (C$100)". Not "2 x 5 CAD = $10", "$5 = 2 CAD items", "CAD 6 ($1.20/100 g)".
    private static let amount = "(?:[0-9][0-9.,]*(?:" + h + #"[0-9]{3}(?![0-9])){0,4}|\.[0-9]{1,2})"# + suf
    private static let otherPrice: String = {
        let codeFirst = other + h + "{0,3}[$€£¥]?" + h + "?" + amount
        let signFirst = otherSign + h + "?" + amount
        return "(?:" + codeFirst + "|" + signFirst + "|" + amount + h + "{0,3}" + other + ")"
    }()
    private static let equals = h + "{0,3}(?:[=≈]" + h + #"{0,3}[~≈]?|[(\[]"# + h + "{0,3}[=~≈])" + h + "{0,3}"
    // A sum is not a conversion: "2 x $5 CAD = $10", "3 @ $2.50 = 7.50 CAD". So "=" needs a left side without another number or sign of arithmetic.
    private static let math = "+*×/÷@#%"
    private static let mathWord = "(?:[0-9][xX]|(?:^|[^A-Za-z])" + words([
        "x", "times", "by", "at", "plus", "minus", "each", "per", "two", "three", "four", "five",
        "six", "seven", "eight", "nine", "ten", "twelve", "dozen", "pair",
    ]) + ends + ")"
    private static let noMath = "^(?!.*" + mathWord + ")[^0-9$€£¥" + math + "]*"
    private static let pairBefore = regex(
        noMath + "(?:^" + h + #"*|[^A-Za-z0-9 \t\u00A0\u2007\u2009\u202F.,+*×/'’-]"# + h + "*|[A-Za-z]" + h + "+)(?:[$€£¥]" + h + "?)?"
            + otherPrice + equals + "$")
    private static let pairEnd = otherPrice + h + #"{0,3}(?:$|[)\]|]|[,;.](?:"# + h + "|$))"
    private static let equalsAfter = regex("^" + equals + pairEnd)
    private static let bracketAfter = regex("^" + h + #"{0,3}[(\[]"# + h + "{0,3}" + pairEnd)
    private static let noMathBefore = regex(noMath + "$")
    private static let mathBefore = regex("(?:[" + math + "]|" + mathWord + ")" + h + "*$")
    // "$34.99 CAN" is a book price. "$5 can" is a drink.
    private static let canAfter = regex("^" + per + "(?:" + h + #"|[(\[]){0,3}CAN"# + ends)
    // The price itself says US dollars: "$5 USD", "$5ea (USD)", "$24.99 US", "USD: $5".
    private static let ownAfter = regex("^" + per + h + #"{0,3}[(\[]?"# + h + "{0,3}(?:" + usdCode + "|US)" + ends)
    private static let ownBefore = regex("(?:^|[^A-Za-z])(?:" + usdCode + "|US)" + h + #"{0,3}[)\]]?"# + h + "{0,3}:?" + h + "{0,3}$")
    // "$19.99T-Shirt" and "$3M&Ms": the letter starts the next word. "$20M-a-year" and "$2M-US$3M" do not.
    private static let nextWord = regex(
        #"^(?:[-\u2010\u2011]|&)(?!(?:an?|per|plus)"# + ends + #"|[A-Z]{1,3}\$)[A-Za-z]"#)
    // "$12 .99" is one split price.
    private static let splitCents = regex("^" + h + #"*(?:\."# + h + "*|,)[0-9]")
    // "$1 000" and "$1’000" are one thousand. "$5 100% cotton" is five.
    private static let moreDigits = regex("^(?:" + h + "|['’])[0-9]{3}(?![0-9%])")
    // "$5-10k": the unit of the first number is not known. "$10 - 20% off" and "$10 - 12.5% off" are ten.
    private static let bareRange = regex(
        "^" + h + "*(?:" + dash + "|" + h + anyCase("to") + h + ")" + h + "*[0-9]+(?:[.,][0-9]+)*(?![.,]?[0-9]|" + h + "?%)")
    private static let otherScale = regex(
        "^" + h + "*" + words(["hundred", "lakh", "lakhs", "crore", "crores"]) + ends)
    // "USD 2 for $5", "USD 3 bottles $10" and "2 USD items": the number counts things. "USD 20 or $15" and "USD 20 for 2 nights" are prices.
    private static let items = h + "{0,3}-?" + h + "{0,3}"
        + words(["item", "items", "pc", "pcs", "piece", "pieces", "pack", "packs", "unit", "units", "ct", "count"]) + ends
    private static let anyCode = "(?:" + usdCode + ends + "|" + other + ")"
    private static let codePrice: String = {
        let codeFirst = anyCode + h + "{0,3}[$€£¥]?" + h + "?[0-9.]"
        return "(?:" + codeFirst + "|US" + h + #"?\$|"# + otherSign + "|[0-9][0-9.,]*" + h + "{0,3}" + anyCode + ")"
    }()
    private static let joiner = "(?:[:=/]|" + dash + ")"
    private static let things = h + "{0,3}-?" + h + "{0,3}(?!" + words(["and", "or", "to", "each", "ea", "per", "plus", "a", "us", "usd"]) + ends
        + ")[A-Za-z]{1,16}(?:" + h + "{1,2}[A-Za-z]{1,16}){0,4}(?:" + h + "{0,2}" + joiner + "?" + h + "{0,2}[$€£¥]|(?:"
        + h + "{0,2}" + joiner + h + "{0,2}|" + h + "{1,3})" + codePrice + ")"
    private static let itemsAfter = regex("^" + items)
    private static let countAfter: NSRegularExpression = {
        let forNumber = h + "{0,3}" + anyCase("for") + h + "{0,3}[0-9.,]+" + h + "{0,3}(?:$|[,;)])"
        let times = h + "{0,3}[xX×*@]" + h + "{0,3}[A-Z]{0,3}" + h + "?[$€£¥]?" + h + "?[0-9.]"
        let slash = h + "{0,3}/" + h + "{0,3}(?:[A-Z]{0,3}" + h + "?[$€£¥]|" + codePrice + ")"
        return regex("^(?:" + items + "|" + things + "|" + forNumber + "|" + times + "|" + slash + ")")
    }()
    // "USD 20% off $5" is a discount.
    private static let percent = regex("^" + h + "{0,3}[%％]")
    // Before "12 USD": the rest of a number ("1.234,56 USD", "1 234 USD"), a range, or another sign or word.
    private static let partBefore = regex(
        "(?:[0-9](?:[.,'’:/]|" + h + "+|" + h + "*" + dash + h + "*)|[$€£¥]" + h + "*|" + letters + ")$")
    private static let usFirst = regex("^[Uu]")
    private static let letterLast = regex("[A-Za-z]$")

    private static func has(_ rule: NSRegularExpression, _ s: String) -> Bool {
        rule.firstMatch(in: s, options: [], range: NSRange(location: 0, length: s.utf16.count)) != nil
    }

    private static func pairAfter(_ before: String, _ after: String) -> Bool {
        (has(equalsAfter, after) && has(noMathBefore, before)) || (has(bracketAfter, after) && !has(mathBefore, before))
    }

    private static func saysOther(_ before: String, _ after: String, anywhere: Bool) -> Bool {
        if has(ownAfter, after) || has(ownBefore, before) { return false }
        return has(canAfter, after) || (anywhere && !has(pairBefore, before) && !pairAfter(before, after))
    }

    /// `group` returns the text of a capture group of `re`.
    private static func plainDollars(_ raw: String, _ group: (Int) -> String?, _ before: String, _ after: String) -> Bool {
        if let count = group(6) {
            return !has(partBefore, before) && !(group(7) == nil && count.count <= 3 && has(itemsAfter, after))
        }
        if has(has(usFirst, raw) ? letterLast : notUsdBefore, before) { return false }
        let cents = group(2) != nil || group(3) != nil
        let scale = group(4) != nil || group(5) != nil
        if group(4) != nil && has(nextWord, after) { return false }
        if !cents && !scale && (has(splitCents, after) || ((group(1) ?? "").count <= 3 && has(moreDigits, after))) { return false }
        if !raw.contains(where: { "$§".contains($0) }) && has(percent, after) { return false }
        if !cents && !scale && (group(1) ?? "").count <= 3 && !raw.contains(where: { "$§".contains($0) }) && has(countAfter, after) { return false }
        return !has(bareRange, after) && !has(otherScale, after)
            && (!has(notUsdAfter, after) || pairAfter(before, after))
    }

    private static func value(_ intPart: String?, _ dec: String?, _ suf: String?) -> Double {
        let digits = (intPart ?? "0").replacingOccurrences(of: ",", with: "") + (dec.map { "." + $0 } ?? "")
        var v = Double(digits) ?? Double.nan
        if let suf = suf { v *= mult[suf.lowercased()] ?? 1 }
        return v
    }

    // Only the text near a price can change its meaning, so a long line stays fast.
    private static let near = 64

    // "$5-to-$10" is "$5 to $10". The length stays the same, so each position does too.
    private static let toDashes = try! NSRegularExpression(pattern: "[-\\u2010-\\u2015][Tt][Oo][-\\u2010-\\u2015]")

    public static func findAmounts(_ text: String) -> [Amount] {
        let ns = NSMutableString(string: text)
        toDashes.replaceMatches(in: ns, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: " to ")
        let text = ns as String
        let isAnywhere = has(anywhere, text)
        var out: [Amount] = []
        for m in re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            let end = m.range.location + m.range.length
            let raw = ns.substring(with: m.range)
            let from = max(0, m.range.location - near)
            let before = ns.substring(with: NSRange(location: from, length: m.range.location - from))
            let after = ns.substring(with: NSRange(location: end, length: min(near, ns.length - end)))
            guard plainDollars(raw, group, before, after) else { continue }
            if raw.hasPrefix("$") || raw.hasPrefix("§"), saysOther(before, after, anywhere: isAnywhere) { continue }
            let usd = group(6) != nil
                ? value(group(6), group(7), nil)
                : value(group(1), group(2) ?? group(3), group(4) ?? group(5))
            guard usd.isFinite, usd > 0 else { continue }
            out.append(Amount(start: m.range.location, end: end, raw: raw.trimmingCharacters(in: .whitespaces), usd: usd))
        }
        return out
    }

    /// Each line is its words in reading order. Returns hits in the same pixel space.
    public static func findInLines(_ lines: [[Word]]) -> [Hit] {
        var hits: [Hit] = []
        for line in lines {
            let words = line.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            var text = ""
            var length = 0
            var spans: [(start: Int, end: Int)] = []
            for (i, w) in words.enumerated() {
                if i > 0 {
                    text += " "
                    length += 1
                }
                let n = w.text.utf16.count
                spans.append((start: length, end: length + n))
                text += w.text
                length += n
            }
            for a in findAmounts(text) {
                var box: Box?
                for (i, w) in words.enumerated() where spans[i].start < a.end && spans[i].end > a.start {
                    box = box?.union(w.box) ?? w.box
                }
                if let box = box {
                    hits.append(Hit(raw: a.raw, usd: a.usd, box: box))
                }
            }
        }
        return hits
    }

    public static func toSats(_ usd: Double, btcUsd: Double) -> Int64 {
        saturated((usd / btcUsd * 1e8).rounded())
    }

    /// Double to Int64 without a trap. Swift stops the program when `Int64(_:)` gets a value out of range,
    /// and the text reader can give any number. Kotlin and JavaScript do not stop, so this keeps the ports equal.
    static func saturated(_ v: Double) -> Int64 {
        if v.isNaN { return 0 }
        if v >= 9_223_372_036_854_775_807.0 { return Int64.max }
        if v <= -9_223_372_036_854_775_808.0 { return Int64.min }
        return Int64(v)
    }

    /// 1234567 -> "1,234,567"
    static func grouped(_ n: Int64) -> String {
        let digits = Array(String(n.magnitude))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return (n < 0 ? "-" : "") + out
    }

    /// "2.170" -> "2.17", "20.0" -> "20"
    static func trimZeros(_ s: String) -> String {
        guard s.contains(".") else { return s }
        var t = s
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }

    /// Exact form for lists: "171,263 sats".
    public static func satsFull(_ n: Int64) -> String {
        grouped(n) + " sats"
    }

    /// Compact form for on-screen labels: "55,994 sats", "171k sats", "2.17M sats", "₿15.81".
    public static func satsShort(_ n: Int64) -> String {
        if n < 100_000 { return grouped(n) + " sats" }
        // The unit changes where the rounded number does: 999,500 sats is "1M sats", not "1000k sats".
        if n < 999_500 { return "\(Int64((Double(n) / 1000).rounded()))k sats" }
        if n < 99_950_000 {
            return trimZeros(fixed(n < 10_000_000 ? "%.2f" : "%.1f", Double(n) / 1e6)) + "M sats"
        }
        return "₿" + trimZeros(fixed(n < 1_000_000_000 ? "%.3f" : "%.2f", Double(n) / 1e8))
    }

    /// Number text with a point as the decimal mark on every device, like `Locale.US` in the Kotlin core.
    private static func fixed(_ format: String, _ value: Double) -> String {
        String(format: format, locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// "$129.99", "$1,650"
    public static func usd(_ v: Double) -> String {
        let cents = saturated((v * 100).rounded())
        let whole = cents / 100
        let frac = cents % 100
        if frac == 0 { return "$" + grouped(whole) }
        return "$" + grouped(whole) + "." + (frac < 10 ? "0" : "") + String(frac)
    }
}

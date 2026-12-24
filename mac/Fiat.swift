import Foundation

// Amount-first scanning keeps the original Vision string indices. A bare
// number is never a price. Unknown or conflicting markers fail closed.
extension Reader {
    typealias MoneyMatch = (Double, Range<String.Index>, Fiat)
    // The second form is cents without dollars, "$.99", and needs a sign before it.
    private static let numeric = try! NSRegularExpression(pattern:#"(?:[0-9]+(?:[.,'’\u202F\u00A0\u2009\u2007][0-9]+| [0-9]{3}(?![0-9]))*|(?:(?<=[$€£])|(?<=[$€£]\h))\.[0-9]{1,2}(?![0-9]))"#)
    private static let prefix = try! NSRegularExpression(pattern:#"(?<![\p{L}\p{N}_\p{Sc}])((?i:(?:USD|CAD|AUD)\h*[−-]?\h*\$|EUR\h*[−-]?\h*€|GBP\h*[−-]?\h*£|JPY\h*[−-]?\h*[¥￥]|(?:US|CA|AU)\h?\$|JP\h?[¥￥]|[AC]\$|USD|EUR|GBP|CAD|AUD|CHF|JPY)|[$€£¥￥])\h*([−-]?)\h*$"#)
    // A touching letter that starts the next word is not a multiplier: "$19.99T-Shirt", "$3M&Ms".
    // "TN" and "MN" in capitals after a price are states.
    private static let postfix = try! NSRegularExpression(pattern:#"^(?:\h{0,2}((?i:thousand|million|billion|trillion|bn)|[mMtT]n)\b|((?i:mm|[kmbt]))\b(?!(?:[-\u2010\u2011]|&)(?!(?:an?|per|plus)\b|[A-Z]{1,3}[$€£¥￥])\p{L}))?(?:\h*([A-Za-z]{3,4}|[€£¥￥])(?![\p{L}\p{N}_]))?"#)
    // A code between two amounts belongs to the next price in "USD 10 CAD 12",
    // but to the current price in "10 USD 12 CAD" or "$10 CAD 20% off".
    private static let followingAmount = try! NSRegularExpression(pattern:#"^\h*[0-9]+(?:[.,'’][0-9]+)*"#)
    private static let currencyCodes = Set(Locale.Currency.isoCurrencies.map { $0.identifier }).union(Locale.commonISOCurrencyCodes).union(["BTC","XBT","CNH","RMB","USDT","USDC","CDN"])
    private static let foreignPrefix = try! NSRegularExpression(pattern:#"(?:^|[^A-Za-z])(?i:AU|CA|HK|NZ|SG|MX|NT|CN|RMB|R|S|[A-Z]{3,4})\h*[−-]?\h*$"#)
    private static let multi:[String:Double] = ["k":1e3,"thousand":1e3,"m":1e6,"mm":1e6,"mn":1e6,"million":1e6,"b":1e9,"bn":1e9,"billion":1e9,"t":1e12,"tn":1e12,"trillion":1e12]
    private static let groupedUS = try! NSRegularExpression(pattern:#"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]{1,2})?$"#)
    private static let groupedEU = try! NSRegularExpression(pattern:#"^(?:[0-9]+|[0-9]{1,3}(?:\.[0-9]{3})+)(?:,[0-9]{1,2})?$"#)
    private static let spaced = try! NSRegularExpression(pattern:#"^[0-9]{1,3}(?: [0-9]{3})+(?:[.,][0-9]{1,2})?$"#)
    private static func code(_ mark:String) -> Fiat? {
        let value = mark.uppercased().filter{!$0.isWhitespace && $0 != "−" && $0 != "-"}
        switch value {
        case "$","US$","USD$":return .usd
        case "C$","CA$","CAD$":return .cad
        case "A$","AU$","AUD$":return .aud
        case "€","EUR€":return .eur
        case "£","GBP£":return .gbp
        case "¥","￥","JP¥","JP￥","JPY¥","JPY￥":return .jpy
        default:return Fiat(rawValue:value)
        }
    }
    private static func decimal(_ raw:String, _ code:Fiat) -> Double? {
        guard raw.utf8.count <= 48 else {return nil}
        let n = raw.map { $0.isWhitespace ? " " : String($0) }.joined()
        if code == .jpy && n.contains(".") {return nil}
        if n.first == "." {return Double("0"+n).flatMap{$0 > 0 ? $0 : nil}}
        var plain = n
        func fits(_ expr:NSRegularExpression, _ text:String) -> Bool {
            expr.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
        }
        if code == .chf && (n.contains("'") || n.contains("’")) {
            let swiss = n.replacingOccurrences(of:"’",with:" ").replacingOccurrences(of:"'",with:" ")
            guard !n.contains(" "),fits(spaced,swiss) else {return nil}
            plain = swiss.replacingOccurrences(of:" ",with:"").replacingOccurrences(of:",",with:".")
        } else if (code == .eur || code == .chf || code == .cad) && fits(spaced,n) {
            plain = n.replacingOccurrences(of:" ",with:"").replacingOccurrences(of:",",with:".")
        } else if (code == .eur || code == .chf || code == .cad) && fits(groupedEU,n) && !fits(groupedUS,n) {
            // In dollar amounts a lone period with three decimals is unsafe.
            if code != .eur && n.contains(".") && !n.contains(",") {return nil}
            plain = n.replacingOccurrences(of:".",with:"").replacingOccurrences(of:",",with:".")
        } else if fits(groupedUS,n) {
            plain = n.replacingOccurrences(of:",",with:"")
        } else {return nil}
        guard let value=Double(plain),value.isFinite,value>0,code != .jpy || value.rounded()==value else {return nil}
        return value
    }
    // Match only currency qualifications, not accounting negatives, discounts
    // or prose. Spaces preserve the UTF-16 coordinates used by Apple Vision.
    private static let qualified = try! NSRegularExpression(pattern:#"(?:\(\h*[A-Za-z]{2,4}\h*\)|\[\h*[A-Za-z]{2,4}\h*\])"#)
    private static let separatorCode = try! NSRegularExpression(pattern:#"(?:\b([A-Za-z]{3,4})\h*([,:：;|/\u00B7])(?=\h*(?:[$€£¥￥(]|[0-9]))|(?<=[0-9])\h*([,:：;|/\u00B7\u2010-\u2015\u2212-])\h*([A-Za-z]{3,4})\b(?!\h*[−+-]?\h*[$€£¥￥0-9]))"#)
    // A suffix on the far end of a range may qualify both endpoints. Do not
    // guess that just one is in USD or let a foreign endpoint disappear.
    private static let priceRange: NSRegularExpression = {
        // Reuse the tokenizer for both endpoints. A separate, more limited
        // number pattern here would leak a partial USD price for "$10–1 200 MXN".
        let scale = #"(?:\h{0,2}(?:thousand|million|billion|trillion|bn|[mt]n|mm|[kmbt])\b)?"#
        let endpoint = numeric.pattern + scale
        let separator = #"\h*(?:[-\u2010-\u2015\u2212]|\bto\b)\h*"#
        return try! NSRegularExpression(pattern: #"(?i)[$€£¥￥]\h*"# + endpoint + separator +
            #"((?:(?:us|ca|au|[ac])?\$|[€£¥￥]))?\h*"# + endpoint)
    }()
    // The currency can come after a unit: "$5ea CAD", "$9.99/mo CAD", "$5-$10 each MXN".
    // Some codes are also words, as in "$20 off all items".
    private static let codeAfterUnit: NSRegularExpression = {
        let unit = #"(?:\h*(?:(?:/|per\h)\h*(?:[0-9]{1,4}\h?)?[a-z]{1,8}|ea|each|off)(?![\p{L}\p{N}_])\.?(?:\h*,)?)"#
        let scale = #"(?:\h{0,2}(?:thousand|million|billion|trillion|bn|[mt]n|mm|[kmbt])\b)?"#
        let far = #"(?:\h*(?:[-\u2010-\u2015\u2212]|to\b)\h*(?:(?:US)?\$|[€£¥￥])\h?(?:[0-9][0-9.,]*|\.[0-9]{1,2})"# + scale + ")"
        return try! NSRegularExpression(pattern:"(?i)^(?:" + unit + "(?:" + far + unit + "?)?|" + far + unit + #")\h*(?:[(\[]\h*)?([a-z]{3,4})(?![\p{L}\p{N}_])"#)
    }()
    private static let codeWords: Set = ["ALL","TRY","TOP","CUP","PEN","GEL","MOP","SOS","MAD","BAM","RON","STD"]
    private static let rangeJoin = try! NSRegularExpression(pattern:#"(?i)^(?:\h*(?:(?:/|per\h)\h*[a-z]{1,8}|ea|each))?\.?\h*(?:[-\u2010-\u2015\u2212]|to\b)\h*$"#)
    private static func joins(_ between:String) -> Bool {
        between.utf16.count <= 24 && rangeJoin.firstMatch(in:between,range:NSRange(between.startIndex...,in:between)) != nil
    }
    private static func otherCurrencyAfterUnit(_ after:String, _ currency:Fiat) -> Bool {
        let near = String(after.prefix(96))
        guard let hit = codeAfterUnit.firstMatch(in:near,range:NSRange(near.startIndex...,in:near)) else {return false}
        let word = (near as NSString).substring(with:hit.range(at:1)).uppercased()
        return currencyCodes.contains(word) && !codeWords.contains(word) && code(word) != currency
    }
    // A line that names another currency makes each plain "$" on it doubtful: "$1.50ea - CAD", "CAD: 2 for $5", "C$5, $10".
    // Codes that can be words count in capitals only. The same rules are in LensCore.
    private static let otherCurrency = #"(?:(?i:AUD|BBD|BMD|BSD|BZD|CAD|FJD|GYD|HKD|JMD|KYD|LRD|NAD|NZD|SGD|SRD|TTD|TWD|XCD|MXN|ARS|CLP|DOP|UYU|BRL|CNY|EUR|GBP|JPY|CHF|CDN)|COP|BND|SBD|SEK|NOK|DKK|PLN|CZK|HUF|INR|IDR|KRW|MYR|PHP|THB|VND|ZAR|ILS|AED|SAR|RUB|UAH|NGN|PKR|EGP)(?![A-Za-z])"#
    private static let otherSign = #"(?:[ABCGJLNRST]|AR|AU|AUS|BB|BZ|CA|CAN|Can|CDN|CI|CN|COL|EC|HK|MEX|Mex|MX|NT|NZ|RD|SG|TT)\$(?![A-Za-z])"#
    private static let otherName = #"(?i:pesos?|(?:canadian|australian|zealand|kong|singapore|jamaican|taiwan)\h{1,3}dollars?)(?![A-Za-z])"#
    private static let otherAnywhere = try! NSRegularExpression(pattern:"(?:^|[^A-Za-z]|[0-9/ ](?i:ea|each|off|mo|yr|x))(?:" + otherCurrency + "|" + otherSign + "|" + otherName + ")")
    // Only a direct conversion keeps the "$": "100 CAD = $73", "$73 (C$100)". Not "2 x 5 CAD = $10", "$5 = 2 CAD items", "CAD 6 ($1.20/100 g)".
    private static let amountText = #"(?:[0-9][0-9.,]*(?:\h[0-9]{3}(?![0-9])){0,4}|\.[0-9]{1,2})(?:\h{0,2}(?i:thousand|million|billion|trillion|bn|[mt]n|mm|[kmbt]))?"#
    private static let perUnit = #"(?:\h*(?i:(?:/|per\h)\h*(?:[0-9]{1,4}\h?)?[a-z]{1,8}|ea|each|off)(?![A-Za-z])\.?(?:\h*,)?)?"#
    private static let otherPrice = "(?:" + otherCurrency + #"\h{0,3}[$€£¥￥]?\h?"# + amountText + "|" + otherSign + #"\h?"# + amountText + "|" + amountText + #"\h{0,3}"# + otherCurrency + ")"
    private static let equals = #"\h{0,3}(?:[=≈]\h{0,3}[~≈]?|[(\[]\h{0,3}[=~≈])\h{0,3}"#
    // A sum is not a conversion: "2 x $5 CAD = $10", "3 @ $2.50 = 7.50 CAD". So "=" needs a left side without another number or sign of arithmetic.
    private static let math = "+*×/÷@#%"
    private static let mathWord = "(?:[0-9][xX]|(?:^|[^A-Za-z])(?i:x|times|by|at|plus|minus|each|per|two|three|four|five|six|seven|eight|nine|ten|twelve|dozen|pair)(?![A-Za-z]))"
    private static let noMath = "^(?!.*" + mathWord + ")[^0-9$€£¥￥" + math + "]*"
    private static let pairBefore = try! NSRegularExpression(pattern:noMath + #"(?:^\h*|[^A-Za-z0-9\h.,+*×/'’-]\h*|[A-Za-z]\h+)(?:[$€£¥￥]\h?)?"# + otherPrice + equals + "[-−+]?$")
    private static let pairEnd = otherPrice + #"\h{0,3}(?:$|[)\]|]|[,;.](?:\h|$))"#
    private static let equalsAfter = try! NSRegularExpression(pattern:"^" + equals + pairEnd)
    private static let bracketAfter = try! NSRegularExpression(pattern:#"^\h{0,3}[(\[]\h{0,3}"# + pairEnd)
    private static let noMathBefore = try! NSRegularExpression(pattern:noMath + "$")
    private static let mathBefore = try! NSRegularExpression(pattern:"(?:[" + math + "]|" + mathWord + #")\h*$"#)
    // "CAD: 2 for $5", "CAD 3 bottles $10" and "2 CAD items": the number counts things. "CAD 20 or $15" and "CAD 20 for 2 nights" are prices.
    private static let items = #"\h{0,3}-?\h{0,3}(?i:item|items|pc|pcs|piece|pieces|pack|packs|unit|units|ct|count)(?![A-Za-z])"#
    private static let anyCode = "(?:(?i:USD)(?![A-Za-z])|" + otherCurrency + ")"
    private static let codePrice = "(?:" + anyCode + #"\h{0,3}[$€£¥￥]?\h?[0-9.]|US\h?\$|"# + otherSign + #"|[0-9][0-9.,]*\h{0,3}"# + anyCode + ")"
    private static let things = #"\h{0,3}-?\h{0,3}(?!(?i:and|or|to|each|ea|per|plus|a|us|usd)(?![A-Za-z]))[A-Za-z]{1,16}(?:\h{1,2}[A-Za-z]{1,16}){0,4}(?:\h{0,2}(?:[:=/]|[-\u2010-\u2015\u2212])?\h{0,2}[$€£¥￥]|(?:\h{0,2}(?:[:=/]|[-\u2010-\u2015\u2212])\h{0,2}|\h{1,3})"# + codePrice + ")"
    private static let itemsAfter = try! NSRegularExpression(pattern:"^" + items)
    private static let countAfter = try! NSRegularExpression(pattern:"^(?:" + items + "|" + things + #"|\h{0,3}(?i:for)\h{0,3}[0-9.,]+\h{0,3}(?:$|[,;)])|\h{0,3}[xX×*@]\h{0,3}[A-Z]{0,3}\h?[$€£¥￥]?\h?[0-9.]|\h{0,3}/\h{0,3}(?:[A-Z]{0,3}\h?[$€£¥￥]|"# + codePrice + "))")
    // "$34.99 CAN" is a book price. "$5 can" is a drink.
    private static let canAfter = try! NSRegularExpression(pattern:"^" + perUnit + #"(?:\h|[(\[]){0,3}CAN(?![A-Za-z])"#)
    // The price itself says US dollars: "$5ea (USD)", "$24.99 US", "USD: $5".
    private static let ownAfter = try! NSRegularExpression(pattern:"^" + perUnit + #"\h{0,3}[(\[]?\h{0,3}(?:(?i:USD)|US)(?![A-Za-z])"#)
    private static let ownBefore = try! NSRegularExpression(pattern:#"(?:^|[^A-Za-z])(?:(?i:USD)|US)\h{0,3}[)\]]?\h{0,3}:?\h{0,3}$"#)
    private static let afterPrice = try! NSRegularExpression(pattern:#"\$\h?"# + amountText + perUnit + #"[\h,;:=|/•·)(\]\[\u2010-\u2015-]*$"#)
    private static let timesDollar = try! NSRegularExpression(pattern:#"[0-9]\h*[xX]\$\h?$"#) // "12x$5"
    private static let separatorEnd = try! NSRegularExpression(pattern:#"[,;:=|/•·)(\]\[\u2010-\u2015-]\h*$"#)
    private static func has(_ rule:NSRegularExpression, _ s:String) -> Bool {
        rule.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) != nil
    }
    private static func otherDollar(_ before:String, _ after:String, _ raw:NSString, _ price:NSRange, anywhere:Bool) -> Bool {
        let near = String(after.prefix(64)), left = String(before.suffix(64))
        if has(ownAfter,near) || has(ownBefore,left) {return false}
        if has(canAfter,near) {return true}
        guard anywhere else {return false}
        // The original text: brackets around a currency are spaces in the other one.
        let from = max(0,price.location-64), end = NSMaxRange(price)
        let rawLeft = raw.substring(with:NSRange(location:from,length:price.location-from))
        let rawRight = raw.substring(with:NSRange(location:end,length:min(64,raw.length-end)))
        return !has(pairBefore,rawLeft) && !(has(equalsAfter,rawRight) && has(noMathBefore,rawLeft)) && !(has(bracketAfter,rawRight) && !has(mathBefore,rawLeft))
    }
    static func matches(_ text:String) -> [MoneyMatch] {
        guard text.utf16.count < 8192, text.contains(where:{$0.isNumber}) else {return []}
        guard text.contains(where:{"tT([,:：;|/\u{00B7}-\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2015}\u{2212}".contains($0)}) else {return scanMoney(text, raw:text, excluding:[])}
        let mutable = NSMutableString(string:text)
        var qualifiers = [NSRange]()
        for hit in qualified.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
            let word = mutable.substring(with:hit.range).trimmingCharacters(in:.letters.inverted).uppercased()
            guard currencyCodes.contains(word) || word == "KR" else {continue}
            qualifiers.append(hit.range)
            mutable.replaceCharacters(in:NSRange(location:hit.range.location,length:1),with:" ")
            mutable.replaceCharacters(in:NSRange(location:NSMaxRange(hit.range)-1,length:1),with:" ")
        }
        let spaced = mutable as String
        for hit in separatorCode.matches(in:spaced,range:NSRange(spaced.startIndex...,in:spaced)) {
            let prefix = hit.range(at:1).location != NSNotFound
            let word = mutable.substring(with:hit.range(at:prefix ? 1 : 4)).uppercased()
            if currencyCodes.contains(word) {
                mutable.replaceCharacters(in:hit.range(at:prefix ? 2 : 3),with:" ")
            }
        }
        // "$5-to-$10" is "$5 to $10". The length stays the same, so each position does too.
        let to = #"[-\u2010-\u2015]to[-\u2010-\u2015]"#
        let raw = text.replacingOccurrences(of:to,with:" to ",options:[.regularExpression,.caseInsensitive])
        mutable.replaceOccurrences(of:to,with:" to ",options:[.regularExpression,.caseInsensitive],range:NSRange(location:0,length:mutable.length))
        let normalized = mutable as String
        let exclusions = priceRange.matches(in:normalized,range:NSRange(normalized.startIndex...,in:normalized)).compactMap { hit -> NSRange? in
            // Never infer the missing unit on a bare endpoint. Two explicit
            // prices are independent unless qualified by a code or a note.
            let end = NSMaxRange(hit.range)
            // Resolve ownership from the range, not from the next price. An
            // attached or space-separated suffix belongs to this range even
            // if a new independent amount follows ("$10–1200CAD $4.50").
            // A delimiter *before* the code, or an attached "CAD$", instead
            // starts another field. Normalized qualifiers retain UTF-16 offsets.
            guard let range = Range(hit.range,in:normalized) else {return hit.range}
            var tail = normalized[range.upperBound...]
            tail = tail.drop(while:{$0.isWhitespace})
            while tail.first == "(" || tail.first == "[" {
                guard let close = tail.firstIndex(where:{$0 == ")" || $0 == "]"}),
                      !tail[..<close].contains(where:{"$€£¥￥".contains($0)}) else {break}
                tail = tail[tail.index(after:close)...].drop(while:{$0.isWhitespace})
            }
            // "$100 - 12.5% off" is a price and a discount.
            if hit.range(at:1).location == NSNotFound, let c = tail.first, "%％".contains(c) {return nil}
            let tag = tail.prefix(while:{$0.isLetter})
            if currencyCodes.contains(tag.uppercased()),
               !tail[tag.endIndex...].hasPrefix("$"), tail[tag.endIndex...].first?.isNumber != true {
                let tagEnd = normalized.utf16.distance(from:normalized.startIndex,to:tag.endIndex)
                return NSRange(location:hit.range.location,length:tagEnd-hit.range.location)
            }
            if hit.range(at:1).location == NSNotFound ||
                annotated(mutable,from:hit.range.location,start:hit.range.location,finish:end) {
                return hit.range
            }
            return nil
        }
        let hits = scanMoney(normalized, raw:raw, excluding:exclusions)
        if normalized == text {return hits}
        return hits.compactMap { value,span,unit in
            var box = NSRange(span,in:normalized)
            for range in qualifiers where NSIntersectionRange(box,range).length > 0 {box = NSUnionRange(box,range)}
            guard let original = Range(box,in:text) else {return nil}
            // Separator normalization may remove a receipt's trailing minus
            // before its currency code. Preserve the sign and the Vision span.
            let credit = text[original].range(of:#"[0-9](?:\h*−|-)\h*[(\[]?\h*[a-zA-Z]{3,4}\b"#,options:.regularExpression) != nil
            return (credit ? -abs(value) : value,original,unit)
        }
    }
    // The closing parenthesis ends an accounting amount, not necessarily its
    // currency. Consume the entire code even after a colon, dash or comma.
    private static let outsideCode = try! NSRegularExpression(pattern:#"^\h*(?:[,:：;|/\u00B7\u2010-\u2015\u2212-]\h*)?([A-Za-z]{3,4})\b"#)
    private static let nextPrice = try! NSRegularExpression(pattern:#"^\h*([−-]?\h*(?:[$€£¥￥]\h*[−-]?\h*)?)[0-9]+(?:[.,'’][0-9]+)*"#)
    private static func isQuantity(_ afterNumber:Substring) -> Bool {
        let text = afterNumber.drop(while:{$0.isWhitespace})
        let word = text.prefix(while:{$0.isLetter}).uppercased()
        return text.hasPrefix("%") || text.hasPrefix("％") ||
               (!word.isEmpty && Fiat(rawValue:word) == nil && !["AND","OR","TO"].contains(word))
    }
    private static func adjoiningCode(in line:NSString, at end:Int) -> (code:String,end:Int)? {
        let rest = line.substring(from:end)
        guard let hit = outsideCode.firstMatch(in:rest,range:NSRange(rest.startIndex...,in:rest)) else {return nil}
        let marker = (rest as NSString).substring(with:hit.range(at:1)).uppercased()
        guard currencyCodes.contains(marker) else {return nil}
        // An accounting close already gives us an entire price. Never take
        // a prefix from the next one: "($10), CAD$12" or "($10), CAD 12".
        // A count ("CAD 12 units") is not a second price.
        let finish = end + NSMaxRange(hit.range)
        let next = line.substring(from:finish)
        if let n = nextPrice.firstMatch(in:next,range:NSRange(next.startIndex...,in:next)) {
            let explicit = (next as NSString).substring(with:n.range(at:1)).contains(where:{!$0.isWhitespace})
            let remaining = (next as NSString).substring(from:NSMaxRange(n.range))
            if explicit || !isQuantity(remaining[...]) {return nil}
        }
        return (marker,finish)
    }
    // Standalone (CAD) and [USD] have already been normalized. If a longer
    // adjacent note still mentions a currency, the amount is ambiguous. Check
    // both sides only after the entire signed/qualified range is known.
    private static func annotated(_ text:NSString, from:Int, start:Int, finish:Int) -> Bool {
        func boundary(_ c:Character)->Bool {c.isWhitespace || ",;:：|/-–".contains(c)}
        func hasCode(_ note:Substring)->Bool {
            // An adjacent accounting price is independent, not a prose note.
            if note.contains(where:{$0.isNumber}) {
                let amount = String(note)
                if amount.range(of:#"(?i)^\h*[−-]?(?:[a-z]{3}\h*)?[$€£¥￥]?\h*[0-9][0-9.,’' ]*(?:\h*[a-z]{3})?\h*$"#,options:.regularExpression) != nil {return false}
            }
            return note.split(whereSeparator:{!$0.isLetter}).contains { currencyCodes.contains($0.uppercased()) }
        }
        // Walk across consecutive notes. A standalone code may already be
        // unwrapped during normalization, e.g. "$10 (incl tax) (MXN)".
        var after = text.substring(from:finish).drop(while:boundary)
        var walked = false
        while after.first == "(" || after.first == "[" {
            let note = after.dropFirst().prefix(while:{$0 != ")" && $0 != "]"})
            if hasCode(note) {return true}
            after = after[note.endIndex...].dropFirst().drop(while:boundary);walked = true
        }
        if walked && currencyCodes.contains(after.prefix(while:{$0.isLetter}).uppercased()) {return true}
        var before = text.substring(with:NSRange(location:from,length:start-from))[...]
        walked = false
        while let end = before.lastIndex(where:{!boundary($0)}), before[end] == ")" || before[end] == "]",
              let begin = before[..<end].lastIndex(where:{$0 == "(" || $0 == "["}) {
            if hasCode(before[before.index(after:begin)..<end]) {return true}
            before = before[..<begin];walked = true
        }
        if walked {
            let preceding = before.reversed().drop(while:boundary).prefix(while:{$0.isLetter})
            if currencyCodes.contains(String(preceding.reversed()).uppercased()) {return true}
        }
        return false
    }
    // Test the number itself before assigning its currency. In "12:45 USD 19.99"
    // the minutes must not consume the USD that belongs to the next number.
    private static let joinedLeft = try! NSRegularExpression(pattern:#"[0-9]\h*[:：∶/⁄／‐‑–—−-]\h*$"#)
    private static let joinedRight = try! NSRegularExpression(pattern:#"^(?:\h*[:：∶/⁄／]\h*|[‐‑–—−-])[0-9]"#)
    private static let idContext = try! NSRegularExpression(pattern:#"(?i)(?:[#№]|\b(?:sku|serial|ref(?:erence)?|id|qty|quantity|flight|gate|room|page|version|tracking|score|rank|pin|code|ext|phone|tel|time|timer|date|clock|duration|elapsed|runtime|order\h+(?:id|number|no\.?)|invoice\h+(?:id|number|no\.?))\h*[:=№#-]?)\h*$"#)
    private static let orderContext = try! NSRegularExpression(pattern:#"(?i)\b(?:order|invoice|item)\h*[:#]?\h*$"#)
    private static let nonMoneyUnit = try! NSRegularExpression(pattern:#"(?i)^\h*(?:[°º]\h*[CF]?|[℃℉]|(?:[ap]\.?\h?m\.?|UTC|GMT|[ECMP][DS]T|hrs?|hours?|mins?|minutes?|secs?|seconds?|msec|ms|sats?|satoshis?|px|pixels?|dpi|fps|bpm|mph|kph|km/h|kg|[li]bs?r?|oz|km|miles?|[kmgt]i?b(?:/s)?|[kmgt]?hz|points?|pts?|stars?|votes?|views?|followers?|likes?)\b)"#)
    private static let codeContext = try! NSRegularExpression(pattern:#"(?i)(?:\b(?:echo|printf|select|argv)\h+(?:\$[0-9]+\h*,\h*)*|=\h*(?:sum|avg|count|min|max)\h*\([^)]*|\$[0-9]+\h*[+:*/=]\h*)$"#)
    private static let mathNext = try! NSRegularExpression(pattern:#"^\h*[+:*/=]\h*\$[0-9]"#)
    private static func nonPrice(_ before:String, _ digits:String, _ after:String, suffixOnly:Bool, cad:Bool) -> Bool {
        if has(joinedRight,after) || (suffixOnly && has(joinedLeft,before)) || has(nonMoneyUnit,after) {return true}
        if has(idContext,before) || has(codeContext,before) || has(mathNext,after) {return true}
        if has(orderContext,before) && (suffixOnly || (digits.count >= 4 && digits.allSatisfy({$0.isNumber}))) {return true}
        if cad && after.range(of:#"(?i)^\h*(?:drawing|design|software|file|model)\b"#,options:.regularExpression) != nil {return true}
        return false
    }
    private static func scanMoney(_ text:String, raw:String, excluding exclusions:[NSRange]) -> [MoneyMatch] {
        let src = text as NSString
        let hasNotes = text.contains("(") || text.contains("[")
        let anywhere = has(otherAnywhere,raw)
        var result:[MoneyMatch] = []
        var consumed = 0
        var unlabeledEnd = -1 // the end of a plain "$" price that got no label
        for token in numeric.matches(in:text,range:NSRange(location:0,length:src.length)) {
            let digits = token.range, end = NSMaxRange(digits)
            guard digits.location >= consumed else {continue}
            if let discarded = exclusions.first(where:{NSIntersectionRange(digits,$0).length > 0}) {
                consumed = NSMaxRange(discarded); continue
            }
            let left = src.substring(with:NSRange(location:consumed,length:digits.location-consumed)) as NSString
            let right = src.substring(from:end) as NSString
            let pre = prefix.firstMatch(in:left as String,range:NSRange(location:0,length:left.length))
            if pre == nil && has(timesDollar,left as String) {unlabeledEnd = end}
            guard let post = postfix.firstMatch(in:right as String,range:NSRange(location:0,length:right.length)) else {continue}
            let head = pre.map{left.substring(with:$0.range(at:1))}
            var tail = post.range(at:3).location == NSNotFound ? nil : right.substring(with:post.range(at:3))
            if let word=tail {
                // Reject foreign money *before* disambiguating the next column.
                // In particular, "$10 SEK 12 units" cannot fall back to USD.
                let suffixEnd = NSMaxRange(post.range(at:3))
                if code(word) == nil {
                    if currencyCodes.contains(word.uppercased()) {continue}
                    tail = nil // ordinary prose, e.g. "$20 off"
                } else {
                    let rest = right.substring(from:suffixEnd)
                    if let number = followingAmount.firstMatch(in:rest,range:NSRange(rest.startIndex...,in:rest)) {
                        let afterNumber = (rest as NSString).substring(from:NSMaxRange(number.range))
                        let quantity = isQuantity(afterNumber[...])
                        let orderID = head == nil && (left as String).range(of:#"(?i)\b(?:order|invoice|item|qty|ref)\h*#?\h*$"#,options:.regularExpression) != nil
                        let namedHead = head.map{$0.count > 1} ?? false
                        let groupedNext = (rest as NSString).substring(with:number.range).contains(",") && head.flatMap(code) == .jpy && code(word) == .jpy
                        if !quantity && (orderID || groupedNext || (head != nil && (word.count == 1 || namedHead))) {
                            tail = nil
                        }
                    } else if let head, ["USD","CAD","AUD"].contains(word.uppercased()),
                              rest.hasPrefix("$") || (head.count > 1 && rest.trimmingCharacters(in:.whitespaces).hasPrefix("$")) {
                        tail = nil // next explicit prefix (e.g. "USD$100 CAD$200")
                    }
                }
            }
            guard head != nil || tail != nil else {continue}
            if let head,code(head)==nil {continue}
            var start = pre.map {consumed+$0.range.location} ?? digits.location
            let before = src.substring(to:start)
            let suffixOnly = head==nil
            if suffixOnly {
                if let c=before.last, c.isLetter || c.isNumber || "_.,$€£¥￥".contains(c) {continue}
                if (left as String).range(of:#"[0-9][.,]?\h+$"#,options:.regularExpression) != nil {
                    let order = (left as String).range(of:#"(?i)\b(?:order|invoice|item|qty|ref)\h*#?\h*[0-9]+\h+$"#,options:.regularExpression) != nil
                    if !order {continue}
                }
            }
            let pending = src.substring(with:NSRange(location:consumed,length:start-consumed))
            if let extra = foreignPrefix.firstMatch(in:pending,range:NSRange(pending.startIndex...,in:pending)) {
                let flag = (pending as NSString).substring(with:extra.range).trimmingCharacters(in:.letters.inverted).uppercased()
                if currencyCodes.contains(flag) || ["AU","CA","HK","NZ","SG","MX","NT","CN","RMB","R","S"].contains(flag) {continue}
            }
            // "C$5 to $10" and "CAD $5-$10": the first sign may count for both prices.
            if head == "$", tail == nil, let last = result.last, last.2 == .cad || last.2 == .aud,
               NSMaxRange(NSRange(last.1,in:text)) == consumed, joins(pending) {unlabeledEnd = end;continue}
            let explicit = tail.flatMap(code), lead = head.flatMap(code)
            if let a=lead,let b=explicit,a != b, !(head == "$" && (b == .cad || b == .aud)) {
                // A rejected suffix cannot reappear as the prefix of a quantity.
                consumed=end+NSMaxRange(post.range(at:3));continue
            }
            guard var currency = explicit ?? lead, var amount=decimal(src.substring(with:digits),currency) else {continue}
            var finish = end
            for i in 1...2 where post.range(at:i).location != NSNotFound {
                let scale = right.substring(with:post.range(at:i)).lowercased()
                guard let factor = multi[scale] else {continue}
                amount *= factor;finish = end+NSMaxRange(post.range(at:i))
            }
            if tail != nil { finish = end+NSMaxRange(post.range(at:3)) }
            let after = src.substring(from:finish)
            if nonPrice(before,src.substring(with:digits),after,suffixOnly:suffixOnly,cad:currency == .cad) {continue}
            if tail != nil {
                let more = after.trimmingCharacters(in:.whitespaces)
                let marker = more.prefix(while:{$0.isLetter})
                let next = more.dropFirst(marker.count).drop(while:{$0.isWhitespace}).first
                if currencyCodes.contains(marker.uppercased()), next?.isNumber != true, !(next.map({"$€£¥￥".contains($0)}) ?? false) {continue}
            }
            if after.range(of:#"(?i)^\h*(?:[%％]|kr\b|CDN\b|CR\b|DR\b)"#,options:.regularExpression) != nil {continue}
            if let word = tail ?? head, word.contains(where:{$0.isLetter}), !word.contains(where:{"$€£¥￥".contains($0)}), digits.length <= 3,
               post.range(at:1).location == NSNotFound, post.range(at:2).location == NSNotFound,
               src.substring(with:digits).allSatisfy({$0.isNumber}), has(tail == nil ? countAfter : itemsAfter,String(after.prefix(64))) {continue}
            if tail == nil && otherCurrencyAfterUnit(after,currency) {continue}
            let doubtful = head == "$" && tail == nil && otherDollar(before,after,raw as NSString,NSRange(location:start,length:finish-start),anywhere:anywhere)
            if tail == nil && after.range(of:#"^,?\h+[0-9]{3}(?![0-9%％])"#,options:.regularExpression) != nil {continue}
            if after.range(of:#"^(?:\h*\.\h*[0-9]|\h*,[0-9]|(?!(?i:ea|each|off)(?![\p{L}\p{N}_]))[\p{L}\p{N}_])|^\h*(?i:hundred|lakhs?|crores?)\b"#,options:.regularExpression) != nil {continue}
            // "$5ea USD - $6ea" is a range, and the code belongs to its first price. "$5, USD - $6" can be two things.
            var rangeEnd = false
            if let head, head.range(of:#"^[A-Za-z]{3}\h+[-−]\h+[$€£¥￥]$"#,options:.regularExpression) != nil, has(afterPrice,String(before.suffix(64))) {
                guard currency == .usd, !has(separatorEnd,before) else {unlabeledEnd=finish;continue}
                rangeEnd = true;start += head.utf16.count-1
            }
            let innerNegative = !rangeEnd && ((pre?.range(at:2).length ?? 0) > 0 || head?.contains("-") == true || head?.contains("−") == true)
            var negative = innerNegative
            // A terminal receipt sign is different from a separator or from
            // the signed start of the next item ("$12.00 −$2.00").
            if let credit = after.range(of:#"^(?:\h*−|-)(?=\h*(?:$|[);|\]]))"#,options:.regularExpression) {
                negative = true; finish += after[credit].utf16.count
            }
            let remainder = src.substring(from:finish)
            if let last = before.lastIndex(where:{!$0.isWhitespace}) {
                let ch = before[last], sign = before.utf16.distance(from:before.startIndex,to:last)
                let prior = before[..<last].trimmingCharacters(in:.whitespaces)
                let between = src.substring(with:NSRange(location:consumed,length:max(0,sign-consumed)))
                let priceRange = (consumed > 0 && between.trimmingCharacters(in:.whitespaces).isEmpty) || prior.last?.isNumber==true
                let separator = before.range(of:#"\S\h+-\h+$"#,options:.regularExpression) != nil
                let attached = last != before.startIndex && before[before.index(before:last)].isWhitespace && before.index(after:last) == before.endIndex
                if ch == "−" || (ch == "-" && (!priceRange || attached) && !separator) {
                    negative=true;start=sign
                }
                let leftSide = src.substring(to:start)
                if let open = leftSide.lastIndex(where:{!$0.isWhitespace}), leftSide[open] == "(",
                   let close = remainder.firstIndex(where:{!$0.isWhitespace}), remainder[close] == ")",
                   // "$73 (CAD 100)" is one price in two currencies, not a refund.
                   !(!negative && (unlabeledEnd >= consumed ? currency != .usd : result.last.map{$0.2 != currency && NSMaxRange(NSRange($0.1,in:text)) == consumed} == true) &&
                     src.substring(with:NSRange(location:max(consumed,unlabeledEnd),length:start-max(consumed,unlabeledEnd))).trimmingCharacters(in:.whitespaces) == "(") {
                    let prior = leftSide[..<open].trimmingCharacters(in:.whitespaces)
                    negative=true;start=leftSide.utf16.distance(from:leftSide.startIndex,to:open)
                    finish+=remainder[..<remainder.index(after:close)].utf16.count
                    // A code wrapped around a parenthesized value can mean a
                    // refund or a reference price. Do not guess its sign or unit.
                    let hint = prior.reversed().prefix(while:{$0.isLetter}).reversed()
                    if currencyCodes.contains(String(hint).uppercased()) {continue}
                    // A qualifier outside an accounting negative still applies.
                    if let extra = adjoiningCode(in:src,at:finish) {
                        guard let named = code(extra.code), named == currency ||
                              (head == "$" && tail == nil && (named == .cad || named == .aud)),
                              adjoiningCode(in:src,at:extra.end) == nil else {
                            consumed=extra.end; continue
                        }
                        currency=named;finish=extra.end
                    }
                }
            }
            if hasNotes && annotated(src,from:consumed,start:start,finish:finish) {consumed=finish;continue}
            // "(-$10) CAD" has found its currency by now.
            if doubtful && currency == .usd {unlabeledEnd=finish;continue}
            guard amount.isFinite,let span=Range(NSRange(location:start,length:finish-start),in:text) else {continue}
            result.append((negative ? -amount:amount,span,currency));consumed=finish
        }
        return result
    }
}

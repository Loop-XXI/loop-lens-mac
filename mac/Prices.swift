import Foundation
import Vision

// The delegate must reject a redirect *before* Foundation sends the next request.
final class NoQuoteRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum MarketFeed: String, CaseIterable {
    case mempool = "https://mempool.space/api/v1/prices"
    case coinbase = "https://api.coinbase.com/v2/exchange-rates?currency=BTC"
    case kraken = "https://api.kraken.com/0/public/Ticker?pair=XBTUSD,XBTEUR,XBTGBP,XBTCAD,XBTAUD,XBTJPY,XBTCHF"

    var request: URLRequest {
        var request = URLRequest(url: URL(string: rawValue)!, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.setValue("LoopLens/0.4", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 6
        return config
    }

    static let byteLimit = 63_999
    func accepts(_ response: URLResponse) -> Bool {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.absoluteString == rawValue, http.expectedContentLength <= Self.byteLimit else { return false }
        if let age = http.value(forHTTPHeaderField: "Age") {
            guard age.utf8.allSatisfy({ (48...57).contains($0) }), let seconds = Int(age), seconds < 300 else { return false }
        }
        return true
    }

    // Content-Length may be absent, misleading or smaller than the decoded body.
    func read(using session: URLSession) async -> Data? {
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request, delegate: NoQuoteRedirects())
            defer { bytes.task.cancel() }
            guard accepts(response) else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard !Task.isCancelled, data.count < Self.byteLimit else { return nil }
                data.append(byte)
            }
            return data
        } catch { return nil }
    }
}

enum Fiat: String, CaseIterable {
    case usd = "USD", eur = "EUR", gbp = "GBP", cad = "CAD", aud = "AUD", chf = "CHF", jpy = "JPY"
    var krakenPair: String {
        switch self {
        case .aud, .chf: return "XBT" + rawValue
        default: return "XXBTZ" + rawValue
        }
    }
}

struct Quote {
    let rates: [Fiat: Double]
    let received: Date
    init(rates: [Fiat:Double], received: Date) {
        self.rates = rates.filter { Self.sane($0.value) }; self.received = received
    }
    init(usd: Double, received: Date) { self.init(rates:[.usd:usd], received:received) }
    static func sane(_ n: Double) -> Bool { n.isFinite && (1_000...100_000_000).contains(n) }
    func valid(at now: Date = Date()) -> Bool {
        (0..<300).contains(now.timeIntervalSince(received)) && !rates.isEmpty
    }
    static func agreed(_ feeds: [Double?]) -> Double? {
        let q = feeds.compactMap { $0 }.filter(sane).sorted()
        guard q.count >= 2, zip(q, q.dropFirst()).contains(where: { $1 <= $0 * 1.02 }) else { return nil }
        return q.count == 2 ? (q[0] + q[1]) / 2 : PriceMath.median(q)
    }
    // Markets are named explicitly. Never substitute USD for an unsupported
    // currency or let two different markets count as an agreeing pair.
    static func decode(_ data: Data?, from feed: MarketFeed, now: Date) -> [Fiat:Double] {
        guard let data, let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {return [:]}
        var values: [Fiat:Double] = [:]
        switch feed {
        case .mempool:
            guard let stamp = json["time"] as? Double, (-60..<300).contains(now.timeIntervalSince1970 - stamp) else {return [:]}
            for code in Fiat.allCases { values[code] = json[code.rawValue] as? Double }
        case .coinbase:
            guard let body = json["data"] as? [String:Any], body["currency"] as? String == "BTC",
                  let rates = body["rates"] as? [String:Any] else {return [:]}
            for code in Fiat.allCases { values[code] = (rates[code.rawValue] as? String).flatMap(Double.init) }
        case .kraken:
            guard let errors = json["error"] as? [Any], errors.isEmpty,
                  let result = json["result"] as? [String:Any] else {return [:]}
            for code in Fiat.allCases {
                guard let market = result[code.krakenPair] as? [String:Any], let pair = market["c"] as? [String],
                      let last = pair.first else {continue}
                values[code] = Double(last)
            }
        }
        return values.filter { sane($0.value) }
    }
    static func combined(_ feeds: [MarketFeed:Data], now: Date) -> Quote? {
        let books = MarketFeed.allCases.map { decode(feeds[$0], from:$0, now:now) }
        var rates: [Fiat:Double] = [:]
        for code in Fiat.allCases { rates[code] = agreed(books.map { $0[code] }) }
        return rates.isEmpty ? nil : Quote(rates:rates,received:now)
    }
    static func fetch() async -> Quote? {
        let session = URLSession(configuration: MarketFeed.configuration())
        defer { session.invalidateAndCancel() }
        async let m = MarketFeed.mempool.read(using: session)
        async let c = MarketFeed.coinbase.read(using: session)
        async let k = MarketFeed.kraken.read(using: session)
        let (a,b,d) = await (m,c,k)
        let responses: [MarketFeed: Data?] = [.mempool:a, .coinbase:b, .kraken:d]
        return combined(responses.compactMapValues { $0 },now:Date())
    }
}

struct Price: Equatable {
    let amount: Double
    let rect: CGRect // display-local points, lower left origin
    var currency: Fiat = .usd
    // Only digit positions, not the OCR string. Used to exclude currency letters from sizing.
    var numericRuns:[Bool]? = nil
    var dollarRuns:[Bool]? = nil
    // Convert the round-trip decimal spellings, not a binary division near
    // a half sat. For example, 0.03 at 48,000 is 62.5, not 62.49999999999999.
    // Round the magnitude once; the sign is applied separately for refunds.
    private static let decimalLocale = Locale(identifier: "en_US_POSIX")
    private static func roundedSats(_ amount: Double, rate: Double) -> Int64? {
        guard amount.isFinite, amount >= 0, amount < Double(Int64.max), Quote.sane(rate) else {return nil}
        // Even at the minimum accepted rate, this is less than half a sat.
        if amount < 0.000005 {return 0}
        guard let value = Decimal(string: String(amount), locale: decimalLocale),
              let market = Decimal(string: String(rate), locale: decimalLocale) else {return nil}
        var sats = value * 100_000_000 / market
        var whole = Decimal()
        NSDecimalRound(&whole, &sats, 0, .plain)
        guard whole >= 0, whole < Decimal(Int64.max) else {return nil}
        return NSDecimalNumber(decimal: whole).int64Value
    }
    func label(_ quote: Quote) -> String? {
        guard quote.valid(),let rate = quote.rates[currency],amount.isFinite else {return nil}
        guard let n = Self.roundedSats(abs(amount), rate: rate) else {return nil}
        let value = n == 0 && amount != 0 ? "<1 sat" : n == 1 ? "1 sat" : LensCore.satsFull(n)
        return "≈ " + (amount < 0 ? "−" : "") + value
    }
}

struct Scan: Equatable {
    var prices: [Price] = []
    var lines: [CGRect] = []
    /// Amounts that were recognized and not shown: crossed out, or not read with confidence.
    var withheld: [CGRect] = []
    /// On every line that has an amount: each run of words beside or between
    /// the amounts, boxed separately. A label may cover none of them.
    var text: [CGRect] = []
    /// Live scans require a fresh pixel measurement for every placement.
    var requiresClearance = false
    var air: [Air] = []
}
struct Air: Equatable {
    var rect: CGRect
    /// Absolute display coordinates of each verified outer edge.
    var below: CGFloat
    var above: CGFloat
    var maskBounds: CGRect
    var right: CGFloat
    var digitHeight: CGFloat? = nil
    var exactHeight: CGFloat? = nil
    static let gap:CGFloat = 2
    /// Check the label column, not unrelated animation beyond its edges.
    static let halfWidth: CGFloat = 64
    /// How far above and below a price the space beside it is checked,
    /// which is also how far a mask reaches past the price.
    static func pad(_ height:CGFloat) -> CGFloat {max(2,ceil((22-height)/2))}
}

enum Reader {
    // Vision sometimes adds or removes a space beside a dash, turning a range
    // into a refund or vice versa. Geometry may veto a sign, never supply one.
    private static let moneyDash = try! NSRegularExpression(pattern:#"(?i)[0-9]\h*([-−–—])\h*([$€£¥￥]|(?:US|CA|AU|JP|[AC])\h?[$¥￥]|USD|CAD|AUD|EUR|GBP|JPY|CHF)"#)
    private struct Part {
        let price: Price
        let hasDash: Bool
        let spacingOK: Bool
        var endsLine = false
        /// Recognized, but not safe to show. It still occupies its place on the line.
        var withheld = false
    }
    // "$549" at the end of one line and "million" at the start of the next is
    // one amount. A label for 549 dollars would be wrong by six digits.
    private static let wrappedScale = try! NSRegularExpression(pattern:#"^\h*(?:(?i:thousand|million|billion|trillion|bn)|[mMtT]n)\b"#)
    private static let footnotes = Set("*†‡§°¹²³⁴⁵⁶⁷⁸⁹⁰\"”’'™®")
    private static func agreesWithSpacing(_ text: VNRecognizedText, dash: Range<String.Index>, negative: Bool) -> Bool {
        let s = text.string
        guard let left = s[..<dash.lowerBound].lastIndex(where:{!$0.isWhitespace}),
              let right = s[dash.upperBound...].firstIndex(where:{!$0.isWhitespace}),
              let prev = try? text.boundingBox(for:left..<s.index(after:left))?.boundingBox,
              let mark = try? text.boundingBox(for:dash)?.boundingBox,
              let next = try? text.boundingBox(for:right..<s.index(after:right))?.boundingBox,
              prev.width>0,mark.width>0,next.width>0 else {return false}
        let before = mark.minX-prev.maxX, after = next.minX-mark.maxX
        guard before >= 0, after >= 0 else {return false}
        let unit = max(prev.width,next.width)
        // A minus attached to the second amount has significantly more space
        // on its left. A symmetric dash separates two prices. Abstain between.
        return negative ? before-after > 0.28*unit && after < 0.48*unit : abs(before-after) <= 0.18*unit
    }
    static func recognize(_ input:VNImageRequestHandler, size:CGSize, grid:PixelGrid? = nil) throws -> Scan {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.recognitionLanguages = ["en-US"]
        r.minimumTextHeight = Float(max(0.002,6/size.height))
        try input.perform([r])
        func points(_ b:CGRect) -> CGRect { b.applying(CGAffineTransform(scaleX:size.width,y:size.height)) }
        var scan = Scan(requiresClearance:grid != nil)
        var joined:[(line:CGRect, parts:[Part], pending:Set<Int>)] = []
        var ambiguousYen:[(line:CGRect, digits:String)] = []
        var checkDollar = [(box:CGRect, value:Double)]()
        // Boxes of amounts that were withheld. Recognition can split one
        // printed price into two amounts with the same box; when one of them
        // is withheld the other must not be shown in its place.
        func covers(_ a:CGRect,_ b:CGRect) -> Bool {
            let o = a.intersection(b)
            return !o.isNull && o.width*o.height > 0.3*min(a.width*a.height,b.width*b.height)
        }
        func add(_ price:Price) {
            let box=price.rect
            guard box.width>3, box.height>4, !scan.withheld.contains(where:{covers($0,box)}),
                  !scan.prices.contains(where:{$0.rect.contains(CGPoint(x:box.midX,y:box.midY))}) else {return}
            scan.prices.append(price)
            if let space = grid?.air(around:box,size:size,numericRuns:price.numericRuns,dollarRuns:price.dollarRuns) {scan.air.append(space)}
        }
        func boxes(_ observation:VNRecognizedTextObservation, fast:Bool = false, map:(CGRect)->CGRect) -> [Part] {
            guard let t = observation.topCandidates(1).first,t.confidence>=0.35 else {return []}
            let s = t.string, amounts = matches(s)
            guard !amounts.isEmpty else {return []}
            // The currency marker belongs to the amount on the right, whether
            // the parser included the dash in its span or treated it as a separator.
            let separators = moneyDash.matches(in:s,range:NSRange(s.startIndex...,in:s))
            return amounts.compactMap { value,range,currency in
                let box:CGRect
                if let part = try? t.boundingBox(for:range) {box = map(part.boundingBox)}
                else if s[range] == s {box = map(observation.boundingBox)} else {return nil}
                var value = value
                // Vision strings can be bridged. Measure the tail in UTF-16, as the parser does.
                let whole = s as NSString, stop = NSMaxRange(NSRange(range,in:s))
                let tail = stop <= whole.length ? whole.substring(from:stop) : ""
                let ends = tail.allSatisfy{$0.isWhitespace}
                if !fast {
                    let marks = tail.prefix(while:{footnotes.contains($0)}).count
                    switch printed(s[range],currency,box,attached:marks,in:grid,size:size) {
                    case .plain:
                        // Vision can assign confidence 1.0 to S12.50 or §125
                        // as dollars. A lone dollar sign needs independent ink
                        // evidence; do not change the digits on the fast pass.
                        if grid != nil, s[range].first == "$", !s[range].contains(where:{$0.isLetter}) {
                            checkDollar.append((box,value))
                        }
                    case .cents(let exact): value = exact
                    case .withheld:
                        return Part(price:Price(amount:value,rect:box,currency:currency),hasDash:false,spacingOK:false,endsLine:ends,withheld:true)
                    }
                }
                var price = Price(amount:value,rect:box,currency:currency)
                if currency == .usd {
                    price.dollarRuns = s[range].filter{!$0.isWhitespace}.map{$0.isNumber}
                }
                if s[range].contains(where:{$0.isLetter}) {
                    price.numericRuns = s[range].filter{!$0.isWhitespace}.map{$0.isNumber}
                }
                let span = NSRange(range,in:s)
                // In "12,50− EUR" the digit and the suffix are in the SAME
                // amount. Only check separators whose left digit is outside it.
                let dash = separators.first {
                    $0.range.location < span.location && NSLocationInRange($0.range(at:2).location,span)
                }
                guard let dash else {return Part(price:price,hasDash:false,spacingOK:false,endsLine:ends)}
                let ok = fast && (Range(dash.range(at:1),in:s).map {
                    agreesWithSpacing(t,dash:$0,negative:value < 0)
                } ?? false)
                return Part(price:price,hasDash:true,spacingOK:ok,endsLine:ends)
            }
        }
        // The words on a line that are not part of an amount.
        // Nil when a word cannot be located: then nothing on the line is shown.
        func pieces(_ o:VNRecognizedTextObservation) -> [CGRect]? {
            guard let t = o.topCandidates(1).first else {return nil}
            let s = t.string
            var out:[CGRect] = [], at = s.startIndex, located = true
            // Word by word: a box for several words also spans a word that
            // is joined to the amount, such as the "/mo." in "$9/mo. for 12 mo.".
            func take(_ range:Range<String.Index>) {
                var a = range.lowerBound
                while a < range.upperBound {
                    while a < range.upperBound, s[a].isWhitespace {a = s.index(after:a)}
                    var b = a
                    while b < range.upperBound, !s[b].isWhitespace {b = s.index(after:b)}
                    guard a < b else {break}
                    // A dash or a slash on its own is not a word.
                    if s[a..<b].contains(where:{$0.isLetter || $0.isNumber}) {
                        if let box = try? t.boundingBox(for:a..<b) {out.append(points(box.boundingBox))} else {located = false}
                    }
                    a = b
                }
            }
            for (_,range,_) in matches(s).sorted(by:{$0.1.lowerBound < $1.1.lowerBound}) {
                if at < range.lowerBound {take(at..<range.lowerBound)}
                at = max(at,range.upperBound)
            }
            if at < s.endIndex {take(at..<s.endIndex)}
            return located ? out : nil
        }
        let starts:[CGRect] = (r.results ?? []).compactMap { o in
            guard let s = o.topCandidates(1).first?.string,
                  wrappedScale.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) != nil else {return nil}
            return points(o.boundingBox)
        }
        for o in r.results ?? [] {
            let line = points(o.boundingBox)
            scan.lines.append(line)
            var parts = boxes(o,map:points)
            if !parts.isEmpty {
                if let words = pieces(o) {scan.text += words} else {for i in parts.indices {parts[i].withheld = true}}
            }
            // The next line of the same block: just below, similar height,
            // starting at or left of this amount.
            if let last = parts.last, last.endsLine, starts.contains(where: { next in
                next.maxY <= line.minY + 0.35*line.height && line.minY - next.maxY <= 1.3*line.height &&
                next.height >= 0.6*line.height && next.height <= 1.6*line.height &&
                next.minX < last.price.rect.minX && next.maxX > line.minX
            }) { scan.withheld.append(parts.removeLast().price.rect) }
            // In some fonts English Vision sees a yen glyph as a middle dot.
            // Never interpret a dot as money: require a second explicit yen
            // reading with the identical digit sequence at the same position.
            if parts.isEmpty, let raw = o.topCandidates(1).first?.string,
               raw.range(of:#"^·\h?[0-9]{1,3}(?:,[0-9]{3})+$"#,options:.regularExpression) != nil {
                ambiguousYen.append((line,raw.filter{$0.isNumber}))
            }
            // Accurate Vision gives word-level boxes. A single OCR word such as
            // "$5-$100" can return the exact same box for both prices.
            var pending = Set(parts.indices.filter {parts[$0].hasDash})
            for i in parts.indices.dropFirst() where parts[i-1].price.rect.maxX > parts[i].price.rect.minX+1 {
                pending.insert(i-1);pending.insert(i)
            }
            for part in parts where part.withheld {
                scan.withheld.append(part.price.rect)
                scan.prices.removeAll {covers(part.price.rect,$0.rect)}
                scan.air.removeAll {covers(part.price.rect,$0.rect)}
            }
            // A failed auxiliary read must not cost an unrelated, clear price.
            for i in parts.indices where !pending.contains(i) && !parts[i].withheld {add(parts[i].price)}
            // Amounts that share a box with a withheld one are dropped with it.
            if !pending.isEmpty, !pending.contains(where:{parts[$0].withheld}) {joined.append((line,parts,pending))}
            else {for i in pending where !parts[i].withheld {scan.withheld.append(parts[i].price.rect)}}
        }
        if !ambiguousYen.isEmpty {
            let local = VNRecognizeTextRequest()
            local.recognitionLevel = .accurate;local.usesLanguageCorrection = false;local.recognitionLanguages = ["ja-JP","en-US"]
            local.minimumTextHeight = r.minimumTextHeight
            if (try? input.perform([local])) != nil {
                for o in local.results ?? [] {
                    guard let t=o.topCandidates(1).first, t.confidence >= 0.5,
                          t.string.range(of:#"^[¥￥]\h?[0-9]{1,3}(?:,[0-9]{3})+$"#,options:.regularExpression) != nil else {continue}
                    let b = points(o.boundingBox)
                    guard ambiguousYen.contains(where: { candidate in
                        let overlap = candidate.line.intersection(b)
                        return !overlap.isNull && overlap.width * overlap.height > 0.7 * max(b.width*b.height,candidate.line.width*candidate.line.height)
                            && candidate.digits == t.string.filter{$0.isNumber}
                    }) else {continue}
                    for p in boxes(o,map:points) where p.price.currency == .jpy && !p.withheld {add(p.price)}
                }
            }
        }
        if !checkDollar.isEmpty {
            let signs = VNRecognizeTextRequest()
            signs.recognitionLevel = .fast; signs.usesLanguageCorrection = false; signs.recognitionLanguages = ["en-US"]
            var marks = [(box:CGRect, integer:Double?)]()
            if (try? input.perform([signs])) != nil {
                for o in signs.results ?? [] {
                    guard let t = o.topCandidates(1).first else {continue}
                    let s = t.string
                    for i in s.indices where s[i] == "$" {
                        guard let b = try? t.boundingBox(for:i..<s.index(after:i)) else {continue}
                        let digits = s[s.index(after:i)...]
                        let integer = i == s.startIndex && digits.allSatisfy({$0.isASCII && $0.isNumber}) ? Double(digits) : nil
                        marks.append((points(b.boundingBox),integer))
                    }
                }
            }
            for (box,value) in checkDollar where !marks.contains(where: { mark in
                let b = mark.box
                return b.midX >= box.minX-2 && b.midX <= box.minX + min(box.width*0.46,box.height*1.1) &&
                    b.midY >= box.minY-1 && b.midY <= box.maxY+1 &&
                    (mark.integer == nil || mark.integer == abs(value))
            }) {
                scan.withheld.append(box)
                scan.prices.removeAll {covers(box,$0.rect)}
                scan.air.removeAll {covers(box,$0.rect)}
            }
        }
        guard !joined.isEmpty else {return scan}
        // An amount that the second pass does not confirm is not shown, and
        // still occupies its place.
        func settled() -> Scan {
            for group in joined { for i in group.pending {
                let box = group.parts[i].price.rect
                if !scan.prices.contains(where:{covers(box,$0.rect)}) {scan.withheld.append(box)}
            } }
            return scan
        }
        // One optional character-level pass over just the affected region. The
        // accurate pass owns the values. Never assign one price to a whole range.
        let screen = CGRect(origin:.zero,size:size)
        let area = joined.reduce(CGRect.null){$0.union($1.line)}.insetBy(dx:-14,dy:-12).intersection(screen)
        guard !area.isEmpty else {return settled()}
        let fast = VNRecognizeTextRequest()
        fast.recognitionLevel = .fast;fast.usesLanguageCorrection = false;fast.recognitionLanguages = ["en-US"]
        fast.regionOfInterest = area.applying(CGAffineTransform(scaleX:1/size.width,y:1/size.height))
        do {try input.perform([fast])} catch {return settled()}
        let transform = CGAffineTransform(a:area.width,b:0,c:0,d:area.height,tx:area.minX,ty:area.minY)
        let candidates = (fast.results ?? []).flatMap { o in boxes(o,fast:true){$0.applying(transform)} }
        for group in joined {
            let bounds = group.line.insetBy(dx:-2,dy:-2)
            let found = candidates.filter {part in
                let box = part.price.rect
                return bounds.contains(CGPoint(x:box.midX,y:box.midY))
            }.sorted{$0.price.rect.minX < $1.price.rect.minX}
            guard found.count == group.parts.count,
                  zip(found,found.dropFirst()).allSatisfy({$0.price.rect.maxX <= $1.price.rect.minX}),
                  zip(group.parts,found).allSatisfy({abs($0.price.amount) == abs($1.price.amount) && $0.price.currency == $1.price.currency}) else {continue}
            for i in group.parts.indices where group.pending.contains(i) {
                let accurate = group.parts[i], detail = found[i]
                guard accurate.price.amount == detail.price.amount else {continue}
                if accurate.hasDash || detail.hasDash {
                    // The fast observation must itself contain the digit, dash and
                    // marker for THIS amount. Never borrow spacing from a neighbor.
                    guard accurate.hasDash && detail.hasDash && detail.spacingOK else {continue}
                }
                add(detail.price)
            }
        }
        return settled()
    }
}

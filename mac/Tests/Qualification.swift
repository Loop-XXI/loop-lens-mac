import AppKit
import Vision
import Foundation

// Synthetic data only. Every subset of providers, for every market, with
// the other markets intentionally absent. Exercise the real JSON decoders.
func checkQuorums() throws {
  let now = Date()
  func bytes(_ o: Any) throws -> Data { try JSONSerialization.data(withJSONObject: o) }
  var passed = 0
  for (index, unit) in Fiat.allCases.enumerated() {
    let n = (index + 1) * 10_000
    let k = unit.rawValue
    let data: [MarketFeed: Data] = [
      .mempool: try bytes(["time": now.timeIntervalSince1970, k: Double(n)]),
      .coinbase: try bytes(["data": ["currency": "BTC", "rates": [k: String(n + 10)]]]),
      .kraken: try bytes(["error": [], "result": [unit.krakenPair: ["c": [String(n + 20), "1"]]]]),
    ]
    let providers: [MarketFeed] = [.mempool, .coinbase, .kraken]
    for mask in 0..<8 {
      var some: [MarketFeed: Data] = [:]
      var expected = [Double]()
      for i in providers.indices where (mask & (1 << i)) != 0 {
        some[providers[i]] = data[providers[i]]
        expected.append(Double(n + 10 * i))
      }
      let q = Quote.combined(some, now: now)
      if expected.count < 2 {
        check(q == nil, "no lone quote")
      } else {
        check(
          q?.rates == [unit: expected.reduce(0, +) / Double(expected.count)],
          "market isolation and correct quorum")
      }
      passed += 1
    }
    for offset in [-301.0, -300, -299, 0, 59, 60, 61] {
      let wire = try bytes(["time": now.timeIntervalSince1970 + offset, k: Double(n)])
      let result = Quote.decode(wire, from: .mempool, now: now)
      check(result.isEmpty == (offset <= -300 || offset > 60), "source-time boundary")
    }
  }
  for provider in MarketFeed.allCases {
    for invalid in [
      "", "null", "[]", "{", "{}", "{\"error\":[\"offline\"]}", "{\"USD\":true}",
      "{\"data\":{\"currency\":\"BTC\",\"rates\":{\"USD\":\"NaN\"}}}",
    ] {
      check(
        Quote.decode(Data(invalid.utf8), from: provider, now: now).isEmpty,
        "unusable provider response")
    }
  }
  check(
    Quote.agreed([50000, 51000, nil]) == 50500 && Quote.agreed([50000, 51000.01, nil]) == nil,
    "quorum boundary")
  let q = Quote(usd: 50000, received: now)
  check(
    !q.valid(at: now.addingTimeInterval(-1)) && q.valid(at: now.addingTimeInterval(299.9))
      && !q.valid(at: now.addingTimeInterval(300)), "local age boundaries")
  print(
    "PASS: \(passed) provider subsets, 49 source timestamps, 24 malformed feeds, agreement and expiry boundaries"
  )
}

func checkGeneratedReceipts() {
  var seed: UInt64 = 20_261_212
  func choose<T>(_ a: [T]) -> T {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return a[Int(seed >> 32) % a.count]
  }
  let atoms = [
    " ", "  ", " | ", "/", " - ", " ", "−", "+", "(", ")", "[", "]", ";", ",", ".", "%", "'", "’",
    ":", "€", "$", "¥", "£", "￥", "USD", "CAD", "NZD", "MXN", "CNY", "USD$", "JPY", "CHF",
    "order #", "000", "2", "0.01", "20", "10,000", ".99", "5k", "123.45", "1099,99", "00000000",
    "\u{0301}", "\u{200C}", "\u{2009}", "\u{3000}", "\u{00A0}", "\u{202F}", "é", "税", "𐐀", "中文",
    "\t", "\n", "\r\n", "(sale)", "(CAD)", "(tax) (NZD)", "(100)", "(-$10)", "$10–20 MXN", "$10",
    "C$20", "−$5", "$2.00−",
  ]
  var labels = 0
  var valid = 0
  var errors = 0
  for _ in 0..<12000 {
    let s = (0..<choose([3, 6, 11, 16, 19])).map { _ in choose(atoms) }.joined()
    let a = Reader.matches(s)
    var end = s.startIndex
    for (n, r, _) in a {
      precondition(
        n.isFinite && n != 0 && end <= r.lowerBound && r.lowerBound < r.upperBound
          && r.upperBound <= s.endIndex && s[r].contains(where: { $0.isNumber }))
      end = r.upperBound
      labels += 1
    }
  }
  print(
    "PASS: 12000 deterministic mixed Unicode strings; \(labels) labels with ordered, in-bounds, nonoverlapping spans, seed 20261212"
  )
  let currency: [(String, Fiat)] = [
    ("$", .usd), ("US$", .usd), ("CAD ", .cad), ("C$", .cad), ("A$", .aud), ("CHF ", .chf),
    ("€", .eur), ("£", .gbp), ("¥", .jpy),
  ]
  for (prefix, unit) in currency {
    for i in 1...100 {
      let n = i * 109
      for style in [0, 1, 2, 3, 4] {
        let base = prefix + String(n)
        let amount = [base, "-" + base, "(" + base + ")", base + "−", "−" + base][style]
        let text = "Café 𐐀: " + amount
        let p = Reader.matches(text)
        if p.count == 1 && p[0].2 == unit && p[0].0 == Double(style == 0 ? n : -n)
          && String(text[p[0].1]) == amount
        {
          valid += 1
        } else {
          if errors < 5 { print("Mismatch", text, p.map { $0.0 }) }
          errors += 1
        }
      }
    }
  }
  check(errors == 0 && valid == 4500, "expected sign, value, currency, span")
  check(Reader.matches(String(repeating: "1", count: 8192) + " USD").isEmpty, "oversized input")
  print("PASS: expected currency, sign, value and span: \(valid)/4500; errors \(errors)")
}

// Positive controls keep independently marked prices; mixed ranges must not
// assign different currency units based on which thousands separator was used.
func checkGroupedRanges() {
  let marks = [" ", "\u{202F}", "\u{00A0}", "\u{2009}", "\u{2007}", ".", ",", "'", "’"]
  var total = 0
  for mark in marks {
    for dash in ["-", "–", " − ", " to ", "\u{2014}"] {
      for tag in ["CAD", "NZD", "MXN", "AUD", "CNY", "HKD", "CHF", "USDC"] {
        for form in [
          "$10" + dash + "1" + mark + "200 " + tag,
          "$1" + mark + "200" + dash + "2" + mark + "200,00 (" + tag + ")",
          "$1" + mark + "200" + dash + "$2" + mark + "200.50 [" + tag + "]",
        ] {
          check(Reader.matches(form).isEmpty, "ambiguous grouped range: \(form)")
          total += 1
        }
      }
    }
  }
  for s in [
    "$10–20k CAD", "$10–20 million MXN", "$10–20 (tax) (CAD)", "€10–1\u{202F}200 CHF",
    "$10–$20 (tax) (MXN)",
  ] {
    check(Reader.matches(s).isEmpty, "qualified and scaled range: \(s)")
  }
  for code in ["CAD", "MXN", "AUD", "NZD"] {
    for separator in ["; ", ", ", " | ", " / "] {
      let range = "$1\u{00A0}200–1\u{202F}300 " + code + separator, next = range + "US$4.50"
      let p = Reader.matches(next)
      check(
        p.count == 1 && p[0].0 == 4.5 && p[0].2 == .usd && String(next[p[0].1]) == "US$4.50",
        "discarded range cannot qualify the next amount: \(next)")
      check(Reader.matches(range + "$4.50").isEmpty, "a plain dollar sign beside \(code): \(range)")
    }
  }
  check(Reader.matches("$10–$20").map { $0.0 } == [10, 20], "independent marks")
  print("PASS: \(total) grouped ranges, scaled values, annotations and unrelated prices")
}

// Rejecting a range must not relabel or discard the following price.
func checkRangeOwnership() {

  var total = 0
  for unit in ["MXN", "CAD", "AUD", "EUR", "USDC", "CNY"] {
    for value in ["1200", "1 200", "1\u{202F}200", "1,200.50"] {
      for space in ["", " ", "\u{00A0}", "\u{202F}"] {
        for suffix in [unit, "(" + unit + ")", "[" + unit + "]"] {
          for sep in [" ", "  ", "; ", ", ", " | ", " / ", "\t"] {
            for second in ["$4.50", "US$4.50", "USD 4.50", "£4.50", "C$4.50", "4.50 USD", "-$4.50"]
            {
              let input = "$10–" + value + space + suffix + sep + second
              let current = Reader.matches(input)
              let want = Reader.matches(second)
              total += 1
              // USDC counts US dollars. Beside any other unit, a plain "$" gets no label.
              if unit != "USDC" && (second == "$4.50" || second == "-$4.50") {
                check(current.isEmpty, "plain dollar sign after another currency: \(input)")
                continue
              }
              check(
                current.count == 1 && want.count == 1 && current[0].0 == want[0].0
                  && current[0].2 == want[0].2 && String(input[current[0].1]) == second,
                "isolated following label: \(input)")
            }
          }
        }
      }
    }
  }
  for text in ["$10–1200 CAD$4.50", "$10–1200, CAD $4.50"] {
    let hit = Reader.matches(text)
    check(hit.count == 1 && hit[0].0 == 4.5 && hit[0].2 == .cad, "fresh explicit prefix")
  }
  // The later price never gets the range's currency.
  check(Reader.matches("$10–$20 (tax) (CAD) $4.50").isEmpty, "range note cannot steal a later price")
  check(
    Reader.matches("$10–$20 (tax) (USD) $4.50").map { $0.0 }.last == 4.5,
    "a US range note leaves the later price")
  print("PASS: \(total) following prices keep their own amount, currency, sign and original span")
}

// Integer reference for cent amounts, independent of the label's decimal path.
func checkSatoshiRounding() {
  var count = 0
  for rate in [16_000, 32_000, 48_000, 64_000, 80_000, 96_000, 160_000] {
    let q = Quote(usd: Double(rate), received: Date())
    for cents in 1...10_000 {
      let numerator = cents * 1_000_000
      guard numerator % rate * 2 == rate else {continue}
      let exact = Int64(numerator / rate + 1)
      for sign in [-1, 1] {
        let p = Price(amount: Double(cents * sign) / 100, rect: .zero)
        let expected = "≈ " + (sign < 0 ? "−" : "") + LensCore.satsFull(exact)
        check(p.label(q) == expected, "half sat: \(cents) cents at \(rate), sign \(sign)")
        count += 1
      }
    }
  }
  check(count == 37_500, "all signed midpoints exercised")
  let rate = 48_000.0
  for (r, expected) in [(rate.nextDown,"≈ 63 sats"), (rate,"≈ 63 sats"), (rate.nextUp,"≈ 62 sats")] {
    let quote = Quote(usd: r, received: Date())
    check(Price(amount: 0.03, rect: .zero).label(quote) == expected, "no half-sat tolerance band")
  }
  let q = Quote(usd: 1_000, received: Date())
  check(Price(amount: 0.000005, rect: .zero).label(q) == "≈ 1 sat", "half a sat rounds up")
  check(Price(amount: 0.000005.nextDown, rect: .zero).label(q) == "≈ <1 sat", "below half")
  check(Price(amount: -0.000001, rect: .zero).label(q) == "≈ −<1 sat", "small refund")
  check(Price(amount: 0, rect: .zero).label(q) == "≈ 0 sats", "zero")
  for v in [Double.infinity, -Double.infinity, .nan, .greatestFiniteMagnitude, 1e15] {
    check(Price(amount: v, rect: .zero).label(q) == nil, "no non-finite or overflowing labels")
  }
  print("PASS: \(count) signed exact half-sat labels, adjacent rates, sub-sat and overflow controls")
}

// Full generated desktop at 2x. A misread space can reverse a sign. Prefer
// leaving the second amount unlabelled to attaching the opposite sign.
@MainActor func checkSmallMoney() throws {
    let size = CGSize(width:1728,height:1117)
    let cases:[(String,[Double],Bool)] = [
        ("$10 - $20",[10,20],true), ("$12.00 -$2.00",[12,-2],true),
        ("$12.00 −$2.00",[12,-2],true), ("$21.99 – $29.99",[21.99,29.99],true),
        ("$10-$20",[10,20],false), ("$10–$20",[10,20],false),
        ("-$2.00",[-2],false), ("−$2.00",[-2],false), ("($3.25)",[-3.25],false),
        ("Refund -$2.00",[-2],false), ("$12.50",[12.5],false)
    ]
    var shown = 0, possible = 0, ranges = 0
    for (text, expected, canAbstain) in cases {
        for pointSize:CGFloat in [11,14,16,22] {
            let parts = try autoreleasepool { () throws -> [Price] in
                let sample = pixelBuffer(canvas(size) {
                    NSColor.white.setFill();CGRect(origin:.zero,size:size).fill()
                    centered(text,.systemFont(ofSize:pointSize,weight:.medium),NSColor(white:0.07,alpha:1),size.width/2,size.height/2-10)
                })
                let result = try Reader.recognize(VNImageRequestHandler(cvPixelBuffer:sample,options:[:]),size:size)
                return result.prices.sorted{$0.rect.midX < $1.rect.midX}
            }
            let observed = parts.map{$0.amount}
            let ok = observed == expected || (canAbstain && observed == Array(expected.prefix(1)))
            check(ok && parts.allSatisfy{$0.currency == .usd},"amount and sign for \(text) at \(pointSize) pt: \(observed)")
            check(zip(parts,parts.dropFirst()).allSatisfy{$0.rect.maxX <= $1.rect.minX},"separate anchors")
            if canAbstain && expected[1] > 0 && parts.count == 2 {ranges += 1}
            possible += expected.count; shown += parts.count
        }
    }
    check(ranges >= 5,"clear spaced ranges still show both prices")
    print("PASS: 44 small-print Vision frames, \(shown)/\(possible) correct, \(possible-shown) withheld, no wrong sign or currency")
}

// One disputed sign must not flip a value or suppress its clear neighbors.
@MainActor func checkPricesInLine() throws {
    let cases:[(String,Fiat,[Double],[Double])] = [
        ("$10 - $20   $30",.usd,[10,20,30],[10,30]),
        ("$12.00 -$2.00 $10.00",.usd,[12,-2,10],[12,10]),
        ("$12.00 −$2.00 $10.00",.usd,[12,-2,10],[12,10]),
        ("€12.00 -€2.00 €10.00",.eur,[12,-2,10],[12,10]),
        ("$9.99  $12.00 -$2.00",.usd,[9.99,12,-2],[9.99,12]),
        ("$100 - $20 - $80",.usd,[100,20,80],[100,20,80])
    ]
    let size=CGSize(width:960,height:240)
    var total=0
    for (line,unit,complete,partial) in cases {
        for pt:CGFloat in [11,16,22] {
            let image = canvas(size) {
                NSColor.white.setFill();CGRect(origin:.zero,size:size).fill()
                NSAttributedString(string:line,attributes:[.font:NSFont.systemFont(ofSize:pt,weight:.medium),
                    .foregroundColor:NSColor.black]).draw(at:CGPoint(x:350,y:100))
            }
            let scan=try Reader.recognize(VNImageRequestHandler(cgImage:image,options:[:]),size:size)
            let parts=scan.prices.sorted{$0.rect.midX < $1.rect.midX}, values=parts.map{$0.amount}
            check((values == complete || values == partial) && parts.allSatisfy{$0.currency == unit},
                  "signed multi-price row at \(pt) pt: \(line), observed \(values)")
            check(zip(parts,parts.dropFirst()).allSatisfy{$0.rect.maxX <= $1.rect.minX},"no joined anchors")
            total += parts.count
        }
    }
    print("PASS: 18 three-price rows, \(total)/54 correct, no wrong signs or currencies; clear neighbors retained")
}

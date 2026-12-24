import AppKit
import Vision

func checkMarkets() throws {
    let now = Date()
    // Cash-register credits and typographical minus signs are not positive prices.
    for (s,expected) in [("$2.00−",-2.0),("12,50− EUR",-12.5),("($10)",-10.0),("$8.25-",-8.25)] {
        let hit = Reader.matches(s)
        check(hit.count == 1 && hit[0].0 == expected && String(s[hit[0].1]) == s,"trailing credit and original span: \(s)")
    }
    for sign in ["-","−"] {
        for tag in ["USD","CAD","AUD"] {
            let discount = "(\(sign)$10) \(tag)", a = Reader.matches(discount)
            check(a.count == 1 && a[0].0 == -10 && a[0].2.rawValue == tag && String(discount[a[0].1]) == discount,"inner credit qualifier: \(discount)")
        }
        let receipt = "$12.00 \(sign)$2.00", b = Reader.matches(receipt)
        check(b.map{$0.0} == [12,-2] && String(receipt[b[1].1]) == "\(sign)$2.00","separate discount: \(receipt)")
    }
    for ordinary in ["$12.00-$2.00", "$12.00 – $2.00", "$12.00 - $2.00"] {
        check(Reader.matches(ordinary).map{$0.0} == [12,2],"range stays positive: \(ordinary)")
    }
    let currenciesToSkip = ["CAD","AUD","MXN","NZD","HKD","CNY","EUR","BTC","USDC"]
    for tag in currenciesToSkip {
        for n in ["(tax included)","[sale]","(20% off) (net)"] {
            for s in ["$10 \(n) (\(tag))", "[\(tag)] \(n) $10", "$10 \(n) [\(tag)]", "($10) \(n) [\(tag)]"] {
                check(Reader.matches(s).isEmpty,"do not convert across a stack of notes: \(s)")
            }
        }
        for dash in ["–","-"," \u{2014} "," – "," to ","−"] {
            for mark in ["","$"] {
                let s = "$10" + dash + mark + "20 " + tag
                check(Reader.matches(s).isEmpty,"do not guess mixed or unsupported range units: \(s)")
            }
        }
    }
    check(Reader.matches("$10 (tax included) (net)").map{$0.0} == [10],"ordinary receipt notes")
    check(Reader.matches("$10–20 CAD; tax US$3").map{$0.0} == [3],"an unrelated price survives an ambiguous range")
    check(Reader.matches("$10–20 CAD; tax $3").isEmpty,"a plain dollar sign beside another currency")
    print("PASS: credit signs, stacked notes, disambiguated price ranges and unaffected neighbors")
    let currencies: [(String,Fiat,Double)] = [
        ("$1,234.56",.usd,1234.56),("US$10.25",.usd,10.25),("20 USD",.usd,20),
        ("€1.234,56",.eur,1234.56),("1 299,95 €",.eur,1299.95),("EUR 1,020.50",.eur,1020.50),
        ("£29.95",.gbp,29.95),("950 GBP",.gbp,950),("-£30",.gbp,-30),
        ("$100 CAD",.cad,100),("C$10",.cad,10),("CA$12.50",.cad,12.50),("CAD -$20",.cad,-20),
        ("$20 cad",.cad,20),("CAD 1 250,99",.cad,1250.99),("(A$15)",.aud,-15),
        ("AU$9",.aud,9),("19.99 AUD",.aud,19.99),("$40 AUD",.aud,40),
        ("CHF 1’234.50",.chf,1234.50),("1'100 CHF",.chf,1100),
        ("JPY 12,500",.jpy,12500),("¥8,500",.jpy,8500),("￥300",.jpy,300),
        ("JPY -¥200",.jpy,-200),("GBP £30",.gbp,30),("EUR €19.50",.eur,19.50)
    ]
    for (s,c,n) in currencies {
        let p=Reader.matches(s)
        check(p.count==1 && p[0].0==n && p[0].2==c && String(s[p[0].1])==s,"currency and full span: \(s)")
    }
    let invalid = ["42","Order 849353","2026-12-12","12:34","15%","C$20 USD","€90 USD","GBP 3 EUR","US$2 CAD","HK$42","CNY ¥450","NZ$25","NZD $14","R$25","S$18","$19 MXN","$200 USDC","USDT 100","$10 BTC","MXN $5","17 BTC","CN¥550","$50 EUR","$5.0009","0.3%","·9,000","¥19.99","EUR 1.2.3","AUD 2,5","$300 CNY",
                   "JPY 2.00","¥1,234.00","USD 99.0%","R $12.50","S $20","$15 kr","$59 CDN","£10.00 CR","$15.00 DR"]
    for s in invalid {check(Reader.matches(s).isEmpty,"skip ambiguous price: \(s)")}
    check(Reader.matches("$20.00 CAD $40.00 USD").map{$0.2} == [.cad,.usd],"adjacent suffix amounts")
    check(Reader.matches("US$11 €32 C$50 £25.34").map{$0.2} == [.usd,.eur,.cad,.gbp],"currency identity in a mixed line")
    let columns = ["10 USD 12 EUR 13 CAD", "99 € 79 €", "$14.99 CAD 20% off", "order 123 24.50 USD", "USD$100 CAD$200", "USD 10 CAD 12"]
    let spans = [["10 USD","12 EUR","13 CAD"], ["99 €","79 €"], ["$14.99 CAD"], ["24.50 USD"], ["USD$100","CAD$200"], ["USD 10","CAD 12"]]
    for (text, expected) in zip(columns,spans) {
        check(Reader.matches(text).map{String(text[$0.1])} == expected,"receipt spans: \(text)")
    }
    check(Reader.matches(columns[2]).first?.2 == .cad && Reader.matches(columns[2]).first?.0 == 14.99,"discount is not a price")
    // A quantity must never become the price, or make an unsupported code disappear.
    for s in ["$10 SEK 12 units", "¥300 CNY 12 units", "$10 NOK 2 left", "$10 NZD 12 months", "$10 CLP 12.50", "€10 USD 12 units", "USD 25 CAD 10% off", "10 EUR USD", "$10 CAD SEK"] {
        check(Reader.matches(s).isEmpty,"no symbol fallback or orphaned prefix: \(s)")
    }
    let supported = Set(Fiat.allCases.map{$0.rawValue})
    let foreign = Set(Locale.Currency.isoCurrencies.map{$0.identifier}).union(Locale.commonISOCurrencyCodes).subtracting(supported)
    for code in foreign {
        for sample in ["$10 \(code) 12 units", "¥300 \(code) 5 left", "\(code) $10", "$10 \(code.lowercased()) 25% off",
                       "$10 (\(code))", "¥300 [\(code)]", "[\(code)] $10", "($10) \(code)"] {
            check(Reader.matches(sample).isEmpty,"unsupported ISO currency: \(code)")
        }
    }
    let qualified: [(String,String,Fiat,Double)] = [
        ("Price (CAD): $24.95","(CAD): $24.95",.cad,24.95),("CAD: $10","CAD: $10",.cad,10),("CAD： $10","CAD： $10",.cad,10),
        ("Price: $10 (CAD)","$10 (CAD)",.cad,10),("$10 [AUD]","$10 [AUD]",.aud,10),
        ("Cost: [CAD] $10","[CAD] $10",.cad,10),("10 [EUR]","10 [EUR]",.eur,10),
        ("$10 (20% off)","$10",.usd,10),("$10 (tax included)","$10",.usd,10),
        ("($10) CAD","($10) CAD",.cad,-10),("($10 (CAD))","($10 (CAD))",.cad,-10),
        ("Café: $10 (cad) 12 units","$10 (cad)",.cad,10),("£12 (GBP)","£12 (GBP)",.gbp,12)
    ]
    for (input,span,code,value) in qualified {
        let found = Reader.matches(input)
        check(found.count == 1 && found[0].0 == value && found[0].2 == code && String(input[found[0].1]) == span,"currency note and original span: \(input)")
    }
    for input in ["$10 (MXN)","¥300 (CNY)","C$10 (USD)","$12 (NZD, incl. tax)","($10) [MXN]","$10 CAD [USD]","£5 [EUR]","MXN: $10","$10 - MXN","CNY: ¥500","NZD ($14.95)","CAD ($14.95)"] {
        check(Reader.matches(input).isEmpty,"conflicting or unsupported currency note: \(input)")
    }
    for sep in [" ", ": ", " : ", "： ", " - ", " – ", "\u{2014} ", ", ", "; ", " | ", " · ", " / "] {
        for (open,close) in [("",""),("(",")"),("[","]")] {
            for tag in ["CAD","AUD","USD","MXN","CNY","EUR","GBP","NZD","CHF","JPY","BTC","USDC","HKD","SEK"] {
                for number in ["$10","($10)","-$10"] {
                    let input = number + sep + open + tag + close, result = Reader.matches(input)
                    if ["USD","CAD","AUD"].contains(tag) {
                        check(result.count==1 && result[0].2.rawValue==tag && result[0].0 == (number=="$10" ? 10 : -10) && String(input[result[0].1])==input,"accounting span: \(input)")
                    } else {check(result.isEmpty,"accounting marker conflict: \(input)")}
                }
            }
        }
    }
    check(Reader.matches("($10) CAD (MXN)").isEmpty,"conflicting accounting currencies")
    print("PASS: 1,512 accounting, separator, sign and currency combinations")
    let refunds = ["($10)","(US$10)","(£10)","(€10)","(A$10)","(C$10)","(CHF 10)","(JPY 10)"]
    let following = ["CAD 12","CAD$12","AUD$12","USD 12","GBP £12","EUR €12","JPY ¥12","CHF 12","CAD -$12","USD -12","CAD 12.50","AUD $12.50","CAD 12,50","AUD 15.99","USD $12","GBP 12.50","CAD $12.50"]
    for refund in refunds {
        for price in following {
            // A plain "($10)" beside another currency gets no label. "(US$10)" keeps its label.
            let other = refund == "($10)" && !price.hasPrefix("USD")
            let pair = (other ? [] : Reader.matches(refund)) + Reader.matches(price)
            for sep in [", ","; "," · "," | "," / "," "] {
                let input = refund + sep + price, result = Reader.matches(input)
                check(result.count == (other ? 1 : 2) && result.map{$0.2} == pair.map{$0.2} && result.map{$0.0} == pair.map{$0.0} &&
                      result.map{String(input[$0.1])} == (other ? [price] : [refund,price]),"independent adjacent prices: \(input)")
            }
        }
    }
    for text in ["(US$10), CAD 12", "(US$10), CAD$12"] {
        let tags = Reader.matches(text)
        check(tags.map{$0.2} == [.usd,.cad] && tags.map{$0.0} == [-10,12],"non-overlapping accounting currencies")
    }
    check(Reader.matches("($10) CAD 12 units").map{$0.2} == [.cad],"stock counts do not detach a qualifier")
    check(Reader.matches("($10), MXN$12").isEmpty && Reader.matches("(US$10), MXN$12").map{$0.0} == [-10],"foreign dollar prefix stays on next price")
    print("PASS: 816 pairs of adjacent refunds and explicit prices")
    for code in foreign {
        for amount in ["$10", "($10)", "-$10", "(€10)"] {
            for text in ["\(amount) (\(code), tax included)", "\(amount) [\(code), tax included]", "\(amount) (incl. tax, \(code))", "(\(code), tax included) \(amount)"] {
                check(Reader.matches(text).isEmpty,"no symbol fallback across a currency note: \(text)")
            }
        }
    }
    for note in ["(tax included)","(20% off)","[net]"] {
        let text = "($10) " + note, tags = Reader.matches(text)
        check(tags.count == 1 && tags[0].2 == .usd && tags[0].0 == -10 && String(text[tags[0].1]) == "($10)","ordinary notes retain the refund")
    }
    print("PASS: \(foreign.count * 16) mixed-currency notes and ordinary refund annotations")
    let quantities: [(String,Fiat)] = [("$10 CAD",.cad),("$10 AUD",.aud),("$10 USD",.usd),("€10 EUR",.eur),("¥10 JPY",.jpy),("£10 GBP",.gbp),("10 CHF",.chf)]
    for (price,currency) in quantities {
        for suffix in [" 12 units", " 20% off", " 4 left", " 123 items", " 12 months"] {
            let text = price + suffix, result = Reader.matches(text)
            check(result.count == 1 && result[0].0 == 10 && result[0].2 == currency && String(text[result[0].1]) == price,"quantity after \(price)")
        }
    }
    print("PASS: \(foreign.count) unsupported ISO currencies, quantities, discount signs and currency spans")
    let first = try JSONSerialization.data(withJSONObject:["time":now.timeIntervalSince1970,"USD":50000,"EUR":40000,"JPY":7500000])
    let second = Data(#"{"data":{"currency":"BTC","rates":{"USD":"50002","EUR":"40002","JPY":"7500002","AUD":"70000","CAD":"bad"}}}"#.utf8)
    let third = Data(#"{"error":[],"result":{"XXBTZUSD":{"c":["110000","0.1"]},"XXBTZEUR":{"c":["39900","0.2"]},"XBTAUD":{"c":["51000","0.3"]},"XBTCHF":{"c":["44100","0.1"]}}}"#.utf8)
    let feeds:[MarketFeed:Data]=[.mempool:first,.coinbase:second,.kraken:third]
    guard let q=Quote.combined(feeds,now:now) else {check(false,"multi-market quorum");return}
    check(q.rates == [.usd:50002,.eur:40000,.jpy:7500001],"quorum, disagreement and outlier per currency")
    check(Quote.combined([.coinbase:second],now:now)==nil && Quote.combined([.coinbase:second,.mempool:first],now:now.addingTimeInterval(301))==nil,"no lone or stale quote")
    check(Quote.decode(Data(#"{"data":{"currency":"USD","rates":{"EUR":"40000"}}}"#.utf8),from:.coinbase,now:now).isEmpty,"reject wrong base")
    check(Quote.decode(Data(#"{"error":["fail"],"result":{"XXBTZUSD":{"c":["50000"]}}}"#.utf8),from:.kraken,now:now).isEmpty,"reject feed errors")
    let area=CGRect(x:220,y:44,width:110,height:26)
    check(Price(amount:100,rect:area,currency:.eur).label(q)=="≈ 250,000 sats","euro conversion uses euro rate")
    check(Price(amount:100,rect:area,currency:.aud).label(q)==nil && !q.valid(at:now.addingTimeInterval(300)),"no USD substitution or stale price")
    print("PASS: \(currencies.count) full fiat spans; \(invalid.count) negative controls, seven markets, independent quote validation")
}
let sceneSize=CGSize(width:828,height:442)
let scenePrices = ["$249.00", "€79,90", "£32.50", "CAD 24.95", "A$89.00", "CHF 100", "JPY 12,500", "1.299,95 €", "¥8,500"]
func picture(_ values:[String] = scenePrices) -> CGImage {
    canvas(sceneSize) {
        NSColor(srgbRed:0.93,green:0.94,blue:0.95,alpha:1).setFill();CGRect(origin:.zero,size:sceneSize).fill()
        for (i,v) in values.enumerated() {
            let x:CGFloat=CGFloat(i%3)*268+146,y:CGFloat=CGFloat(2-i/3)*140+83
            let dark=[1,3,5,7].contains(i)
            (dark ? NSColor(srgbRed:0.09,green:0.13,blue:0.19,alpha:1):.white).setFill()
            NSBezierPath(roundedRect:CGRect(x:x-128,y:y-64,width:256,height:128),xRadius:15,yRadius:15).fill()
            let color = dark ? NSColor.white : NSColor(srgbRed:0.075,green:0.10,blue:0.13,alpha:1)
            centered(v,.systemFont(ofSize:28,weight:.semibold),color,x,y-1)
        }
    }
}

@MainActor func checkMotion(_ dest: String?, quote: Quote) throws {
    let image=picture(), bounds=CGRect(origin:.zero,size:sceneSize)
    let scan=try Reader.recognize(VNImageRequestHandler(cgImage:image,options:[:]),size:sceneSize)
    let expected=scenePrices.compactMap {Reader.matches($0).first}
    check(scan.prices.count == 9 && expected.count == 9,"all nine Vision prices")
    for (i,match) in expected.enumerated() {
        let center=CGPoint(x:CGFloat(i%3)*268+146,y:CGFloat(2-i/3)*140+98)
        check(scan.prices.contains{$0.currency==match.2 && $0.amount==match.0 && $0.rect.contains(center)},"Vision price currency/amount/position \(i)")
    }
    let fixed=Quote(rates:[.usd:47500,.eur:44100,.gbp:36850,.cad:68300,.aud:72800,.chf:41000,.jpy:7660000],received:Date())
    let overlay=Overlay(frame:bounds.offsetBy(dx:-5000,dy:-5000))
    let source=FrameReader(size:sceneSize,publish:{_ in},ended:{},lighting:overlay.lighting,recognize:{_,_ in scan})
    defer {source.stop();overlay.clear()}
    let frame=pixelBuffer(image);source.queue.sync {source.accept(frame)}
    func geometry() -> [String] {
        overlay.panels.compactMap { panel in
            guard let b=panel.view.badge,panel.presented else {return nil}
            return "\(panel.window.windowNumber)|\(panel.window.frame)|\(b.text)|\(b.fontSize)|\(panel.view.colors)"
        }.sorted()
    }
    for cover in [false,true] {
        overlay.setCover(cover,quote:fixed);overlay.set(scan,quote:fixed)
        let original=geometry();check(original.count==9,"nine displayed on mixed paper")
        for i in 0..<120 {
            var fresh=scan
            fresh.prices=scan.prices.enumerated().map{j,p in
                Price(amount:p.amount,rect:p.rect.offsetBy(dx:CGFloat((i+j)%5-2),dy:CGFloat((i*2+j)%3-1)),currency:p.currency)
            }
            if i%2==1 {fresh.prices.reverse()}
            overlay.set(fresh,quote:fixed);check(geometry()==original,"jitter, order and native panel stability")
        }
        overlay.set(scan,quote:fixed)
        for j in scan.prices.indices {
            let before = Set(geometry())
            var removed=scan;removed.prices.remove(at:j);overlay.set(removed,quote:fixed)
            let after = Set(geometry())
            check(after.count==8 && after.isSubset(of:before),"edited neighbor must not displace a surviving label")
            overlay.set(scan,quote:fixed)
            check(geometry().count == 9,"ninth price restored")
        }
        if let dest,quote.rates.count == Fiat.allCases.count {
            overlay.set(scan,quote:quote)
            let result=canvas(sceneSize) {
                NSGraphicsContext.current!.cgContext.draw(image,in:bounds)
                for p in overlay.panels {
                    guard let b=p.view.badge else {continue}
                    let layer=canvas(b.rect.size){p.view.draw(p.view.bounds)}
                    NSGraphicsContext.current!.cgContext.draw(layer,in:b.rect)
                }
            }
            let path=String(dest.dropLast(4)) + (cover ? "-fiat-cover.png":"-fiat.png")
            try NSBitmapImageRep(cgImage:result).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path))
        }
        overlay.clear()
    }
    let area=CGRect(x:300,y:80,width:90,height:25)
    overlay.setCover(false,quote:fixed)
    overlay.set(Scan(prices:[Price(amount:100,rect:area)]),quote:fixed)
    let before=overlay.panels.first?.view.badge?.text
    overlay.set(Scan(prices:[Price(amount:100,rect:area,currency:.cad)]),quote:fixed)
    check(before != overlay.panels.first?.view.badge?.text && overlay.panels.first?.view.badge?.text == Price(amount:100,rect:area,currency:.cad).label(fixed),"same number in CAD cannot retain a USD badge")
    overlay.set(Scan(prices:[Price(amount:100,rect:area,currency:.cad)]),quote:Quote(usd:47500,received:Date()))
    check(geometry().isEmpty,"no USD conversion over CAD if CAD quote disappears")
    print("PASS: 9 real Vision amounts in 7 currencies, 240 stable native passes, 144 unchanged neighbor comparisons, same number changes currency, no missing-rate substitution")
}

// Ordinary compact price list, not just oversized hero prices.
@MainActor func checkReceipt() throws {
    let size = CGSize(width:780,height:433)
    let bounds = CGRect(origin:.zero,size:size)
    let values = ["US$14.95","€89,90","£15.00","C$35.00","A$80.00","CHF 45.90","JPY 5,500"]
    let fixed = Quote(rates:[.usd:47500,.eur:44100,.gbp:36850,.cad:68300,.aud:72800,.chf:41000,.jpy:7660000], received:Date())
    let image = canvas(size) {
        NSColor.white.setFill();bounds.fill()
        centered("Invoice 2026   /   24 units",.systemFont(ofSize:14),.darkGray,200,388)
        for (i,text) in values.enumerated() {
            let y = 336 - 50 * CGFloat(i)
            centered("Item \(i+1)",.systemFont(ofSize:15),.darkGray,130,y-8)
            centered(text,.systemFont(ofSize:15,weight:.medium),.black,664,y)
        }
    }
    let scan = try Reader.recognize(VNImageRequestHandler(cgImage:image,options:[:]),size:size)
    let prices = scan.prices.sorted{$0.rect.midY > $1.rect.midY}
    check(prices.map{$0.currency} == [.usd,.eur,.gbp,.cad,.aud,.chf,.jpy] &&
          prices.map{$0.amount} == [14.95,89.9,15,35,80,45.9,5500],"small price column, not invoice or quantity")
    for cover in [false,true] {
        let labels = Badge.layout(scan,fixed,in:bounds,cover:cover).sorted{$0.rect.midY > $1.rect.midY}
        check(labels.count == 7 && labels.allSatisfy{$0.fontSize >= 12 && abs($0.rect.midX-664) <= 3},"legible, centered price column")
        check(zip(labels,labels.dropFirst()).allSatisfy{$0.rect.minY > $1.rect.maxY+2},"no touching labels")
        check(zip(labels,prices).allSatisfy{b,p in b.anchor == p && (cover ? b.rect.contains(p.rect) : b.rect.maxY <= p.rect.minY)},"correct amount and placement")
    }
    print("PASS: seven compact receipt prices, quantities ignored, both layouts")
}

@MainActor func checkNumberContext() throws {
    for h in 0..<24 { for m in 0..<60 {
        let time = String(format:"%02d:%02d",h,m)
        for text in [time, "$"+time, time+" USD", "EUR "+time, time+":08 GBP"] {
            check(Reader.matches(text).isEmpty,"time fragment was converted: \(text)")
        }
        let line = time + " USD 19.99"
        let hits = Reader.matches(line)
        check(hits.count == 1 && hits[0].0 == 19.99 && String(line[hits[0].1]) == "USD 19.99", "minutes stole the price: \(line)")
    } }
    let reject = ["12：34 €","$9 ∶ 41","$12:30:05","£7.30 p.m.","$9 AM","$5.00 PM","$14:99","23:59 UTC", "11/12/2026 USD", "USD 2026-12-15","$12/15/2026","12-15-26 EUR","1:2 USD","$3/5 stars","$7 / 12","#849353 USD","Qty 3 USD","Ref: 82142 USD","SKU $71234","Order #124857 USD","Invoice #2758 USD","(555) 123-4567 USD","$128 GB","$5 seconds","$32 °F","$32 ºF","$5 Ibs","$12 kg","$87 bpm","$100 sats","$15%","SELECT $1, $2","echo $1","=SUM($1:$12)","192.168.0.1","S12.50","§125","5:45 PM","12,500","2026","17-12","#123456"]
    for s in reject {check(Reader.matches(s).isEmpty,"non-money match: \(s)")}
    for (s,expected) in [("12:45 USD 19.99","USD 19.99"),("9:41 USD $29.95","USD $29.95"),("Time 9:41 PM | $12.30","$12.30"),("$24.72 at 7:30 PM","$24.72"),("$5.30 7:30 PM","$5.30"),("8:00 PM tickets $15","$15"),("Qty 3 USD 24.99","USD 24.99"),("Order #12345 | $19.99","$19.99"),("$5/mo","$5"),("$1.99/lb","$1.99"),("$12/hour","$12"),("$9.99 per month","$9.99"),("Price: $7.50","$7.50"),("$20 off","$20"),("$5 for 2","$5"),("$10.30","$10.30"),("$2026","$2026")] {
        check(Reader.matches(s).map{String(s[$0.1])} == [expected],"legitimate price span lost: \(s)")
    }
    // Render the source strings, not OCR output. The system recognizer can
    // invent a dollar sign in place of the letter S or the section sign.
    let cells = ["7:30 PM","12:59:33","23:59 USD","USD 12:34","$9:41 AM","S12.50","§125","§1234","2026-12-15 USD","Order #124857 USD","$128 GB","5.33M sats","12:45 USD 19.99","7:30 PM $25","$12.30","$24.72"]
    let size = CGSize(width:1240,height:400)
    for scale:CGFloat in [1,2] {
        let page = canvas(size,scale:scale) {
            NSColor.white.setFill(); CGRect(origin:.zero,size:size).fill()
            for (i,s) in cells.enumerated() {
                centered(s,NSFont.systemFont(ofSize:21,weight:.medium),.black,CGFloat(i%4)*310+155,CGFloat(i/4)*100+42)
            }
        }
        let scan = try Reader.recognize(VNImageRequestHandler(cgImage:page,options:[:]),size:size,grid:PixelGrid(page))
        let truth = [12:19.99,13:25.0,14:12.30,15:24.72]
        for price in scan.prices {
            let i = Int(price.rect.midY/100)*4+Int(price.rect.midX/310)
            check(truth[i] == price.amount,"wrong amount on mixed number screen: cell \(i) gave \(price.amount)")
        }
        check(scan.prices.count >= 3,"too few genuine prices retained on mixed screen")
        for cover in [false,true] {
            let shown = Badge.layout(scan,Quote(usd:50_000,received:Date()),in:CGRect(origin:.zero,size:size),cover:cover)
            check(!shown.isEmpty && shown.allSatisfy{($0.anchor?.rect.midY ?? 0) >= 300},"non-price received a badge or no real prices shown")
        }
    }
    print("PASS: 1,440 clock minutes with and without nearby prices, dates, identifiers, units, code and 1x/2x Vision controls")
}

/// Price forms seen in shops and headlines. The parser must give the printed value or
/// nothing: a missing label is better than a wrong one.
func checkPriceForms() {
    let forms:[(String,[Double])] = [
        // A letter after a space is a size or a word. A letter that touches the
        // number is a multiplier only if it does not start the next word.
        ("$19.99 T-Shirt",[19.99]),("Tee $25 M",[25]),("$3 M&Ms",[3]),("$10 K-Cup pods",[10]),("$5 B-side",[5]),
        ("$19.99T-Shirt",[]),("$3M&Ms",[]),("$10K-Cup pods",[]),("$5B-side",[]),("€3M&Ms",[]),
        ("$20M-a-year deal",[2e7]),("$1M-plus homes",[1e6]),("$2M-US$3M",[2e6,3e6]),("$1.2M-$1.5M",[1_200_000,1_500_000]),
        ("$10K+",[10_000]),("$5M/year",[5e6]),("£3bn",[3e9]),
        // Multiplier words, in any case, also short ones and after a wide space.
        ("$8 Billion Deal",[8e9]),("$5 MILLION",[5e6]),("$2.5 bn",[2.5e9]),("$1.2 mn",[1_200_000]),("€1.2mn",[1_200_000]),
        ("£2 tn",[2e12]),("$1.5  million",[1_500_000]),("$12 TN",[12]),("$5 hundred",[]),("$3 lakh",[]),("$2 crore",[]),
        ("$1–2 mn",[]),
        // Cents without dollars, and prices that touch a unit.
        ("$.99",[0.99]),("$ .50",[0.5]),("£.75",[0.75]),("$.995",[]),(".99",[]),("v.99",[]),("-$.50",[-0.5]),
        ("$1.50ea",[1.5]),("$5each",[5]),("$20OFF",[20]),("$5easy",[]),("$1.50ea USD - $2.50ea",[1.5,2.5]),("$5/ea USD - $6/ea",[5,6]),("$1.50ea CAD - $2.50ea",[]),("USD - $6",[-6]),("Paid $5 USD -$6",[5,-6]),("$.99-1.99",[]),("$.99-$1.99",[0.99,1.99]),
        // The currency may come after the unit. No label is better than a US dollar label.
        ("$5ea CAD",[]),("$1.50ea CAD",[]),("$5OFF MXN",[]),("$10OFF CAD",[]),("$5each AUD",[]),("$5each (CAD)",[]),("$5 ea. CAD",[]),("$5/ea CAD",[]),("$9.99/mo CAD",[]),("$5 per month, CAD",[]),("$5ea-$10ea CAD",[]),("$5 off MXN",[]),
        ("$5ea USD",[5]),("$20OFF ALL items",[20]),("$9.99/mo",[9.99]),("$5ea can",[5]),("$20 off all items",[20]),("$5 CAD each",[5]),("€5ea EUR",[5]),
        ("$100 - 12.5% off",[100]),("$100 - 12% off",[100]),("$100 – 12.5 % off",[100]),("$5-10.50",[]),("$100 - 12.5 off",[]),("$1.2mn-$1.5mn CAD",[]),("$5M–$10 million AUD",[]),("$5 to $10 CAD",[]),("$.50-$.75 CAD",[]),("$5/100 g CAD",[]),("CAD $5-$10",[5]),("C$5 to $10",[5]),("CAD $5 each - $10 each",[5]),("CAD $5, $10",[5]),("C$5 - US$10",[5,10]),("$1.2mn-$1.5mn",[1200000,1500000]),("Plan A $5-$10",[5,10]),
        ("$5-to-$10",[5,10]),("$5-to-$10 CAD",[]),("CAD $5-to-$10",[5]),("$5/ea-to-$10/ea CAD",[]),("$5-to-10",[]),("How-to-guide $5",[5]),
        // Half of a split price is not a price.
        ("$12 .99",[]),("$ 1,299 .99",[]),("$12. 99",[]),("$12 ,99",[]),("$12, 3 left",[12])
    ]
    for (text,expected) in forms {
        let found = Reader.matches(text).map{$0.0}
        check(found == expected,"price form \(text): expected \(expected), got \(found)")
    }
    print("PASS: \(forms.count) price forms from shops and headlines")
    // Another currency on the line: a plain "$" there gets no US dollar label.
    func usd(_ text:String) -> [Double] {Reader.matches(text).filter{$0.2 == .usd}.map{$0.0}}
    let other = ["$1.50ea - CAD", "$5each - AUD", "$5.99ea: CAD", "$5.50ea (C$)", "$5.50ea (CA$)", "$1.50ea • CAD", "$1.50ea · CAD", "$1.50ea – CAD", "$1.50ea / CAD", "$1.50ea, CAD", "$1.50ea; CAD", "$1.50ea | CAD", "$1.50ea [CAD]", "$1.50ea = CAD", "$1.50ea * CAD", "$1.50ea ... CAD", "$1.50ea plus tax CAD", "$1.50ea - CAD 2", "$1.50ea CAD$2", "$5ea INR", "$1.50ea CDN", "(CAD) $1.50ea", "(C$) $1.50ea", "CAD • $1.50ea", "Prices in CAD: $1.50ea", "$1.50ea CAD to $2.50ea", "$1.50ea to $2.50ea CAD", "$1.50ea CAD - $2.50ea", "$1.50ea (CAD) – $2.50ea", "$1.50ea cad to $2.50ea", "CAD 1.50ea to $2.50ea", "C$1.50ea to $2.50ea", "$5 to $6 to $7 CAD", "$1.50 MXN to $2.50", "$5 - CAD", "$5 plus tax CAD", "$5 and $10 CAD", "$5/ea-10/ea CAD", "$34.99 CAN", "CAN$5.99", "RD$500", "CDN $5", "$5 - CAD 7", "$5 to CAD 7", "$5-C$7", "CAD $5, $10", "CAD: $5 / $10", "$5 - CAD$", "C$5ea to $10", "C$5/mo - $10/mo", "CAD 5 to $10", "CAD 5ea - $10", "MXN 5 - $10", "MX$5 - $10", "HK$5 each to $10 each", "5 CAD - $10", "5 (CAD) to $10", "CAD$5ea - $10", "$1,200 CAD; $4.50", "$5 • CAD 7", "$10, CAD $12", "($10), GBP £12", "CAD$12, $10", "1,300 CAD; $4.50", "All prices in CAD: 20% off $.99", "CAD: 2 for $.99", "CAD 20% off $5", "CAD 2 for $5", "CAD: 3 x $5", "CAD 2 items $5", "CAD 6-pack $9", "CAD 5, $4", "CAD 5 / $4", "CAD 1 000 - $2,000", "CAD 1 000 - $2,000", "EUR 1 000 - $2,000", "1 000 CAD - $2,000", "C$1 000 - $2,000", "C$5, $10", "2 x 5 CAD = $10", "$5 = 2 CAD items", "CAD: 2 = $5", "$5 eachCAD", "200 pesos or $10", "Canadian dollars: $5", "CAD 5.99 ($1.20/100 g)", "$20 CAD ($5 off)", "C$20 ($5)", "$5 (CAD 1,299 items)"]
    for line in other {check(usd(line).isEmpty,"US dollar label beside another currency: \(line)")}
    let own:[(String,[Double])] = [("$1.50ea to $2.50ea",[1.5, 2.5]), ("$1.50ea USD",[1.5]), ("$1.50ea - $2.50ea",[1.5, 2.5]), ("$1.50ea (USD)",[1.5]), ("$1.50ea USD to $2.50ea USD",[1.5, 2.5]), ("$24.99 US / $34.99 CAN",[24.99]), ("100 CAD = $73.12",[73.12]), ("$73.12 (C$100)",[73.12]), ("CAD to USD: $73.12",[73.12]), ("$100 USD to CAD",[100.0]), ("US$5 • CAD 7",[5.0]), ("CAD: 20% off $.99 USD",[0.99]), ("100 CAD = $73",[73.0]), ("$73 = 100 CAD",[73.0]), ("CAD 100 = $73",[73.0]), ("$73 (CAD 100)",[73.0]), ("1 000 CAD = $730",[730.0]), ("CAD 100 (≈ $73)",[73.0]), ("C$100 (= $73)",[73.0]), ("USD 2 for $5",[5.0]), ("USD: 3 bottles $10",[10.0]), ("USD 3 bottles $10",[10.0]), ("USD 2 x $5",[5.0]), ("2 USD items",[]), ("USD 20 or $15",[20.0, 15.0]), ("USD 20 for 2 nights",[20.0]), ("USD 20 each, $5",[20.0, 5.0]), ("USD 1,299 laptop",[1299.0]), ("$5 can",[5.0]), ("$5 AutoCAD",[5.0]), ("Hills Cop • $5",[5.0]), ("Vitamin J $5",[5.0])]
    for (line,expected) in own {check(usd(line) == expected,"US dollar price beside another currency: \(line), got \(usd(line))")}
    let whole:[(String,[(Double,Fiat)])] = [("All prices in CAD: 20% off $.99",[]), ("CAD: 2 for $.99",[]), ("CAD 2 for $5",[]), ("CAD: 3 x $5",[]), ("CAD 2 items $5",[]), ("CAD 6-pack $9",[]), ("$5 = 2 CAD items",[]), ("CAD: 2 = $5",[]), ("CAD 12 units",[]),("CAD 3 bottles $10",[]),("CAD 3 pairs for $10",[]),("CAD 2 @ $5",[]),("CAD 2/$5",[]),("CAD 20 or $15",[(20.0,.cad)]),("CAD 20 each, $5",[(20.0,.cad)]), ("CAD 2 for C$5",[(5.0,.cad)]), ("CAD 20 for 2 nights",[(20.0,.cad)]), ("CAD 20 each",[(20.0,.cad)]), ("CAD 1 000 - $2,000",[(1000.0,.cad)]), ("CAD 1 000 - $2,000",[(1000.0,.cad)]), ("EUR 1 000 - $2,000",[(1000.0,.eur)]), ("1 000 CAD - $2,000",[(1000.0,.cad)]), ("CAD 5, $4",[(5.0,.cad)]), ("C$5, $10",[(5.0,.cad)]), ("$73 (CAD 100)",[(73.0,.usd), (100.0,.cad)]), ("$73 (C$100)",[(73.0,.usd), (100.0,.cad)]), ("$73 ($10)",[(73.0,.usd), (-10.0,.usd)]), ("(CAD 100)",[(-100.0,.cad)]), ("CAD: 20% off $.99 USD",[(0.99,.usd)]), ("100 CAD = $73",[(73.0,.usd)]), ("$73 = 100 CAD",[(73.0,.usd)]),
        ("2 x $5 CAD = $10",[]), ("2 × $5 CAD = $10",[]), ("3 @ $2.50 CAD = $7.50",[]), ("3 @ $2.50 = 7.50 CAD",[(7.5,.cad)]),
        ("3 @ $2.50 (7.50 CAD)",[(7.5,.cad)]), ("2 x $5 (CAD 10)",[(10.0,.cad)]), ("12x$5 ($60 CAD)",[(60.0,.cad)]), ("CAD 5 - $10 (CAD 7)",[(5.0,.cad), (7.0,.cad)]),
        ("$10, (CAD 7)",[(-7.0,.cad)]), ("$73 (C$100)",[(73.0,.usd), (100.0,.cad)]), ("$100 CAD = $73",[(73.0,.usd)]), ("CAD 100 (≈ $73)",[(100.0,.cad), (73.0,.usd)]),
        ("CAD 3 bottles for CAD 10",[(10.0,.cad)]), ("CAD 3 bottles for 10 CAD",[(10.0,.cad)]), ("CAD 2 / C$5",[(5.0,.cad)]), ("CAD 2 / CAD 5",[(5.0,.cad)]),
        ("CAD 20% off CAD 5",[(5.0,.cad)]), ("AUD 3 @ AUD 5",[(5.0,.aud)]), ("CAD 2 @ CAD $5",[(5.0,.cad)]), ("USD 20% off $5",[(5.0,.usd)]),
        ("USD 12.5% off $80",[(80.0,.usd)]), ("USD 2 / $5",[(5.0,.usd)]), ("USD 2 @ USD $5",[(5.0,.usd)]), ("USD 3 bottles for USD 10",[(10.0,.usd)]),
        ("USD 20 = CAD 27",[(20.0,.usd), (27.0,.cad)]), ("USD 20 or USD 15",[(20.0,.usd), (15.0,.usd)]), ("CAD 20 - CAD 30",[(20.0,.cad), (30.0,.cad)])]
    for (line,want) in whole {let got = Reader.matches(line).map{($0.0,$0.2)};check(got.elementsEqual(want,by:{$0 == $1}),"amounts and currencies: \(line), got \(got)")}
    var count = 0 // "$5 to $6 USD" and "$5, USD - $6" may have no label. That is a missed label, not a wrong one.
    // "$5-USD" is a credit in receipts, so the sign stays as it was.
    let seps = [" ", " - ", "-", " – ", " • ", " · ", " / ", ", ", "; ", " | ", ": ", " = ", " ("]
    let marks = ["CAD", "AUD", "MXN", "CDN", "C$", "CA$", "A$", "MX$"]
    for unit in ["", " each", "ea", "each", "/ea"] {
        for sep in seps {
            func lines(_ mark: String) -> [String] {
                let tag = sep + mark + (sep == " (" ? ")" : ""), a = "$5" + unit, b = "$6" + unit
                return [a + tag, a + tag + " to " + b, a + " to " + b + tag, a + tag + " - " + b, a + " - " + b + tag]
            }
            for mark in marks { for line in lines(mark) { count += 1; check(usd(line).isEmpty, "US dollar label: \(line)") } }
            for (i, line) in lines("USD").enumerated() { count += 1; let found = usd(line), all:[Double] = i == 0 ? [5] : [5, 6]; check(found == all || (unit.isEmpty && sep == "-") || (i > 0 && (unit.isEmpty || sep != " ") && found.allSatisfy(all.contains)), "US dollar price: \(line), got \(usd(line))") }
        }
    }
    // A sum is not a conversion: no US dollar label, no label on the count, and no refund.
    func sum(_ line:String, _ code:String) {
        let got = Reader.matches(line).map{($0.0,$0.2)}
        count += 1; check(got.allSatisfy{$0.1.rawValue.uppercased() == code && ($0.0 == 5 || $0.0 == 30)},"a sum: \(line), got \(got)")
    }
    for count in ["2", "12"] { for op in [" x ", "x", " × ", " * ", " @ ", " times "] { for code in ["CAD", "AUD"] {
        func forms(_ n: Int) -> [String] {
            ["\(n) \(code)", "$\(n) \(code)", "\(code) \(n)", "\(code) $\(n)", "\(code)\(n)", "\(code.prefix(1))$\(n)", "\(code.prefix(2))$\(n)"]
        }
        for price in forms(5) { for join in [" = ", "=", " ≈ "] { sum(count + op + price + join + "$30", code) } }
        for total in forms(30) { for end in [" = \(total)", " (\(total))"] { sum(count + op + "$5" + end, code) } }
    } } }
    print("PASS: \(other.count + own.count + whole.count + count) lines with another currency or a US dollar control")
    // Text on a screen can be long. No line may stop the reader.
    let n = 8000, space = String(repeating:" ",count:n-100), ones = String(repeating:"1",count:n)
    let ranges = String(repeating:"CAD $5-",count:n/7), more = String(repeating:"$5 to ",count:n/6)
    let lines:[String] = ["CAD\(space)a$12","$12\(space)/ea","$\(ones)",ranges,"$5ea(\(space)CAD",more]
    for (i,line) in lines.enumerated() {
        let start = ProcessInfo.processInfo.systemUptime
        _ = Reader.matches(line)
        let seconds = ProcessInfo.processInfo.systemUptime-start
        check(seconds < 5,"long line \(i) took \(seconds) s")
        print(String(format:"long line %d: %.2f s",i,seconds))
    }
    print("PASS: 6 long lines")
}

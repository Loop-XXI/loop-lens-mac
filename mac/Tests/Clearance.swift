import AppKit
import Vision

// A label is shown only where it covers nothing else. These pages are packed
// the way store listings are: a line directly above the price, a title
// directly under it, prices inside sentences. Every label is checked against
// words located by a separate reading and against the pixels under it.
private let dark = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.07, alpha: 1)
private func words(_ image: CGImage, _ size: CGSize) throws -> [(String, CGRect)] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate; request.usesLanguageCorrection = false; request.recognitionLanguages = ["en-US"]
    request.minimumTextHeight = Float(max(0.002, 5 / size.height))
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    var found = [(String, CGRect)]()
    for line in request.results ?? [] {
        guard let text = line.topCandidates(1).first else { continue }
        let s = text.string
        var i = s.startIndex
        while i < s.endIndex {
            while i < s.endIndex, s[i] == " " { i = s.index(after: i) }
            var j = i
            while j < s.endIndex, s[j] != " " { j = s.index(after: j) }
            if i < j, let box = try? text.boundingBox(for: i..<j) {
                let b = box.boundingBox
                found.append((String(s[i..<j]), CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height)))
            }
            i = j
        }
    }
    return found
}
/// Share of pixels under a label, outside its own price, that are not paper.
private func inkShare(_ image: CGImage, _ size: CGSize, under rect: CGRect, except price: CGRect) -> Double {
    let w = image.width, h = image.height, scale = CGFloat(w) / size.width
    var bytes = [UInt8](repeating: 255, count: w * h * 4)
    guard let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 1 }
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let own = CGRect(x: (price.minX - 2) * scale, y: (size.height - price.maxY - 2) * scale, width: (price.width + 4) * scale, height: (price.height + 4) * scale)
    let x0 = max(0, Int(rect.minX * scale)), x1 = min(w - 1, Int(rect.maxX * scale))
    let y0 = max(0, Int((size.height - rect.maxY) * scale)), y1 = min(h - 1, Int((size.height - rect.minY) * scale))
    guard x1 > x0, y1 > y0 else { return 0 }
    var seen = 0, inked = 0
    for y in y0...y1 { for x in x0...x1 where !own.contains(CGPoint(x: x, y: y)) {
        let i = (y * w + x) * 4
        seen += 1
        if min(bytes[i], bytes[i + 1], bytes[i + 2]) < 200 { inked += 1 }
    } }
    return seen == 0 ? 0 : Double(inked) / Double(seen)
}
private func write(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ at: CGPoint, strike: Bool = false, color: NSColor = dark) {
    var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    if strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
    NSAttributedString(string: string, attributes: attributes).draw(at: at)
}

@MainActor func checkClearance() throws {
    let quote = Quote(usd: 50_000, received: Date())
    // Deliberately omit every OCR line except the price. A separate line
    // that the recognizer missed must not be painted over in either mode.
    let stage = CGSize(width:320,height:180), bounds = CGRect(origin:.zero,size:stage)
    let price = Price(amount:69.99,rect:CGRect(x:70,y:90,width:98,height:24))
    for scale:CGFloat in [1,2] {
        for cover in [false,true] {
            var input = Scan(prices:[price],requiresClearance:true)
            check(Badge.layout(input,quote,in:bounds,cover:cover).isEmpty,"no badge without a pixel measurement")
            for occupied in [false,true] {
                let page = canvas(stage,scale:scale) {
                    NSColor.white.setFill();bounds.fill()
                    write("$69.99",17,.bold,CGPoint(x:80,y:92))
                    if occupied {
                        write("税込 送料無料 明日お届け",12,.regular,CGPoint(x:76,y:73))
                        NSColor.black.setFill();CGRect(x:70,y:89,width:98,height:1).fill()
                    }
                }
                input.air = [PixelGrid(page)?.air(around:price.rect,size:stage)].compactMap{$0}
                let placed = Badge.layout(input,quote,in:bounds,cover:cover)
                if occupied {
                    check(!placed.contains{$0.rect.intersects(CGRect(x:70,y:73,width:98,height:17))},"unrecognized line or clipped ink covered")
                } else {check(placed.count == 1,"control on blank paper must show a count")}
            }
        }
    }
    var labels = 0, masks = 0, matched = 0
    for scale in [1, 2] as [CGFloat] {
        let size = CGSize(width: 900, height: 620)
        let page = canvas(size, scale: scale) {
            NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill()
            // A store card: a line over the price, another amount and a title right under it.
            write("Sponsored", 13, .regular, CGPoint(x: 40, y: 574))
            write("Now $24.72", 26, .bold, CGPoint(x: 40, y: 542))
            write("$27.97", 15, .regular, CGPoint(x: 196, y: 546), strike: true)
            write("Options from $70.00 – $84.97", 13, .regular, CGPoint(x: 40, y: 524))
            write("Twelve cup drip coffee maker", 17, .regular, CGPoint(x: 40, y: 500))
            write("with easy switch and timer", 17, .regular, CGPoint(x: 40, y: 478))
            // Prices inside a sentence, lines set close.
            write("The plan costs $49 for each seat and the setup", 15, .regular, CGPoint(x: 40, y: 420))
            write("fee is $120 once, billed with the first invoice", 15, .regular, CGPoint(x: 40, y: 401))
            write("which is sent on the first day of the month.", 15, .regular, CGPoint(x: 40, y: 382))
            // A unit price followed by words on the same line.
            write("$9.50/mo. for 12 mo.", 16, .regular, CGPoint(x: 40, y: 330))
            write("then the regular rate applies", 13, .regular, CGPoint(x: 40, y: 312))
            // Isolated control on the same packed page.
            write("$12.50",22,.medium,CGPoint(x:390,y:90))
            // Room below.
            write("$19.99", 24, .semibold, CGPoint(x: 40, y: 230))
            // The price ends its row, with lines close above and below and space beside it.
            write("Limited time offer", 13, .regular, CGPoint(x: 480, y: 574))
            write("$58.40", 26, .bold, CGPoint(x: 480, y: 542))
            write("Free delivery on Friday", 13, .regular, CGPoint(x: 480, y: 524))
            // A button drawn right over a price, with space under the price taken by a title.
            NSColor(srgbRed: 0, green: 0.33, blue: 0.86, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 480, y: 438, width: 74, height: 30), xRadius: 15, yRadius: 15).fill()
            write("Add", 14, .bold, CGPoint(x: 504, y: 444), color: .white)
            write("$41.25", 24, .bold, CGPoint(x: 480, y: 404))
            write("$46.00", 15, .regular, CGPoint(x: 580, y: 408), strike: true)
            write("Single serve pod coffee maker", 17, .regular, CGPoint(x: 480, y: 380))
            // A table: label and amount on one row, rows close together.
            for (i, row) in [("Subtotal", "$82.00"), ("Shipping", "$6.50"), ("Total", "$88.50")].enumerated() {
                write(row.0, 14, .regular, CGPoint(x: 480, y: 290 - CGFloat(i) * 19))
                write(row.1, 14, .regular, CGPoint(x: 640, y: 290 - CGFloat(i) * 19))
            }
        }
        let scan = try Reader.recognize(VNImageRequestHandler(cgImage: page, options: [:]), size: size, grid: PixelGrid(page))
        let shown = scan.prices.map { $0.amount }
        for amount in [24.72, 19.99, 58.40, 49, 120] as [Double] { check(shown.contains(amount), "packed page at \(Int(scale))x should read \(amount), read \(shown)") }
        check(!shown.contains(27.97) && !shown.contains(46), "crossed-out prices are withheld on the packed page")
        let located = try words(page, size)
        check(located.count >= 40, "the separate reading found only \(located.count) words")
        for mode in [CoverPreference.Mode.below,.fit,.match] {
            let cover = mode != .below
            let badges = Badge.layout(scan, quote, in: CGRect(origin: .zero, size: size), cover: cover,sameSize:mode == .match)
            if mode == .match {matched += badges.count; check(badges.allSatisfy{$0.matched},"no shrinking fallback on packed pages")}
            for badge in badges {
                guard let price = badge.anchor else { check(false, "label without a price"); continue }
                if mode == .fit { masks += 1 } else if !cover { labels += 1 }
                let touched = located.filter { word in
                    let over = word.1.intersection(badge.rect.insetBy(dx: 0.5, dy: 0.5))
                    guard !over.isNull, over.width * over.height >= 2 else { return false }
                    let own = word.1.intersection(price.rect.insetBy(dx: -1, dy: -1))
                    return own.isNull || own.width * own.height < 0.5 * word.1.width * word.1.height
                }
                check(touched.isEmpty, "\(cover ? "mask" : "label") for \(price.amount) at \(Int(scale))x covers \(touched.map { $0.0 })")
                // OCR can miss a title entirely, even directly below a price.
                let share = inkShare(page, size, under: badge.rect, except: price.rect)
                check(share < 0.01, "badge covers ink outside its own price")
                check(!scan.prices.contains { $0 != price && $0.rect.intersects(badge.rect) }, "label for \(price.amount) covers another price")
                check(!badges.contains { $0.anchor != price && $0.rect.intersects(badge.rect) }, "label for \(price.amount) covers another label")
            }
            if !cover {
                func placed(_ amount: Double) -> Badge? { badges.first { $0.anchor?.amount == amount } }
                if let roomy = placed(19.99), let price = roomy.anchor { check(roomy.rect.maxY <= price.rect.minY + 1, "a price with room below is labeled below") }
                else { check(false, "a price with room below has no label at \(Int(scale))x") }
                if let beside = placed(58.40), let price = beside.anchor { check(beside.rect.minX >= price.rect.maxX, "a price that ends its row is labeled beside it") }
                else { check(false, "a price that ends its row has no label at \(Int(scale))x") }
                // No clear place: nothing is shown rather than covering the lines around it.
                check(placed(120) == nil, "a price in the middle of a close-set sentence gets no label")
                // The first line of the sentence has empty space over it.
                if let first = placed(49), let price = first.anchor { check(first.rect.minY >= price.rect.maxY, "a price in a sentence is never labeled over the next line") }
                check(placed(24.72) == nil, "a price with a line over it and another amount under it gets no label")
                check(placed(41.25) == nil, "a label does not go over a button")
            }
        }
    }
    check(matched > 0,"packed Vision pages must place at least one same-size label")
    check(labels >= 6 && masks >= 6, "expected labels and masks on the packed page, got \(labels) and \(masks)")

    // Review findings on 0.5.4, kept as tests.
    func amounts(_ text: NSAttributedString, _ size: CGSize, _ scale: CGFloat) throws -> [Double] {
        let image = canvas(size, scale: scale) { NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill(); text.draw(at: CGPoint(x: 30, y: 30)) }
        return try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: size, grid: PixelGrid(image)).prices.map { $0.amount }
    }
    func face(_ name: String, _ size: CGFloat, italic: Bool = false) -> NSFont? {
        if name == "system" { let f = NSFont.systemFont(ofSize: size); return italic ? NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) : f }
        guard let f = NSFontManager.shared.font(withFamily: name, traits: italic ? .italicFontMask : [], weight: 5, size: size), f.familyName == name else { return nil }
        return f
    }
    // 1. Old-style figures behind a small currency sign are whole amounts, never cents.
    var oldStyle = 0
    for (points, scale) in [(26, 1), (13, 2), (20, 1), (32, 1), (28, 1)] as [(CGFloat, CGFloat)] {
        for digits in ["320", "3900", "412", "4512", "7711"] {
            guard let big = face("Georgia", points), let small = face("Georgia", (points * 0.55).rounded()) else { continue }
            let text = NSMutableAttributedString(string: "$", attributes: [.font: small, .foregroundColor: NSColor.black])
            text.append(NSAttributedString(string: digits, attributes: [.font: big, .foregroundColor: NSColor.black]))
            let read = try amounts(text, CGSize(width: 260, height: 110), scale)
            check(read.isEmpty || read == [Double(digits)!], "old-style $\(digits) at \(Int(points))pt \(Int(scale))x read as \(read)")
            oldStyle += 1
        }
    }
    // 3. A currency sign taller than the digits, a price ending in 7, and italics do not hide a plain price.
    var plainShown = 0, plainTotal = 0
    for name in ["Verdana", "Tahoma", "Menlo", "system"] { for italic in [false, true] { for (points, scale) in [(13, 2), (18, 1), (18, 2), (26, 2)] as [(CGFloat, CGFloat)] {
        for string in ["$12", "$47", "$777", "$1117"] {
            guard let font = face(name, points, italic: italic) else { continue }
            let read = try amounts(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.black]), CGSize(width: points * 6 + 60, height: points * 2 + 60), scale)
            let want = Double(string.dropFirst())!
            check(read.isEmpty || read == [want], "\(name) \(string) read as \(read)")
            plainTotal += 1; if read == [want] { plainShown += 1 }
        }
    } } }
    check(plainTotal == 0 || plainShown * 100 >= plainTotal * 95, "plain whole prices shown: \(plainShown) of \(plainTotal)")
    // 2. A page of raised prices in a heavy slanted face, where recognition splits "$390" and a raised 89 into "$390$9".
    var split = 0
    if let big = NSFontManager.shared.font(withFamily: "Helvetica", traits: [.boldFontMask, .italicFontMask], weight: 9, size: 28),
       let small = NSFontManager.shared.font(withFamily: "Helvetica", traits: [.boldFontMask, .italicFontMask], weight: 9, size: 15) {
        for scale in [1, 2] as [CGFloat] {
            let size = CGSize(width: 1500, height: 700), wholes = [7, 23, 149, 1089, 8, 71, 388, 1177]
            func cell(_ i: Int) -> CGRect { CGRect(x: CGFloat(i % 10) * 150, y: size.height - CGFloat(i / 10 + 1) * 70, width: 150, height: 70) }
            var truth = [Double]()
            let image = canvas(size, scale: scale) {
                NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill()
                for c in 0..<100 {
                    let whole = wholes[(c + 5) % 8] + (c % 3)
                    truth.append(Double(whole * 100 + c) / 100)
                    let lift = big.capHeight - small.capHeight
                    let text = NSMutableAttributedString(string: "$", attributes: [.font: small, .baselineOffset: lift, .foregroundColor: dark])
                    text.append(NSAttributedString(string: "\(whole)", attributes: [.font: big, .foregroundColor: dark]))
                    text.append(NSAttributedString(string: String(format: "%02d", c), attributes: [.font: small, .baselineOffset: lift, .foregroundColor: dark]))
                    text.draw(at: CGPoint(x: cell(c).minX + 24, y: cell(c).minY + 22))
                }
            }
            let scan = try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: size, grid: PixelGrid(image))
            for c in 0..<100 {
                let read = scan.prices.filter { cell(c).contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }.map { $0.amount }
                check(read.isEmpty || read == [truth[c]], "heavy slanted raised price \(truth[c]) at \(Int(scale))x read as \(read)")
                split += 1
            }
        }
    }
    // A plus sign after an amount is not a misread raised digit.
    let plus = try amounts(NSAttributedString(string: "$50+ orders", attributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black]), CGSize(width: 260, height: 100), 2)
    check(plus == [50], "$50+ read as \(plus)")
    print("PASS: no label or mask covers other text on packed pages at 1x and 2x (\(labels) labels, \(masks) masks); \(oldStyle) old-style look-alikes never read as cents; plain prices shown \(plainShown) of \(plainTotal); \(split) heavy slanted raised prices with no wrong value")
}

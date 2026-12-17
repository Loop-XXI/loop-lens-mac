import AppKit
import Vision

// Store layouts seen in the wild, redrawn with invented prices: raised cents
// with no decimal point, crossed-out old prices, an amount whose "million"
// wraps to the next line, and one price stacked directly on another.
private struct StoreCell {
    let draw: (CGPoint, CGFloat) -> Void
    let expected: [Double]   // every listed value must appear exactly once
    let allowed: [Double]    // values that may appear or be withheld
    let name: String
}
private func raisedPrice(_ sign: String, _ whole: String, _ cents: String, weight: NSFont.Weight, raiseSign: Bool = true) -> (CGPoint, CGFloat) -> Void {
    { origin, size in
        let big = NSFont.systemFont(ofSize: size, weight: weight), small = NSFont.systemFont(ofSize: round(size * 0.54), weight: weight)
        let lift = big.capHeight - small.capHeight
        let text = NSMutableAttributedString()
        let ink = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.07, alpha: 1)
        text.append(NSAttributedString(string: sign, attributes: raiseSign ? [.font: small, .baselineOffset: lift, .foregroundColor: ink] : [.font: big, .foregroundColor: ink]))
        text.append(NSAttributedString(string: whole, attributes: [.font: big, .foregroundColor: ink]))
        text.append(NSAttributedString(string: cents, attributes: [.font: small, .baselineOffset: lift, .foregroundColor: ink]))
        text.draw(at: origin)
    }
}
private func plain(_ string: String, weight: NSFont.Weight = .regular, extra: [NSAttributedString.Key: Any] = [:]) -> (CGPoint, CGFloat) -> Void {
    { origin, size in
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.07, alpha: 1)]
        attributes.merge(extra) { $1 }
        NSAttributedString(string: string, attributes: attributes).draw(at: origin)
    }
}
private func faced(_ string: String, _ face: String) -> (CGPoint, CGFloat) -> Void {
    { origin, size in
        NSAttributedString(string: string, attributes: [.font: NSFont(name: face, size: size) ?? NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.07, alpha: 1)]).draw(at: origin)
    }
}
private func twoLines(_ first: String, _ second: String) -> (CGPoint, CGFloat) -> Void {
    { origin, size in
        let body = round(size * 0.62)
        plain(first)(CGPoint(x: origin.x, y: origin.y + round(body * 1.45)), body)
        plain(second)(origin, body)
    }
}

@MainActor func checkStorefront() throws {
    let strike: [NSAttributedString.Key: Any] = [.strikethroughStyle: NSUnderlineStyle.single.rawValue]
    let under: [NSAttributedString.Key: Any] = [.underlineStyle: NSUnderlineStyle.single.rawValue]
    let cells: [StoreCell] = [
        // A raised price is shown only when two separate readings agree, so any one of these may be withheld.
        StoreCell(draw: raisedPrice("$", "23", "92", weight: .regular), expected: [], allowed: [23.92], name: "raised cents"),
        StoreCell(draw: raisedPrice("$", "89", "99", weight: .bold), expected: [], allowed: [89.99], name: "bold raised cents"),
        StoreCell(draw: raisedPrice("$", "169", "99", weight: .bold), expected: [], allowed: [169.99], name: "three digits and raised cents"),
        // Recognition often reads heavy raised zeros as degree signs or drops one. Withholding is correct then.
        StoreCell(draw: raisedPrice("$", "70", "00", weight: .heavy), expected: [], allowed: [70], name: "raised zero cents"),
        // Only the store pattern is read as cents: the sign must be small and raised too.
        StoreCell(draw: raisedPrice("$", "8", "49", weight: .regular, raiseSign: false), expected: [], allowed: [], name: "full-height sign, raised cents"),
        StoreCell(draw: plain("$1299"), expected: [1299], allowed: [], name: "whole price"),
        StoreCell(draw: plain("$2392", weight: .semibold), expected: [2392], allowed: [], name: "whole price with the same digits"),
        StoreCell(draw: plain("$100"), expected: [100], allowed: [], name: "round price"),
        StoreCell(draw: plain("$129.99", extra: strike), expected: [], allowed: [], name: "crossed-out price"),
        StoreCell(draw: plain("$449", weight: .medium, extra: strike), expected: [], allowed: [], name: "crossed-out whole price"),
        StoreCell(draw: plain("$45.00", extra: under), expected: [45], allowed: [], name: "underlined link price"),
        // Recognition reads raised digits as asterisks and quotes, so a mark after a whole amount withholds it.
        StoreCell(draw: plain("$999*"), expected: [], allowed: [], name: "footnote mark"),
        StoreCell(draw: plain("“$500”"), expected: [], allowed: [500], name: "quoted price"),
        StoreCell(draw: plain("$129.99*"), expected: [129.99], allowed: [], name: "footnote mark after cents"),
        // Old-style figures: 3, 4, 5, 7 and 9 hang below the line, 0, 1 and 2 are short. Never cents.
        StoreCell(draw: faced("$320", "Georgia"), expected: [], allowed: [320], name: "old-style 320"),
        StoreCell(draw: faced("£500", "Georgia"), expected: [], allowed: [500], name: "old-style 500"),
        StoreCell(draw: faced("$5520", "Georgia-Bold"), expected: [], allowed: [5520], name: "old-style 5520"),
        StoreCell(draw: faced("$4500", "Athelas-Regular"), expected: [], allowed: [4500], name: "old-style 4500"),
        StoreCell(draw: faced("$712", "HoeflerText-Regular"), expected: [], allowed: [712], name: "old-style 712"),
        StoreCell(draw: faced("$7512", "BigCaslon-Medium"), expected: [], allowed: [7512], name: "old-style 7512"),
        StoreCell(draw: twoLines("The budget was $549", "million in total."), expected: [], allowed: [], name: "wrapped million"),
        StoreCell(draw: twoLines("Tickets were $20", "for adults."), expected: [20], allowed: [], name: "ordinary wrapped line"),
        StoreCell(draw: twoLines("Costs reached $3 million", "and then fell."), expected: [3_000_000], allowed: [], name: "million on the same line"),
        // A gold half star beside a review count has been read as "$ 3942".
        StoreCell(draw: { origin, size in
            let small = round(size * 0.5)
            NSAttributedString(string: "$", attributes: [.font: NSFont.systemFont(ofSize: small, weight: .heavy), .foregroundColor: NSColor(srgbRed: 1, green: 0.76, blue: 0.13, alpha: 1)]).draw(at: origin)
            plain(" 3942")(CGPoint(x: origin.x + small * 0.62, y: origin.y), small)
        }, expected: [], allowed: [], name: "gold icon read as a currency sign"),
        StoreCell(draw: { origin, size in
            NSAttributedString(string: "$", attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(white: 0.55, alpha: 1)]).draw(at: origin)
            plain("49")(CGPoint(x: origin.x + size * 0.64, y: origin.y), size)
        }, expected: [49], allowed: [], name: "muted gray sign, black digits"),
        StoreCell(draw: { origin, size in
            NSAttributedString(string: "$18.50", attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0.78, green: 0.08, blue: 0.1, alpha: 1)]).draw(at: origin)
        }, expected: [18.5], allowed: [], name: "red sale price"),
    ]
    let columns = 4, cellW: CGFloat = 300, cellH: CGFloat = 120
    let rows = (cells.count + columns - 1) / columns
    let size = CGSize(width: CGFloat(columns) * cellW, height: CGFloat(rows) * cellH)
    var frames = 0, right = 0, withheld = 0
    for (scale, points) in [(2, 30), (2, 22), (2, 17), (1, 30)] as [(CGFloat, CGFloat)] {
        let image = canvas(size, scale: scale) {
            NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill()
            for (i, cell) in cells.enumerated() {
                cell.draw(CGPoint(x: CGFloat(i % columns) * cellW + 40, y: size.height - CGFloat(i / columns) * cellH - 78), points)
            }
        }
        let scan = try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: size, grid: PixelGrid(image))
        let blind = try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: size)
        frames += 1
        for (i, cell) in cells.enumerated() {
            let area = CGRect(x: CGFloat(i % columns) * cellW, y: size.height - CGFloat(i / columns + 1) * cellH, width: cellW, height: cellH)
            let found = scan.prices.filter { area.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }.map { $0.amount }
            let tag = "\(cell.name) at \(Int(points)) pt, \(Int(scale))x: \(found)"
            // Never a value outside the expected or tolerated set, at any size.
            check(found.allSatisfy { cell.expected.contains($0) || cell.allowed.contains($0) }, "wrong storefront value, " + tag)
            check(Set(found).count == found.count, "duplicate storefront value, " + tag)
            if scale == 2 {
                check(cell.expected.allSatisfy { found.contains($0) }, "missing storefront value, " + tag)
            }
            right += found.count; withheld += (cell.expected.count + cell.allowed.count) - found.count
        }
        // The guard must be doing the work: without the pixels the raised
        // cents come back a hundred times too large at the main size.
        if scale == 2 && points == 30 {
            let loose = blind.prices.map { $0.amount }
            check(loose.contains(2392) && loose.filter { $0 == 2392 }.count == 2 || loose.contains(8999), "control: recognition alone should misread raised cents, got \(loose)")
            let cents = scan.prices.map { $0.amount }.filter { [23.92, 89.99, 169.99].contains($0) }
            check(cents.count >= 2, "raised cents should mostly be read at the main size, got \(cents)")
            let old = scan.prices.map { $0.amount }.filter { [320, 500, 5520, 4500, 712, 7512].contains($0) }
            check(old.count >= 4, "old-style whole prices should mostly stay labeled, got \(old)")
        }
    }
    // A hundred invented store prices per frame. Recognition confuses small
    // raised digits (8 with 3, 7 with 1) and reads them as quotes; the second
    // reading must stop every one of those. Withholding is fine, a wrong value is not.
    let cols = 10, rowsN = 10, cw: CGFloat = 150, ch: CGFloat = 70
    let sheet = CGSize(width: CGFloat(cols) * cw, height: CGFloat(rowsN) * ch)
    var sweepRight = 0, sweepHeld = 0
    for (scale, points, weight) in [(2, 17, NSFont.Weight.regular), (2, 28, .bold), (1, 24, .regular)] as [(CGFloat, CGFloat, NSFont.Weight)] {
        var want = [Double]()
        let image = canvas(sheet, scale: scale) {
            NSColor.white.setFill(); CGRect(origin: .zero, size: sheet).fill()
            for i in 0..<(cols * rowsN) {
                let cents = (i * 37 + Int(points) * 7) % 100, whole = [7, 23, 149, 1089][(i + Int(points)) % 4] + i % 5
                want.append(Double(whole * 100 + cents) / 100)
                raisedPrice("$", "\(whole)", String(format: "%02d", cents), weight: weight)(CGPoint(x: CGFloat(i % cols) * cw + 24, y: sheet.height - CGFloat(i / cols) * ch - 48), points)
            }
        }
        let scan = try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: sheet, grid: PixelGrid(image))
        for i in 0..<(cols * rowsN) {
            let area = CGRect(x: CGFloat(i % cols) * cw, y: sheet.height - CGFloat(i / cols + 1) * ch, width: cw, height: ch)
            let found = scan.prices.filter { area.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }.map { $0.amount }
            check(found.isEmpty || found == [want[i]], "wrong raised-cents value at \(Int(points)) pt, \(Int(scale))x: wanted \(want[i]), got \(found)")
            if found.isEmpty { sweepHeld += 1 } else { sweepRight += 1 }
        }
    }
    check(sweepRight >= 150, "raised cents should mostly be read, got \(sweepRight) of 300")
    // Stacked prices: the upper label goes above, the lower one below.
    let stackSize = CGSize(width: 420, height: 220)
    let stack = canvas(stackSize) {
        NSColor.white.setFill(); CGRect(origin: .zero, size: stackSize).fill()
        plain("$69.99", weight: .bold)(CGPoint(x: 60, y: 110), 28)
        plain("$55.99 with coupon", weight: .semibold)(CGPoint(x: 60, y: 84), 15)
    }
    let pair = try Reader.recognize(VNImageRequestHandler(cgImage: stack, options: [:]), size: stackSize, grid: PixelGrid(stack))
    check(pair.prices.map { $0.amount }.sorted() == [55.99, 69.99], "stacked prices read \(pair.prices.map { $0.amount })")
    let quote = Quote(usd: 50_000, received: Date())
    let badges = Badge.layout(pair, quote, in: CGRect(origin: .zero, size: stackSize))
    check(badges.count == 2, "stacked prices need two labels, got \(badges.count)")
    if let upper = badges.first(where: { $0.anchor?.amount == 69.99 }), let lower = badges.first(where: { $0.anchor?.amount == 55.99 }),
       let a = upper.anchor, let b = lower.anchor {
        check(upper.rect.minY >= a.rect.maxY && lower.rect.maxY <= b.rect.minY, "upper label above, lower label below")
        check(!upper.rect.intersects(lower.rect) && !pair.prices.contains { $0.rect.intersects(upper.rect) || $0.rect.intersects(lower.rect) }, "stacked labels clear of prices")
        check(!pair.lines.contains { $0.intersects(upper.rect.insetBy(dx: 0, dy: 1.5)) && !$0.intersects(a.rect) }, "upper label clear of other text")
    } else { check(false, "stacked labels not anchored") }
    // With text above, the upper label is withheld rather than covering it.
    let crowded = canvas(stackSize) {
        NSColor.white.setFill(); CGRect(origin: .zero, size: stackSize).fill()
        plain("Sponsored listing", weight: .regular)(CGPoint(x: 60, y: 142), 15)
        plain("$69.99", weight: .bold)(CGPoint(x: 60, y: 110), 28)
        plain("$55.99 with coupon", weight: .semibold)(CGPoint(x: 60, y: 84), 15)
    }
    let tight = try Reader.recognize(VNImageRequestHandler(cgImage: crowded, options: [:]), size: stackSize, grid: PixelGrid(crowded))
    let tightBadges = Badge.layout(tight, quote, in: CGRect(origin: .zero, size: stackSize))
    check(!tightBadges.contains { badge in tight.lines.contains { $0.intersects(badge.rect.insetBy(dx: 0, dy: 1.5)) && badge.rect.minY >= (badge.anchor?.rect.maxY ?? .infinity) } },
          "an above label never covers other text")
    // An above label keeps clear of a line just over it, so it cannot be taken for that line's label.
    let struckAbove = canvas(stackSize) {
        NSColor.white.setFill(); CGRect(origin: .zero, size: stackSize).fill()
        plain("Was $94.99", extra: [.strikethroughStyle: NSUnderlineStyle.single.rawValue])(CGPoint(x: 60, y: 166), 15)
        plain("$69.99", weight: .bold)(CGPoint(x: 60, y: 110), 28)
        plain("$55.99 with coupon", weight: .semibold)(CGPoint(x: 60, y: 84), 15)
    }
    let close = try Reader.recognize(VNImageRequestHandler(cgImage: struckAbove, options: [:]), size: stackSize, grid: PixelGrid(struckAbove))
    check(!close.prices.contains { $0.amount == 94.99 }, "crossed-out price withheld in a stack")
    for badge in Badge.layout(close, quote, in: CGRect(origin: .zero, size: stackSize)) {
        guard let anchor = badge.anchor, badge.rect.minY >= anchor.rect.maxY else { continue }
        let top: CGFloat = badge.rect.maxY, a: CGFloat = badge.rect.minX, b: CGFloat = badge.rect.maxX
        let pressed = close.lines.contains { (line: CGRect) -> Bool in
            let over = line.minY >= top - 1.5 && line.minY - top < 4
            return over && line.maxX > a && line.minX < b
        }
        check(!pressed, "an above label keeps air between itself and the line over it")
    }
    print("PASS: \(frames) storefront frames, \(right) correct, \(withheld) withheld, \(sweepRight) of 300 swept raised prices read and \(sweepHeld) withheld, no wrong value; raised cents, crossed-out, old-style figures, wrapped million and stacked prices")
}

import AppKit
import Vision

// Price forms as shops, tables, dark pages, receipts and headlines print them,
// redrawn with invented text. Each sample states what a person reads. The score
// counts labels, not only parsed text: right, wrong (a label with another value)
// and missed (no label). A missed label is allowed. A wrong one is not.
struct PriceSample {
    let text: String
    let want: [Double]
    var fiat: Fiat = .usd
    /// Shown or not, both are right: crossed-out prices.
    var allow: [Double] = []
    var draw: ((CGPoint, CGFloat, NSColor) -> Void)? = nil
    init(_ text: String, _ want: [Double], _ fiat: Fiat = .usd, allow: [Double] = [], draw: ((CGPoint, CGFloat, NSColor) -> Void)? = nil) {
        self.text = text; self.want = want; self.fiat = fiat; self.allow = allow; self.draw = draw
    }
}
struct SamplePage {
    let name: String
    let face: String?      // nil is the system font
    let points: CGFloat
    let dark: Bool
    let cell: CGSize
    let columns: Int
    let samples: [PriceSample]
}
struct SampleScore: Equatable { var right = 0, wrong = 0, missed = 0 }

private func words(_ s: String, _ p: CGPoint, _ size: CGFloat, _ ink: NSColor, face: String? = nil, extra: [NSAttributedString.Key: Any] = [:]) {
    let font = face.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size, weight: .medium)
    NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: ink].merging(extra) { $1 }).draw(at: p)
}
private func raised(_ whole: String, _ cents: String) -> (CGPoint, CGFloat, NSColor) -> Void {
    { p, size, ink in
        let big = NSFont.systemFont(ofSize: size, weight: .regular), small = NSFont.systemFont(ofSize: round(size * 0.54), weight: .regular)
        let up: [NSAttributedString.Key: Any] = [.font: small, .baselineOffset: big.capHeight - small.capHeight, .foregroundColor: ink]
        let s = NSMutableAttributedString(string: "$", attributes: up)
        s.append(NSAttributedString(string: whole, attributes: [.font: big, .foregroundColor: ink]))
        s.append(NSAttributedString(string: cents, attributes: up)); s.draw(at: p)
    }
}
private func struck(_ old: String, _ now: String) -> (CGPoint, CGFloat, NSColor) -> Void {
    { p, size, ink in
        words(old, p, size, ink.withAlphaComponent(0.6), extra: [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        words(now, CGPoint(x: p.x + size * 5, y: p.y), size, ink)
    }
}
private func wrapped(_ first: String, _ second: String) -> (CGPoint, CGFloat, NSColor) -> Void {
    { p, size, ink in words(first, p, size, ink); words(second, CGPoint(x: p.x, y: p.y - size * 1.4), size, ink) }
}

let samplePages: [SamplePage] = [
    SamplePage(name: "shop", face: nil, points: 22, dark: false, cell: CGSize(width: 260, height: 104), columns: 4, samples: [
        .init("$24.99", [24.99]), .init("$1,299.99", [1299.99]), .init("$5", [5]), .init("$1299", [1299]),
        .init("US$49.00", [49]), .init("$49 USD", [49]), .init("USD 75.00", [75]), .init("$ 12.50", [12.5]),
        .init("$.99", [0.99]), .init("$1.50ea", [1.5]), .init("$3.99/lb", [3.99]), .init("2 for $5", [5]),
        .init("$15/mo", [15]), .init("From $199", [199]), .init("$3.499/gal", [3.499]), .init("99¢", [0.99]),
        .init("raised 23 92", [23.92], draw: raised("23", "92")), .init("$19.99T-Shirt", [19.99]), .init("$25 M", [25]), .init("$1,050.00+", [1050])]),
    SamplePage(name: "table", face: "Helvetica Neue", points: 14, dark: false, cell: CGSize(width: 520, height: 34), columns: 1, samples: [
        .init("Keyboard              2        $45.00", [45]), .init("Cable                    10       $3.25", [3.25]),
        .init("Desk                      1        $1,480.00", [1480]), .init("Return                  1        -$12.00", [-12]),
        .init("Credit                              ($8.50)", [-8.5]), .init("Subtotal            1,532.25 USD", [1532.25]),
        .init("Tax 8.25%                      $126.41", [126.41]), .init("Total                               $1,658.66", [1658.66]),
        .init("Rent            $1,200        $1,260", [1200, 1260]), .init("Power          $84.10        $79.95", [84.10, 79.95])]),
    SamplePage(name: "dark", face: "Helvetica Neue", points: 20, dark: true, cell: CGSize(width: 260, height: 96), columns: 4, samples: [
        .init("$59.99", [59.99]), .init("$0.25", [0.25]), .init("Balance $12,345.67", [12345.67]), .init("$9.99/month", [9.99]),
        .init("+$250.00", [250]), .init("−$42.10", [-42.10]), .init("€24.50", [24.5], .eur), .init("$20 credit", [20])]),
    SamplePage(name: "small", face: "Arial", points: 11, dark: false, cell: CGSize(width: 220, height: 64), columns: 4, samples: [
        .init("$7.25", [7.25]), .init("Fee: $2.50", [2.5]), .init("$1,050.00", [1050]), .init("Shipping $4.99", [4.99]),
        .init("Tax $0.83", [0.83]), .init("Tip ($3.00)", [-3]), .init("£6.40", [6.4], .gbp), .init("$18 each", [18])]),
    SamplePage(name: "range", face: nil, points: 20, dark: false, cell: CGSize(width: 330, height: 96), columns: 3, samples: [
        .init("$19.99 – $24.99", [19.99, 24.99]), .init("$50 to $75", [50, 75]), .init("$10-$20", [10, 20]),
        .init("$5-10", [5, 10]), .init("$1.2M–$1.5M", [1_200_000, 1_500_000]), .init("$80K – $95K", [80_000, 95_000]),
        .init("£15 - £30", [15, 30], .gbp), .init("$1–2 mn", [1_000_000, 2_000_000]), .init("Under $25", [25])]),
    SamplePage(name: "discount", face: "Arial", points: 20, dark: false, cell: CGSize(width: 330, height: 96), columns: 3, samples: [
        .init("old $80.00, now $59.99", [59.99], allow: [80], draw: struck("$80.00", "$59.99")),
        .init("old $1,199, now $949", [949], allow: [1199], draw: struck("$1,199", "$949")),
        .init("Save $20", [20]), .init("$20 off", [20]), .init("$5OFF", [5]), .init("20% off $50", [50]),
        .init("Was $44.00 Now $29.99", [44, 29.99]), .init("$10 OFF $60", [10, 60]), .init("Buy 2, save $15.00", [15])]),
    SamplePage(name: "headline", face: "Georgia", points: 21, dark: false, cell: CGSize(width: 330, height: 104), columns: 3, samples: [
        .init("An $8 Billion Deal", [8e9]), .init("Raises $1.2 mn", [1_200_000]), .init("$3.5B plant", [3.5e9]),
        .init("Pays $10K", [10_000]), .init("Bitcoin at $64.2k", [64_200]), .init("$2.5 trillion cut", [2.5e12]),
        .init("£3bn loan", [3e9], .gbp), .init("$20M-a-year lease", [2e7]), .init("$549 | million", [549e6], draw: wrapped("Spent $549", "million on it"))]),
    SamplePage(name: "currency", face: nil, points: 21, dark: false, cell: CGSize(width: 250, height: 100), columns: 4, samples: [
        .init("€19,95", [19.95], .eur), .init("€1.299,00", [1299], .eur), .init("12,99 €", [12.99], .eur), .init("£12.50", [12.5], .gbp),
        .init("C$45.00", [45], .cad), .init("CAD 60.00", [60], .cad), .init("A$30.00", [30], .aud), .init("CHF 25.00", [25], .chf),
        .init("¥1,500", [1500], .jpy), .init("€.75", [0.75], .eur),
        // No market for these. A label would be wrong.
        .init("HK$120", []), .init("MX$250", []), .init("R$49,90", []), .init("₹999", []), .init("NZ$20", []), .init("1 299 kr", []), .init("$80 MXN", []), .init("S$15", [])]),
    // Tags that name their currency after a separator or at one end of a range, then US dollar controls.
    SamplePage(name: "tag", face: nil, points: 21, dark: false, cell: CGSize(width: 340, height: 112), columns: 3, samples: [
        .init("$1.50ea - CAD", [1.5], .cad), .init("$5each - AUD", [5], .aud), .init("$5.99ea: CAD", [5.99], .cad), .init("$5.50ea (C$)", [5.5], .cad),
        .init("$5.50ea (CA$)", [5.5], .cad), .init("$1.50ea CAD to $2.50ea", [1.5, 2.5], .cad), .init("$1.50ea • CAD", [1.5], .cad), .init("$1.50ea CAD", [1.5], .cad),
        .init("$5each AUD", [5], .aud), .init("$10OFF CAD", [10], .cad), .init("$1.2mn-$1.5mn CAD", [1200000, 1500000], .cad), .init("$1.50ea to $2.50ea CAD", [1.5, 2.5], .cad),
        .init("C$1.50ea to $2.50ea", [1.5, 2.5], .cad), .init("CAD $5, $10", [5, 10], .cad), .init("$9.99/mo - MXN", []), .init("$5 / NZD", []),
        .init("$1.50ea - USD", [1.5]), .init("$5.99ea: USD", [5.99]), .init("$1.50ea USD to $2.50ea", [1.5, 2.5]), .init("$1.50ea to $2.50ea", [1.5, 2.5]),
        .init("$24.99 US / $34.99 CAN", [24.99])]),
    SamplePage(name: "not a price", face: nil, points: 19, dark: false, cell: CGSize(width: 260, height: 84), columns: 4, samples: [
        .init("10:30 PM", []), .init("2026-12-23", []), .init("Order 8731", []), .init("4.7 (3,942)", []),
        .init("v1.2.3", []), .init("$PATH", []), .init("$BTC", []), .init("(512) 555-0147", []),
        .init("12.5%", []), .init("16 GB", []), .init("Size 10.5", []), .init("Page 3 of 12", []),
        .init("1080p", []), .init("SKU 19.99T", []), .init("echo $1", []), .init("5 stars", [])]),
]

/// Draws one page, reads it as the app does and scores the labels it would show.
func score(_ page: SamplePage, scale: CGFloat, note: (String) -> Void = { _ in }) throws -> SampleScore {
    let rows = (page.samples.count + page.columns - 1) / page.columns
    let size = CGSize(width: CGFloat(page.columns) * page.cell.width, height: CGFloat(rows) * page.cell.height + 20)
    let ink = page.dark ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.08, alpha: 1)
    func area(_ i: Int) -> CGRect {
        CGRect(x: CGFloat(i % page.columns) * page.cell.width, y: size.height - CGFloat(i / page.columns + 1) * page.cell.height, width: page.cell.width, height: page.cell.height)
    }
    let image = canvas(size, scale: scale) {
        (page.dark ? NSColor(white: 0.09, alpha: 1) : NSColor.white).setFill(); CGRect(origin: .zero, size: size).fill()
        for (i, sample) in page.samples.enumerated() {
            let p = CGPoint(x: area(i).minX + 24, y: area(i).minY + page.cell.height * 0.4)
            if let draw = sample.draw { draw(p, page.points, ink) } else { words(sample.text, p, page.points, ink, face: page.face) }
        }
    }
    let bounds = CGRect(origin: .zero, size: size)
    let scan = try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: size, grid: PixelGrid(image))
    let quote = Quote(rates: [.usd: 50_000, .eur: 46_000, .gbp: 39_000, .cad: 69_000, .aud: 76_000, .chf: 44_000, .jpy: 7_500_000], received: Date())
    let shown = Badge.layout(scan, quote, in: bounds).compactMap { $0.anchor }
    var total = SampleScore()
    for (i, sample) in page.samples.enumerated() {
        func inside(_ p: Price) -> Bool { area(i).contains(CGPoint(x: p.rect.midX, y: p.rect.midY)) }
        let labels = shown.filter(inside)
        let sound = labels.allSatisfy { $0.currency == sample.fiat && (sample.want + sample.allow).contains($0.amount) }
        let full = sample.want.allSatisfy { v in labels.contains { $0.amount == v } }
        let result = !sound ? "WRONG" : full ? "right" : "missed"
        if !sound { total.wrong += 1 } else if full { total.right += 1 } else { total.missed += 1 }
        note("\(result)\t\(page.name)\t\(Int(scale))x\t\(sample.text)\twant \(sample.want)\tlabels \(labels.map { $0.amount })\tread \(scan.prices.filter(inside).map { $0.amount })")
    }
    return total
}

/// 128 samples at Retina and standard scale. No label may show a wrong value.
/// The floors sit a little under the measured scores, because recognition can
/// differ between macOS versions.
func checkSamples() throws {
    var parts = [String]()
    for (scale, floor) in [(2, 93), (1, 84)] as [(CGFloat, Int)] {
        var all = SampleScore()
        for page in samplePages {
            let s = try score(page, scale: scale) { if $0.hasPrefix("WRONG") { print($0) } }
            all.right += s.right; all.wrong += s.wrong; all.missed += s.missed
        }
        check(all.wrong == 0, "wrong label in the price samples at \(Int(scale))x: \(all.wrong)")
        check(all.right >= floor, "price samples at \(Int(scale))x: \(all.right) right, expected at least \(floor)")
        parts.append("\(Int(scale))x \(all.right) right, \(all.wrong) wrong, \(all.missed) missed")
    }
    print("PASS: \(samplePages.reduce(0) { $0 + $1.samples.count }) printed price samples; " + parts.joined(separator: "; "))
}

import CoreGraphics
import CoreVideo
import Foundation
import Vision

// Stores print "$23.92" as a large 23 and a small raised 92 with no decimal
// point, and cross out old prices with a line that hides the point. Text
// recognition returns "$2392" and "$12999" for those. The characters cannot
// tell the two apart, so look at the shape of the ink under the price.
// Pixels are read in place while the frame is being recognized, never kept.
final class PixelGrid {
    let width: Int, height: Int
    private let rowBytes: Int
    private let base: UnsafeRawPointer
    private let release: () -> Void
    init?(_ buffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA, !CVPixelBufferIsPlanar(buffer),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        guard let raw = CVPixelBufferGetBaseAddress(buffer) else {
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly); return nil
        }
        width = CVPixelBufferGetWidth(buffer); height = CVPixelBufferGetHeight(buffer)
        rowBytes = CVPixelBufferGetBytesPerRow(buffer); base = UnsafeRawPointer(raw)
        release = { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    }
    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 16384, h <= 16384 else { return nil }
        let storage = UnsafeMutableRawPointer.allocate(byteCount: w * h * 4, alignment: 16)
        storage.initializeMemory(as: UInt8.self, repeating: 255, count: w * h * 4)
        guard let ctx = CGContext(data: storage, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            storage.deallocate(); return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        width = w; height = h; rowBytes = w * 4; base = UnsafeRawPointer(storage)
        release = { storage.deallocate() }
    }
    deinit { release() }
    @inline(__always) private func pixel(_ x: Int, _ y: Int) -> UInt32 {
        base.loadUnaligned(fromByteOffset: y * rowBytes + x * 4, as: UInt32.self) & 0x00ff_ffff
    }

    struct Shape: Equatable {
        var readable = false
        var struck = false
        /// The currency sign plus the full-height digits that follow it.
        var leading = 0
        /// True when at least one full-height digit precedes the raised run.
        var leadingTall = false
        /// Estimated small raised characters directly after those digits; -1 if raised glyphs appear elsewhere.
        var raised = 0
        /// How far the hue of the first glyph is from the rest, 0 to 510. Gray on black is 0.
        var tint = 0
        var indistinctSign = false
        /// Pixel boxes of the full-height digits and of the raised run, and the paper color around them.
        var wholeBox: Box?
        var raisedBox: Box?
        var raisedHeight = 0
        /// The currency sign is itself small and raised to the top of the digits, as stores print it.
        var smallSign = false
        /// Height of the raised digits against the full-height ones, and the width of their strokes against
        /// the strokes of the full-height ones, both in thousandths. Smaller type has thinner strokes.
        var ratio = 0
        var stroke = 0
        var paper = [255, 255, 255]
    }
    struct Box: Equatable { var x0: Int, y0: Int, x1: Int, y1: Int }
    // A still page is scanned many times. Remember the second reading by a
    // hash of the pixels it was made from: digits only, in memory only.
    private static let lock = NSLock()
    private static var readings = [UInt64: String]()
    func second(_ parts: [Box], paper: [Int]) -> String? {
        var hash: UInt64 = 0xcbf29ce484222325
        @inline(__always) func mix(_ v: UInt64) { hash = (hash ^ v) &* 0x100000001b3 }
        for box in parts {
            guard box.x0 >= 0, box.y0 >= 0, box.x1 < width, box.y1 < height, box.x1 >= box.x0, box.y1 >= box.y0 else { return nil }
            mix(UInt64(box.x1 - box.x0)); mix(UInt64(box.y1 - box.y0))
            for y in box.y0...box.y1 { for x in box.x0...box.x1 { mix(UInt64(pixel(x, y))) } }
        }
        for v in paper { mix(UInt64(truncatingIfNeeded: v)) }
        PixelGrid.lock.lock(); let known = PixelGrid.readings[hash]; PixelGrid.lock.unlock()
        if let known { return known.isEmpty ? nil : known }
        let fresh = redrawn(parts, paper: paper).flatMap(Reader.reread) ?? ""
        PixelGrid.lock.lock()
        if PixelGrid.readings.count >= 512 { PixelGrid.readings.removeAll(keepingCapacity: true) }
        PixelGrid.readings[hash] = fresh
        PixelGrid.lock.unlock()
        return fresh.isEmpty ? nil : fresh
    }
    /// The two parts of a raised-cents price redrawn side by side at one
    /// height on plain paper, so they can be read again without the mixed
    /// sizes that make recognition confuse 8 with 3 and 7 with 1.
    func redrawn(_ parts: [Box], paper: [Int]) -> CGImage? {
        let tall = 44, pad = 22, gap = 40
        var widths = [Int]()
        for box in parts {
            let w = box.x1 - box.x0 + 1, h = box.y1 - box.y0 + 1
            guard box.x0 >= 0, box.y0 >= 0, box.x1 < width, box.y1 < height, w >= 2, h >= 5, w <= 1200, h <= 480 else { return nil }
            widths.append(max(2, Int((Double(w) * Double(tall) / Double(h)).rounded())))
        }
        let total = widths.reduce(0, +) + gap * (parts.count - 1) + 2 * pad
        guard total <= 4096, paper.count == 3,
              let ctx = CGContext(data: nil, width: total, height: tall + 2 * pad, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(red: CGFloat(paper[0]) / 255, green: CGFloat(paper[1]) / 255, blue: CGFloat(paper[2]) / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: total, height: tall + 2 * pad))
        ctx.interpolationQuality = .high
        var x = pad
        for (box, scaled) in zip(parts, widths) {
            let w = box.x1 - box.x0 + 1, h = box.y1 - box.y0 + 1
            var bytes = [UInt8](repeating: 255, count: w * h * 4)
            bytes.withUnsafeMutableBytes { out in
                for row in 0..<h {
                    out.baseAddress!.advanced(by: row * w * 4).copyMemory(from: base.advanced(by: (box.y0 + row) * rowBytes + box.x0 * 4), byteCount: w * 4)
                }
            }
            guard let provider = CGDataProvider(data: Data(bytes) as CFData),
                  let piece = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
            ctx.draw(piece, in: CGRect(x: x, y: pad, width: scaled, height: tall))
            x += scaled + gap
        }
        return ctx.makeImage()
    }
    /// Measure only continuous blank rectangles, never jumping across a mark.
    /// The OCR engine can omit entire lines. Keep geometry, not frame pixels.
    func air(around rect:CGRect, size:CGSize, numericRuns:[Bool]? = nil, dollarRuns:[Bool]? = nil) -> Air? {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1,
              rect.width > 0, rect.height > 0, CGRect(origin:.zero,size:size).contains(rect),
              rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else {return nil}
        let sx = CGFloat(width)/size.width, sy = CGFloat(height)/size.height
        guard sx > 0, sy > 0, sx <= 8, sy <= 8 else {return nil}
        let core = rect.integral
        let x0 = max(0,Int(floor(core.minX*sx))), x1 = min(width,Int(ceil(core.maxX*sx)))
        let y0 = max(0,Int(floor((size.height-core.maxY)*sy))), y1 = min(height,Int(ceil((size.height-core.minY)*sy)))
        guard x1-x0 >= 3, y1-y0 >= 3 else {return nil}
        @inline(__always) func same(_ a:UInt32,_ b:UInt32) -> Bool {
            // Allow small rendering noise on an otherwise flat background.
            abs(Int(a >> 16)-Int(b >> 16)) <= 16 && abs(Int((a >> 8)&255)-Int((b >> 8)&255)) <= 16 && abs(Int(a&255)-Int(b&255)) <= 16
        }
        // A strip is measured from its first pixel to the first non-paper row
        // (or column). Do not infer that stray ink belongs to the price.
        func rows(_ start:Int,_ step:Int,_ x:Range<Int>,_ n:Int,_ color:UInt32? = nil) -> Int {
            guard start >= 0, start < height, !x.isEmpty else {return 0}
            let paper = color ?? pixel(x.lowerBound,start)
            for i in 0..<n {
                let y = start+i*step
                guard y >= 0, y < height else {return i}
                for j in x where !same(pixel(j,y),paper) {return i}
            }
            return n
        }
        func columns(_ start:Int,_ step:Int,_ y:Range<Int>,_ color:UInt32? = nil) -> Int {
            guard start >= 0, start < width, !y.isEmpty else {return 0}
            let paper = color ?? pixel(start,y.lowerBound), n = Int(170*sx)
            for i in 0..<n {
                let x = start+i*step
                guard x >= 0, x < width else {return i}
                for j in y where !same(pixel(x,j),paper) {return i}
            }
            return n
        }
        let bandLeft = max(0,Int(floor((rect.midX-Air.halfWidth)*sx)))
        let bandRight = min(width,Int(ceil((rect.midX+Air.halfWidth)*sx)))
        let wide = bandLeft..<bandRight
        // Leave an unpainted gap even if Vision clipped the price glyphs.
        let topEdge = max(0,Int(floor((size.height-core.maxY-Air.gap)*sy)))
        let bottomEdge = min(height,Int(ceil((size.height-core.minY+Air.gap)*sy)))
        let above = rows(topEdge-1,-1,wide,Int(40*sy)), below = rows(bottomEdge,1,wide,Int(40*sy))
        let pad = Int(ceil(Air.pad(rect.height)*sy))
        let tall = max(0,y0-pad)..<min(height,y1+pad)
        let sideEdge = min(width,Int(ceil((core.maxX+Air.gap)*sx)))
        let right = columns(sideEdge,1,tall)
        // For replacement mode require a continuous paper border separating
        // the amount from adjoining words on all four edges. First extend
        // vertically over the amount width, then horizontally at that height.
        var mask = CGRect.null
        var digitHeight: CGFloat?, exactHeight: CGFloat?
        let paper = pixel(x0,y0)
        if rows(y0,1,x0..<x1,1,paper) == 1, rows(y1-1,-1,x0..<x1,1,paper) == 1,
           columns(x0,1,y0..<y1,paper) > 0, columns(x1-1,-1,y0..<y1,paper) > 0 {
            let t = rows(y0-1,-1,x0..<x1,pad,paper), b = rows(y1,1,x0..<x1,pad,paper)
            let span = (y0-t)..<(y1+b)
            let l = columns(x0-1,-1,span,paper), r = columns(x1,1,span,paper)
            let lo = ceil(CGFloat(x0-l)/sx), hi = floor(CGFloat(x1+r)/sx)
            let bottom = ceil(size.height-CGFloat(y1+b)/sy), top = floor(size.height-CGFloat(y0-t)/sy)
            mask = CGRect(x:lo,y:bottom,width:hi-lo,height:top-bottom)
            // Measure the median height of full-size ink runs, not the OCR
            // line box. Ignore isolated dots, commas, raised cents and noise.
            if x1-x0 <= 2400, y1-y0 <= 480 {
                var heights = [Int](), tops = [Int](), starts = [Int](), ends = [Int]()
                var start = y1, end = y0, first = x1
                for x in x0..<x1 {
                    var blank = true
                    for y in y0..<y1 {
                        let p = pixel(x,y)
                        if abs(Int(p>>16)-Int(paper>>16)) > 64 || abs(Int((p>>8)&255)-Int((paper>>8)&255)) > 64 || abs(Int(p&255)-Int(paper&255)) > 64 {
                            blank = false; first = min(first,x); start = min(start,y); end = max(end,y)
                        }
                    }
                    if blank && start <= end {
                        heights.append(end-start+1); tops.append(start);starts.append(first);ends.append(x)
                        start = y1; end = y0;first = x1
                    }
                }
                // Strict replacement: map each printed run to a recognized
                // character. Never use currency signs, punctuation, adjacent
                // words or the tallest run as a proxy for the digit height.
                if let dollarRuns, dollarRuns.count == heights.count, !heights.isEmpty {
                    let digits = dollarRuns.indices.filter{dollarRuns[$0]}
                    let sorted = digits.map{heights[$0]}.sorted()
                    if let lo = sorted.first,let hi = sorted.last,let i = digits.first,
                       lo >= 6, hi-lo <= max(1,hi/10),
                       digits.allSatisfy({abs(tops[$0]-tops[i]) <= max(1,hi/10)}),
                       zip(starts.dropFirst(),ends).allSatisfy({$0-$1 <= max(2,hi*3/4)}),
                       heights.allSatisfy({$0 <= hi*3/2}),
                       starts[0]-x0 <= hi, x1-ends.last! <= hi, y1-y0 <= hi*2 {
                        exactHeight = CGFloat(sorted[(sorted.count-1)/2])/sy
                    }
                }
                if let numericRuns {
                    // Do not take a majority vote across CHF / USD letters.
                    // If glyphs touch or split, the mapping is not reliable.
                    heights = heights.count == numericRuns.count ? zip(heights,numericRuns).compactMap{$1 ? $0 : nil} : []
                }
                let tallest = heights.max() ?? 0
                let body = heights.filter { $0 >= 6 && $0*10 >= tallest*7 }.sorted()
                // A sign alone is not evidence of digit size. Require at
                // least two compatible runs and a majority at this height.
                if body.count >= 2 {
                    let middle = body[(body.count-1)/2]
                    let peers = body.filter {abs($0-middle) <= max(1,middle/8)}
                    if peers.count >= 2 && peers.count*2 > body.count {digitHeight = CGFloat(middle)/sy}
                }
            }
        }
        return Air(rect:rect,below:size.height-CGFloat(bottomEdge+below)/sy,
                   above:size.height-CGFloat(topEdge-above)/sy,maskBounds:mask,
                   right:CGFloat(sideEdge+right)/sx,digitHeight:digitHeight,exactHeight:exactHeight)
    }
    /// rect is in display points with a lower-left origin; size is the display size in points.
    /// characters: how many characters recognition reported in the box, when the last one is a digit or a letter.
    /// signFirst: recognition reported a currency sign as the first character.
    func shape(of rect: CGRect, size: CGSize, characters: Int = 0, signFirst: Bool = false) -> Shape {
        var shape = Shape()
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return shape }
        let sx = CGFloat(width) / size.width, sy = CGFloat(height) / size.height
        // Recognition boxes can be a few points loose or tight. Read a wider
        // strip so no glyph of this price is cut, then keep the glyphs whose
        // centers fall inside the box. The rest belong to the next word.
        let margin = max(4, rect.height / 2)
        let left = max(0, Int(floor((rect.minX - margin) * sx))), right = min(width, Int(ceil((rect.maxX + margin) * sx)))
        let top = max(0, Int(floor((size.height - rect.maxY - 1) * sy))), bottom = min(height, Int(ceil((size.height - rect.minY + 1) * sy)))
        let w = right - left, h = bottom - top
        guard w >= 6, h >= 6, w <= 2400, h <= 480 else { return shape }
        let inner0 = max(0, Int(floor(rect.minX * sx)) - left), inner1 = min(w - 1, Int(ceil(rect.maxX * sx)) - 1 - left)
        guard inner1 - inner0 >= 5 else { return shape }
        // Ink is whatever differs from the surrounding paper in any channel,
        // so yellow on white counts as much as black on white.
        var cells = [UInt32](repeating: 0, count: w * h)
        var edges = [[Int]](repeating: [], count: 3)
        for y in 0..<h {
            for x in 0..<w {
                let v = pixel(left + x, top + y)
                cells[y * w + x] = v
                if y == 0 || y == h - 1 || x == 0 || x == w - 1 {
                    edges[0].append(Int(v >> 16)); edges[1].append(Int((v >> 8) & 255)); edges[2].append(Int(v & 255))
                }
            }
        }
        let paper = edges.map { $0.sorted()[$0.count / 2] }
        @inline(__always) func distance(_ v: UInt32) -> Int {
            max(abs(Int(v >> 16) - paper[0]), abs(Int((v >> 8) & 255) - paper[1]), abs(Int(v & 255) - paper[2]))
        }
        var contrast = 0
        for y in 0..<h { for x in inner0...inner1 { contrast = max(contrast, distance(cells[y * w + x])) } }
        guard contrast >= 40 else { return shape }
        let cut = max(20, contrast * 45 / 100)
        var ink = [Bool](repeating: false, count: w * h)
        for i in cells.indices { ink[i] = distance(cells[i]) >= cut }
        // Ink extent of the price itself, before removing any rule.
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in inner0...inner1 where ink[y * w + x] { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 - x0 >= 5, y1 - y0 >= 5 else { return shape }
        shape.readable = true
        let span = x1 - x0 + 1
        // A horizontal rule across most of the price is a strike-through in
        // the middle band, an underline or border elsewhere. One digit's bar
        // cannot span four fifths of a price that also has a currency sign.
        var rules = [Int]()
        for y in y0...y1 {
            var best = 0, run = 0
            for x in x0...x1 { if ink[y * w + x] { run += 1; best = max(best, run) } else { run = 0 } }
            if best * 5 >= span * 4 { rules.append(y) }
        }
        if !rules.isEmpty {
            // Measure the band on the glyphs alone, without the rules.
            var gy0 = h, gy1 = -1
            for y in y0...y1 where !rules.contains(y) {
                var count = 0
                for x in x0...x1 where ink[y * w + x] { count += 1 }
                if count > 0 { gy0 = min(gy0, y); gy1 = max(gy1, y) }
            }
            guard gy1 > gy0 else { shape.struck = true; return shape }
            let tall = gy1 - gy0 + 1
            if rules.contains(where: { $0 >= gy0 + tall / 4 && $0 <= gy1 - tall / 4 }) { shape.struck = true; return shape }
            for y in rules { for x in 0..<w { ink[y * w + x] = false } }
        }
        struct Glyph { var a: Int, b: Int, top: Int, bottom: Int; var height: Int { bottom - top + 1 }; var width: Int { b - a + 1 } }
        var glyphs = [Glyph]()
        var open: Glyph?
        for x in 0..<w {
            var t = -1, b = -1
            for y in 0..<h where ink[y * w + x] { if t < 0 { t = y }; b = y }
            if t >= 0 {
                if var g = open { g.b = x; g.top = min(g.top, t); g.bottom = max(g.bottom, b); open = g }
                else { open = Glyph(a: x, b: x, top: t, bottom: b) }
            } else if let g = open { glyphs.append(g); open = nil }
        }
        if let g = open { glyphs.append(g) }
        // Glyphs just right of the box. Recognition sometimes reports only the
        // large digits and leaves the raised ones out of the box.
        let after = glyphs.filter { ($0.a + $0.b) > 2 * inner1 + 1 }
        glyphs = glyphs.filter { ($0.a + $0.b) >= 2 * inner0 - 1 && ($0.a + $0.b) <= 2 * inner1 + 1 }
        // A star, flag or coin drawn beside a number can be recognized as a
        // currency sign. A real sign is printed in the same hue as its digits.
        if glyphs.count >= 2 {
            // A tiny letter S and a dollar sign can get identical readings
            // from both recognizers. Require a distinct vertical extent when
            // there are too few pixels to resolve the stroke through the S.
            let sign = glyphs[0], digits = glyphs.dropFirst()
            if signFirst, sign.height < 9, let top = digits.map({$0.top}).min(), let bottom = digits.map({$0.bottom}).max() {
                shape.indistinctSign = sign.top >= top && sign.bottom <= bottom && sign.height*4 >= (bottom-top+1)*3
            }
            func hue(_ range: ClosedRange<Int>) -> (Int, Int)? {
                var r = 0, g = 0, b = 0, n = 0
                for y in 0..<h { for x in range where ink[y * w + x] {
                    let v = cells[y * w + x]; r += Int(v >> 16); g += Int((v >> 8) & 255); b += Int(v & 255); n += 1
                } }
                return n == 0 ? nil : ((r - g) / n, (g - b) / n)
            }
            if let sign = hue(glyphs[0].a...glyphs[0].b), let rest = hue(glyphs[1].a...glyphs[glyphs.count - 1].b) {
                shape.tint = abs(sign.0 - rest.0) + abs(sign.1 - rest.1)
            }
        }
        // A currency sign can be taller than the digits (Verdana, Tahoma,
        // Menlo), which would make every digit look short. When each
        // character is its own glyph and all the digits match in height and
        // sit on one line, take the scale and the baseline from the digits.
        // Never otherwise: a sign that touches the first digit forms one
        // glyph, and leaving it out would leave out the main figures.
        var body = glyphs
        if signFirst, glyphs.count >= 2, characters == glyphs.count {
            let rest = glyphs.dropFirst()
            let most = rest.map { $0.height }.max()!, least = rest.map { $0.height }.min()!
            let low = rest.map { $0.bottom }.max()!, high = rest.map { $0.bottom }.min()!
            if glyphs[0].height > most, least * 5 >= most * 4, (low - high) * 5 <= most { body = Array(rest) }
        }
        guard let full = body.map({ $0.height }).max(), full >= 6 else { return shape }
        func tall(_ g: Glyph) -> Bool { g.height * 5 >= full * 4 }
        let tallOnes = body.filter(tall)
        guard !tallOnes.isEmpty else { return shape }
        let baseline = tallOnes.map { $0.bottom }.sorted()[tallOnes.count / 2]
        // Raised cents are set against the top of the price. Old-style
        // figures look raised from below, because 3, 4, 5, 7 and 9 hang under
        // the line, but the short 0, 1 and 2 stop far below the top of the
        // currency sign. Lowercase letters do the same.
        let capTop = min(signFirst ? glyphs[0].top : h, tallOnes.map { $0.top }.min()!)
        func atTop(_ y: Int) -> Bool { (y - capTop) * 5 <= full }
        if signFirst, glyphs.count >= 2 {
            let sign = glyphs[0], digits = glyphs.dropFirst()
            let high = digits.map { $0.height }.max()!
            let big = digits.filter { $0.height * 5 >= high * 4 }
            let digitTop = big.map { $0.top }.sorted()[big.count / 2], digitBottom = big.map { $0.bottom }.sorted()[big.count / 2]
            // A sign on the baseline, or as tall as the digits, is not the store pattern.
            shape.smallSign = sign.height * 20 <= high * 17 && digitBottom - sign.bottom >= max(2, high / 8) && abs(sign.top - digitTop) * 5 <= high
        }
        // Small, set against the top and lifted off the baseline. Lowercase
        // letters, periods and commas sit on the baseline.
        func raised(_ g: Glyph) -> Bool {
            g.height * 4 <= full * 3 && g.height * 10 >= full * 3 && (baseline - g.bottom) * 5 >= full && atTop(g.top)
        }
        // Lowest ink in a range of columns, or nil if there are fewer than two inked columns.
        func lowest(_ columns: ClosedRange<Int>) -> Int? {
            var low = -1, high = h, inked = 0
            for x in columns { var any = false; for y in 0..<h where ink[y * w + x] { low = max(low, y); high = min(high, y); any = true }; if any { inked += 1 } }
            return inked >= 2 && atTop(high) ? low : nil
        }
        let lift = max(2, full / 5)
        var unknown = false
        // Ink that starts right after the box and never comes down to the
        // baseline: raised characters that recognition left out or misread.
        if let last = glyphs.last, let next = after.first, next.a - last.b <= max(2, full * 3 / 10) {
            // A glyph that straddles the edge of the box has a large digit in its left part.
            let from = next.a >= inner1 - 1 ? next.a : max(last.b + 1, inner1 + 2)
            if from <= next.b, let low = lowest(from...next.b), baseline - low >= lift { unknown = true }
        }
        // Small digits can touch the large one before them and form a single
        // glyph. The last character cell of a plain price reaches the baseline.
        if characters >= 3, let first = glyphs.first, let last = glyphs.last {
            let cell = Double(last.b - first.a + 1) / Double(characters)
            let from = max(first.a, last.b - Int(cell.rounded()) + 1)
            if cell >= 2, let low = lowest(from...last.b), baseline - low >= lift { unknown = true }
            // Recognition can also drop characters, which makes the cell too
            // wide. Measure how far the price runs at its right end without
            // touching the baseline. The top of a 7 is under half the height.
            // The stroke of a 7 slopes down to the line; raised digits stay
            // well above it for the whole run.
            var length = 0, highest = h, deepest = -1
            var x = last.b
            let stop = glyphs.count > 1 ? glyphs[1].a : first.a
            while x >= stop {
                var low = -1
                for y in 0..<h where ink[y * w + x] { low = max(low, y); highest = min(highest, y) }
                if low >= 0 && baseline - low < lift { break }
                deepest = max(deepest, low)
                length += 1; x -= 1
            }
            if length >= max(4, full / 2), atTop(highest), (baseline - deepest) * 10 >= full * 3 + 10 { unknown = true }
        }
        // Expected: a currency sign of any size, full-height digits, then
        // possibly a raised run. Anything after that run is a neighbor.
        var i = min(1, glyphs.count)
        while i < glyphs.count, tall(glyphs[i]) { i += 1 }
        shape.leading = i
        var j = i
        while j < glyphs.count, raised(glyphs[j]) { j += 1 }
        let run = glyphs[i..<j]
        guard !run.isEmpty else {
            // A raised glyph anywhere else is a layout this reader does not know.
            if unknown || glyphs.dropFirst().contains(where: raised) { shape.raised = -1 }
            return shape
        }
        shape.leadingTall = i > 1
        // Two small digits can touch. Estimate characters from the digit
        // width of the main figures scaled to the smaller height.
        let small = run.map { $0.height }.max()!
        let widest = glyphs[1..<i].map { $0.width }.max() ?? run.map { $0.width }.min()!
        let unit = max(2, Double(widest) * Double(small) / Double(full))
        shape.raised = run.reduce(0) { $0 + max(1, Int((Double($1.width) / unit).rounded())) }
        shape.paper = paper; shape.raisedHeight = small
        // Ink area over the number of strokes crossed, across and down.
        func weight(_ part: ArraySlice<Glyph>) -> Double {
            var area = 0.0, crossings = 0
            for g in part {
                for y in g.top...g.bottom {
                    var on = false
                    for x in g.a...g.b {
                        let d = distance(cells[y * w + x]), k = ink[y * w + x]
                        if d * 2 >= cut { area += min(1, Double(d) / Double(contrast)) }
                        if k && !on { crossings += 1 }; on = k
                    }
                }
                for x in g.a...g.b {
                    var on = false
                    for y in g.top...g.bottom { let k = ink[y * w + x]; if k && !on { crossings += 1 }; on = k }
                }
            }
            return crossings == 0 ? 0 : area / Double(crossings)
        }
        let high = glyphs[1..<i].map { $0.height }.max() ?? 0
        if high > 0 {
            shape.ratio = small * 1000 / high
            let thick = weight(glyphs[1..<i])
            if thick > 0 { shape.stroke = Int((weight(run) / thick * 1000).rounded()) }
        }
        func box(_ part: ArraySlice<Glyph>) -> Box? {
            guard let a = part.first?.a, let b = part.last?.b, let t = part.map({ $0.top }).min(), let u = part.map({ $0.bottom }).max() else { return nil }
            return Box(x0: left + a, y0: top + t, x1: left + b, y1: top + u)
        }
        shape.wholeBox = box(glyphs[1..<i]); shape.raisedBox = box(run)
        return shape
    }
}

extension Reader {
    enum Print: Equatable { case plain, cents(Double), withheld }
    private static let bareWhole = try! NSRegularExpression(pattern: #"^[$€£]\h?([0-9]{3,7})$"#)
    /// Decide how a recognized amount was actually printed. Fail closed.
    static func printed(_ text: Substring, _ currency: Fiat, _ rect: CGRect, attached: Int = 0, in grid: PixelGrid?, size: CGSize) -> Print {
        guard let grid else { return .plain }
        let s = String(text)
        let bare = !(s.contains(".") || s.contains(","))
        let shape = grid.shape(of: rect, size: size, characters: bare && (s.last.map { $0.isNumber || $0.isLetter } ?? false) ? s.filter { !$0.isWhitespace }.count : 0,
                               signFirst: s.first.map { "$€£¥￥".contains($0) } ?? false)
        guard shape.readable else { return .plain }
        // A crossed-out price is not the price, and its decimal point may be hidden.
        if shape.struck || (s.first == "$" && shape.indistinctSign) { return .withheld }
        // A colored icon read as the currency sign is not a price at all.
        if let first = text.first, "$€£¥￥".contains(first), shape.tint >= 90 { return .withheld }
        // With a recognized separator the value does not depend on the layout.
        if !bare { return .plain }
        // Recognition reads small raised digits as quotes, degree signs and
        // asterisks, so a mark after a whole amount may be its cents.
        if attached > 0 { return .withheld }
        guard shape.raised != 0 else { return .plain }
        guard currency != .jpy, let hit = bareWhole.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let span = Range(hit.range(at: 1), in: s) else { return .withheld }
        let digits = s[span]
        // Exactly what stores print: a small raised currency sign, the whole
        // part at full height, two raised digits.
        guard shape.smallSign, shape.raised == 2, shape.leadingTall, shape.leading == digits.count - 1,
              let whole = Double(digits.dropLast(2)), let part = Double(digits.suffix(2)) else { return .withheld }
        // Raised cents are smaller type: shorter and with thinner strokes.
        // Old-style figures only look raised. 3, 4, 5, 7 and 9 hang below
        // the line and 0, 1 and 2 are short, so "$320" has the outline of
        // $3 with a raised 20, but every digit has the same stroke.
        let lookalike = digits.suffix(2).allSatisfy { "012".contains($0) } && digits.dropLast(2).contains { "34579".contains($0) }
        guard shape.ratio > 0, shape.ratio <= (lookalike ? 600 : 620), shape.stroke > 0, shape.stroke <= (lookalike ? 700 : 740) else { return .withheld }
        // Small raised digits beside large ones are where recognition errs:
        // 8 becomes 3, 7 becomes 1. Read both parts again, alone and at one
        // size, and show the value only when the two readings agree.
        // Below eight pixels of height even the second reading is unreliable.
        guard shape.raisedHeight >= 8, let wholeBox = shape.wholeBox, let raisedBox = shape.raisedBox,
              grid.second([wholeBox, raisedBox], paper: shape.paper) == String(digits) else { return .withheld }
        let value = (whole * 100 + part) / 100
        return value > 0 ? .cents(value) : .withheld
    }
    /// The digits in a redrawn price, left to right. Nil unless every character is a digit or a space.
    static func reread(_ image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = false; request.recognitionLanguages = ["en-US"]
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil, let found = request.results, !found.isEmpty else { return nil }
        let text = found.sorted { $0.boundingBox.minX < $1.boundingBox.minX }.compactMap { $0.topCandidates(1).first?.string }.joined()
        guard text.allSatisfy({ $0 == " " || ("0"..."9").contains($0) }) else { return nil }
        return text.filter { $0 != " " }
    }
}

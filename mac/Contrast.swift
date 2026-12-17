import Foundation

// A single transient brightness grid per display. The capture queue writes it;
// the overlay reads the latest one, even if OCR has no new prices to publish.
// No frame buffer crosses to the UI or waits in a backlog of main-queue tasks.
final class LabelLighting: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: LightGrid?
    private var dirty = false

    func replace(_ grid: LightGrid?) {
        lock.withLock { latest = grid; dirty = true }
    }
    func current(onlyIfChanged: Bool) -> LightGrid? {
        lock.withLock {
            if onlyIfChanged && !dirty { return nil }
            dirty = false
            return latest
        }
    }
}

struct LightGrid: Sendable {
    private let columns: Int, rows: Int
    private let sx: CGFloat, sy: CGFloat
    private let levels: [UInt8]

    // Caller has checked packed BGRA layout, buffer size and row stride and
    // holds a read lock. Use sRGB relative luminance, not average channel value.
    init(base: UnsafeRawPointer, width: Int, height: Int, strideBytes: Int, size: CGSize) {
        columns = (width + 3) / 4; rows = (height + 3) / 4
        sx = CGFloat(width) / size.width / 4; sy = CGFloat(height) / size.height / 4
        let linear = LabelColors.linear
        var values = [UInt8](repeating: 0, count: columns * rows)
        var i = 0
        for y in stride(from: 0, to: height, by: 4) {
            let lines = min(4, height - y)
            for x in stride(from: 0, to: width, by: 4) {
                let span = min(4, width - x)
                // Box-filter each RGB channel before measuring luminance.
                // One repeating dot or thin rule must not alias to a full tile.
                // At most 16 * 255 per channel, safely inside UInt16.
                var total = SIMD4<UInt16>.zero
                if span == 4 {
                    var sum = SIMD16<UInt16>.zero
                    for dy in 0..<lines {
                        let offset = (y + dy) * strideBytes + x * 4
                        let row = base.loadUnaligned(fromByteOffset: offset, as: SIMD16<UInt8>.self)
                        sum &+= SIMD16<UInt16>(truncatingIfNeeded: row)
                    }
                    let pairs = sum.lowHalf &+ sum.highHalf
                    total = pairs.lowHalf &+ pairs.highHalf
                } else {
                    // The last column need not have four pixels or any padding.
                    for dy in 0..<lines {
                        for dx in 0..<span {
                            let offset = (y + dy) * strideBytes + (x + dx) * 4
                            let pixel = base.loadUnaligned(fromByteOffset: offset, as: SIMD4<UInt8>.self)
                            total &+= SIMD4<UInt16>(truncatingIfNeeded: pixel)
                        }
                    }
                }
                let count = span * lines
                let red = (Int(total[2]) + count/2) / count
                let green = (Int(total[1]) + count/2) / count
                let blue = (Int(total[0]) + count/2) / count
                let light = 0.2126 * linear[red] + 0.7152 * linear[green] + 0.0722 * linear[blue]
                values[i] = UInt8((light * 255).rounded()); i += 1
            }
        }
        levels = values
    }

    // Measure the actual badge footprint in display-local coordinates, not
    // the whole window, the original text alone, or the Mac's appearance.
    func luminance(behind rect: CGRect, displayHeight: CGFloat, previouslyLight: Bool?) -> Double {
        let left = min(columns-1, max(0, Int(floor(rect.minX * sx))))
        let right = min(columns, max(left+1, Int(ceil(rect.maxX * sx))))
        let top = min(rows-1, max(0, Int(floor((displayHeight - rect.maxY) * sy))))
        let bottom = min(rows, max(top+1, Int(ceil((displayHeight - rect.minY) * sy))))
        var histogram = [Int](repeating: 0, count: 256)
        for y in top..<bottom {
            for x in left..<right {
                histogram[Int(levels[y*columns+x])] += 1
            }
        }
        // Median rejects scattered lettering. On a two-tone boundary, require
        // a clear majority before reversing an existing highlight.
        let percentile = previouslyLight.map { $0 ? 41 : 59 } ?? 50
        var rank = (right - left) * (bottom - top) * percentile / 100
        for level in histogram.indices {
            rank -= histogram[level]
            if rank < 0 { return Double(level) / 255 }
        }
        return 0
    }
}

extension LabelColors {
    // The original pair has a 16.4:1 text ratio. Keep custom pairs when
    // legible, swap polarity locally, never write the result to preferences.
    func adapted(to level: Double, previouslyLight: Bool?, previous: LabelColors? = nil) -> LabelColors {
        // The two default highlights have equal contrast at L = 0.165.
        // Use a dead band so small shifts on middle gray don't flash.
        let threshold = previouslyLight.map { $0 ? 0.205 : 0.13 } ?? 0.165
        let light = level < threshold
        let high = Self.luminance(highlight) > Self.luminance(text)
        let proposed = high == light ? self : LabelColors(text: highlight, highlight: text)
        // Don't alternate between custom and fallback colors at the 3:1
        // boundary. After falling back, wait for a clear margin to return.
        let recovering = previous != nil && previous != proposed && previouslyLight == light
        let minimum = recovering ? 3.5 : 3.0
        if proposed.contrast >= 7 && Self.ratio(Self.luminance(proposed.highlight), level) >= minimum {
            return proposed
        }
        let base = Self.original
        return light ? LabelColors(text: base.highlight, highlight: base.text) : base
    }
    var lightHighlight: Bool { Self.luminance(highlight) > Self.luminance(text) }
}

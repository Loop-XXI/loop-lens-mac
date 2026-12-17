import AppKit

struct Badge: Equatable {
    let text: String
    let rect: CGRect
    let fontSize: CGFloat
    var anchor:Price?
    var matched = false, condensed = false
    var strictStyle:PriceStyle?
    let coversPrice:Bool
    init(text:String,rect:CGRect,fontSize:CGFloat,coversPrice:Bool = false) {
        self.text = text;self.rect = rect;self.fontSize = fontSize;self.coversPrice = coversPrice
    }
    static func font(_ size:CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize:size,weight:.semibold) }
    // Vision often measures a comma, a currency sign and a plain number
    // at slightly different heights. Align comparable prices on one row.
    private static func row(_ price: Price, in scan: Scan) -> CGRect {
        let source = price.rect
        var low = source.minY, high = source.maxY
        for p in scan.prices {
            let r = p.rect, small = min(source.height, r.height)
            guard max(source.height, r.height) <= 1.45 * small,
                  abs(r.midY - source.midY) <= min(6, small * 0.26),
                  abs(r.midX - source.midX) <= 720 else {continue}
            low = min(low,r.minY);high = max(high,r.maxY)
        }
        return CGRect(x:source.minX,y:low,width:source.width,height:high-low)
    }
    /// Everything a label for this price may not cover: every other line of
    /// text, and on its own line the words and amounts beside it.
    private static func obstacles(for price:Price, in scan:Scan) -> [CGRect] {
        let source = price.rect
        func area(_ r:CGRect) -> CGFloat {r.width*r.height}
        // The line this price was read from, and the box of the price itself.
        func own(_ r:CGRect) -> Bool {
            let o = r.intersection(source)
            return !o.isNull && o.height >= 0.6*source.height && o.width >= 0.6*source.width
        }
        // Words recognition boxed together with the price, such as "/mo".
        func mine(_ r:CGRect) -> Bool {
            let o = r.intersection(source)
            return !o.isNull && (area(o) >= 0.5*area(r) || area(o) >= 0.8*area(source))
        }
        return scan.lines.filter{!own($0)} + (scan.text+scan.withheld).filter{!mine($0)}
    }
    // Fit one mask around the complete OCR box. Adjacent prices on the same
    // line divide the space between them, even when the sats text is longer.
    private static func mask(_ price:Price, text:String, scan:Scan, bounds:CGRect) -> Badge? {
        let space = scan.air.first {$0.rect == price.rect}
        let source = (space == nil ? row(price,in:scan) : price.rect).intersection(bounds)
        guard !source.isNull,!source.isEmpty else {return nil}
        var left = bounds.minX, right = bounds.maxX, bottom = bounds.minY, top = bounds.maxY
        for other in scan.prices where other != price {
            let b = other.rect
            if b.maxY > source.minY && b.minY < source.maxY {
                if b.minX >= source.maxX {right = min(right,floor((source.maxX+b.minX)/2))}
                if b.maxX <= source.minX {left = max(left,ceil((source.minX+b.maxX)/2))}
            } else if b.maxX > source.minX-40 && b.minX < source.maxX+40 {
                if b.minY >= source.maxY {top = min(top,floor((source.maxY+b.minY)/2))}
                if b.maxY <= source.minY {bottom = max(bottom,ceil((source.minY+b.maxY)/2))}
            }
        }
        // Words are a hard edge: the mask stops short of them.
        let blocks = obstacles(for:price,in:scan)
        for b in blocks {
            if b.maxY > source.minY+1 && b.minY < source.maxY-1 {
                if b.midX >= source.maxX {right = min(right,floor(b.minX)-1)}
                else if b.midX <= source.minX {left = max(left,ceil(b.maxX)+1)}
            } else if b.maxX > source.minX-40 && b.minX < source.maxX+40 {
                if b.minY >= source.maxY-1 {top = min(top,floor(b.minY)-1)}
                if b.maxY <= source.minY+1 {bottom = max(bottom,ceil(b.maxY)+1)}
            }
        }
        let interior = source.integral.intersection(bounds)
        let pad = space == nil ? min(9,max(3,ceil(source.height*0.16))) : Air.pad(source.height)
        guard right > left, top > bottom else {return nil}
        var area = CGRect(x:left,y:bottom,width:right-left,height:top-bottom)
        if let space {area = area.intersection(space.maskBounds)}
        guard !area.isEmpty, area.contains(interior) else {return nil}
        let required = interior.insetBy(dx:-pad,dy:-pad).intersection(area)
        let initial: CGFloat = source.height >= 24 ? 17 : (source.height >= 17 ? 14 : 12)
        var selected:Badge?
        for size in stride(from:initial,through:10,by:-1) {
            let measured = (text as NSString).size(withAttributes:[.font:font(size)])
            let w = min(area.width,max(required.width,ceil(measured.width)+10))
            let h = min(area.height,max(required.height,ceil(measured.height)+4))
            let x = min(max(round(required.midX-w/2),area.minX),area.maxX-w)
            let y = min(max(round(required.midY-h/2),area.minY),area.maxY-h)
            let rect = CGRect(x:x,y:y,width:w,height:h).union(required).intersection(bounds)
            selected = Badge(text:text,rect:rect,fontSize:size,coversPrice:true)
            if measured.width+8 <= rect.width && measured.height+2 <= rect.height {break}
        }
        // Show the count only where it fits without covering other text and
        // without being pressed flat. Otherwise the price stays as printed.
        guard let mask = selected, !blocks.contains(where:{$0.intersects(mask.rect.insetBy(dx:0.5,dy:0.5))}) else {return nil}
        let needed = (text as NSString).size(withAttributes:[.font:font(mask.fontSize)])
        guard mask.rect.width-4 >= needed.width*0.7, mask.rect.height-1 >= needed.height*0.7 else {return nil}
        return mask
    }
    // Use the same Core Text glyph bounds for sizing and drawing. In this
    // mode there is no rescaling, truncation or abbreviation of the value.
    static func line(_ text:String, _ size:CGFloat, _ color:NSColor = .labelColor, condensed:Bool = false) -> CTLine {
        let face = condensed ? NSFont.systemFont(ofSize:size,weight:.semibold,width:.condensed) : font(size)
        return CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[.font:face,.foregroundColor:color]))
    }
    static func matchedFont(_ height:CGFloat, condensed:Bool = false) -> CGFloat {
        var size = height / 0.72
        for _ in 0..<2 {
            let h = CTLineGetBoundsWithOptions(line("0",size,condensed:condensed),.useGlyphPathBounds).height
            if h > 0 {size *= height/h}
        }
        return size
    }
    private static func replacement(_ price:Price, _ text:String, _ scan:Scan, _ bounds:CGRect, _ space:Air?) -> Badge? {
        guard let space, let height = space.digitHeight, (6...120).contains(height),
              !space.maskBounds.isEmpty, bounds.contains(price.rect) else {return nil}
        let source = price.rect.integral
        for narrow in [false,true] {
            let size = matchedFont(height,condensed:narrow)
            let ink = CTLineGetBoundsWithOptions(line(text,size,condensed:narrow),.useGlyphPathBounds)
            guard !ink.isEmpty else {return nil}
            var area = bounds.intersection(space.maskBounds)
            let w = max(source.width,ceil(ink.width)+6), h = max(source.height,ceil(ink.height)+3)
            let blocks = scan.text + scan.withheld + obstacles(for:price,in:scan) + scan.prices.filter{$0 != price}.map{$0.rect}
            // Bias toward free paper on the opposite side of an adjacent word.
            for block in blocks where block.maxY > source.minY && block.minY < source.maxY {
                if block.minX >= source.maxX {area.size.width = min(area.width,floor(block.minX)-area.minX)}
                else if block.maxX <= source.minX {
                    let trim = max(0,ceil(block.maxX)-area.minX)
                    area.origin.x += trim;area.size.width -= trim
                } else {return nil}
            }
            guard area.contains(source), area.width >= w, area.height >= h else {continue}
            let x = max(area.minX,min(round(source.midX-w/2),area.maxX-w))
            let y = max(area.minY,min(round(source.midY-h/2),area.maxY-h))
            let r = CGRect(x:x,y:y,width:w,height:h)
            guard area.contains(r), r.contains(source),
                  !blocks.contains(where:{$0.intersects(r)}) else {continue}
            var item = Badge(text:text,rect:r,fontSize:size,coversPrice:true)
            item.matched = true;item.condensed = narrow
            return item
        }
        return nil
    }
    // Only the original integral OCR price box may change. Prefer the full
    // label. Tighter faces keep each digit at the measured ink height; the
    // compact presentation omits grouping and the estimate prefix, not digits.
    enum PriceStyle:CaseIterable {case regular, narrow, compressed, compact
        var width:NSFont.Width {
            switch self { case .regular:return .standard;case .narrow:return .condensed;default:return .compressed }
        }
        func face(_ size:CGFloat) -> NSFont { .systemFont(ofSize:size,weight:.medium,width:width) }
        func line(_ text:String,_ size:CGFloat,_ color:NSColor) -> CTLine {
            let str = NSMutableAttributedString(string:text,attributes:[.font:face(size),.foregroundColor:color])
            if self == .compact, let space = text.lastIndex(of:" ") {
                let suffix = NSRange(space...,in:text)
                str.addAttribute(.font,value:face(max(10,size*0.62)),range:suffix)
            }
            return CTLineCreateWithAttributedString(str)
        }
    }
    static func priceBox(_ r:CGRect, text:String, height:CGFloat) -> Badge? {
        guard (8...120).contains(height), r.width > 0, r.height > 0 else {return nil}
        for style in PriceStyle.allCases {
            let value = style == .compact ? text.replacingOccurrences(of:"≈ ",with:"").replacingOccurrences(of:",",with:"") : text
            var size = height/0.72
            for _ in 0..<2 {
                let h = CTLineGetBoundsWithOptions(style.line("0",size,.black),.useGlyphPathBounds).height
                guard h > 0 else {return nil};size *= height/h
            }
            let ink = CTLineGetBoundsWithOptions(style.line(value,size,.black),.useGlyphPathBounds)
            guard !ink.isEmpty,ink.width+2 <= r.width, ink.height+2 <= r.height else {continue}
            var badge = Badge(text:value,rect:r,fontSize:size,coversPrice:true)
            badge.strictStyle = style;badge.matched = true;return badge
        }
        return nil
    }
    static func layout(_ scan:Scan, _ quote:Quote?, in bounds:CGRect, cover:Bool = false, sameSize:Bool = false, priceOnly:Bool = false) -> [Badge] {
        guard let quote,quote.valid(),!bounds.isEmpty else {return []}
        var result: [Badge] = []
        func append(_ badge:Badge, for price:Price) {
            var pinned = badge; pinned.anchor = price;result.append(pinned)
        }
        for price in scan.prices.sorted(by: {$0.rect.height > $1.rect.height}) {
            if result.count == 96 {break} // Bound window allocation on pathological tables.
            guard let text = price.label(quote) else {continue}
            let space = scan.air.first {$0.rect == price.rect}
            if scan.requiresClearance && space == nil {continue}
            if priceOnly {
                let r = price.rect.integral
                guard price.currency == .usd, scan.requiresClearance,
                      let space, let height = space.exactHeight,
                      bounds.contains(r), space.maskBounds.contains(r),
                      !(scan.text+scan.withheld).contains(where:{$0.intersects(r)}),
                      !obstacles(for:price,in:scan).contains(where:{$0.intersects(r)}),
                      !scan.prices.contains(where:{$0 != price && $0.rect.intersects(r)}),
                      !result.contains(where:{$0.rect.intersects(r)}),
                      let item = priceBox(r,text:text,height:height) else {continue}
                append(item,for:price);continue
            }
            if cover || sameSize {
                if let item = sameSize ? replacement(price,text,scan,bounds,space) : mask(price,text:text,scan:scan,bounds:bounds),
                   !scan.prices.contains(where:{$0 != price && $0.rect.intersects(item.rect)}),
                   !result.contains(where:{$0.rect.intersects(item.rect)}) {append(item,for:price)}
                continue
            }
            let source = price.rect
            // Split the free space *before* placing either neighbor. Two centered
            // labels can collide even when there is ample space on the outside.
            var left = bounds.minX, right = bounds.maxX
            for other in scan.prices where other != price {
                let b = other.rect
                guard b.maxY>source.minY && b.minY<source.maxY else {continue}
                if b.minX>=source.maxX {right = min(right,floor((source.maxX+b.minX)/2)-1)}
                if b.maxX<=source.minX {left = max(left,ceil((source.minX+b.maxX)/2)+1)}
            }
            let baseline = row(price,in:scan)
            let compact = source.height < 24 && scan.prices.contains { other in
                let dy = abs(source.midY - other.rect.midY)
                return dy > 10 && dy <= 56 && abs(source.midX-other.rect.midX) <= 4
            }
            let initial: CGFloat = compact ? 12 : (baseline.height >= 24 ? 15 : (baseline.height >= 17 ? 13 : 12))
            let amounts = scan.withheld + scan.prices.filter{$0 != price}.map{$0.rect}
            var fallback: Badge?
            let blocks = obstacles(for:price,in:scan)
            for size in stride(from:initial, through:10, by:-1) {
                let measured = (text as NSString).size(withAttributes:[.font:font(size)])
                // At the smallest font only, use the same bounded horizontal
                // fitting as draw(). Never abbreviate or squash a full count flat.
                let natural = ceil(measured.width)+14
                let w = size == 10 ? min(natural,right-left) : natural
                guard w <= right-left,w-4 >= measured.width*0.8 else {continue}
                let h = ceil(measured.height) + (compact ? 3 : 5)
                let y = floor(baseline.minY - (space == nil ? (compact ? 0 : 1) : Air.gap) - h)
                let x = max(left,min(round(source.midX - w/2),right-w))
                let r = CGRect(x:x,y:y,width:w,height:h)
                guard bounds.contains(r), !scan.prices.contains(where:{$0.rect.intersects(r)}),
                      !result.contains(where:{$0.rect.insetBy(dx:-1,dy:-1).intersects(r)}) else {continue}
                // A label is shown only in clear space. It never covers other text.
                guard !blocks.contains(where:{$0.intersects(r)}) else {continue}
                if let space {
                    guard r.minX >= source.midX-Air.halfWidth, r.maxX <= source.midX+Air.halfWidth,
                          r.maxY <= floor(source.minY)-Air.gap, r.minY >= space.below,
                          !amounts.contains(where:{$0.intersects(r.insetBy(dx:-24,dy:0))}) else {continue}
                }
                fallback = Badge(text:text,rect:r,fontSize:size)
                break
            }
            // With no room below (stores set a second price or a title directly
            // under the first), use empty space above the price, or beside it
            // when the price ends its row. Both need blank pixels, not only the
            // absence of recognized text, and neither may sit where it would
            // read as the label of another amount.

            if fallback == nil, let space {
                for size in stride(from:initial, through:10, by:-1) {
                    let measured = (text as NSString).size(withAttributes:[.font:font(size)])
                    let natural = ceil(measured.width)+14
                    let w = size == 10 ? min(natural,right-left) : natural
                    guard w <= right-left,w-4 >= measured.width*0.8 else {continue}
                    let h = ceil(measured.height) + (compact ? 3 : 5)
                    let y = ceil(baseline.maxY + Air.gap)
                    let x = max(left,min(round(source.midX - w/2),right-w))
                    let r = CGRect(x:x,y:y,width:w,height:h)
                    guard bounds.contains(r), !scan.prices.contains(where:{$0.rect.intersects(r)}),
                          !result.contains(where:{$0.rect.insetBy(dx:-1,dy:-1).intersects(r)}),
                          r.minX >= source.midX-Air.halfWidth, r.maxX <= source.midX+Air.halfWidth,
                          r.maxY+4 <= space.above,
                          // Keep clear air above as well. A label pressed against the
                          // line over it would read as that line's label.
                          !blocks.contains(where:{$0.intersects(CGRect(x:r.minX,y:r.minY,width:r.width,height:h+4))}),
                          // Labels normally sit under a price. A label in that place
                          // under another amount, shown or withheld, would read as its value.
                          !amounts.contains(where:{
                              $0.minY >= r.maxY-1.5 && $0.minY-r.maxY <= h+2 && $0.maxX > r.minX-20 && $0.minX < r.maxX+20}) else {continue}
                    fallback = Badge(text:text,rect:r,fontSize:size)
                    break
                }
            }
            if fallback == nil, let space {
                for size in stride(from:initial, through:10, by:-1) {
                    let measured = (text as NSString).size(withAttributes:[.font:font(size)])
                    let w = ceil(measured.width)+14, h = ceil(measured.height) + (compact ? 3 : 5)
                    guard h <= source.height+2*Air.pad(source.height), space.right >= ceil(source.maxX)+6+w+4 else {continue}
                    let r = CGRect(x:ceil(source.maxX)+6,y:round(source.midY-h/2),width:w,height:h)
                    guard bounds.contains(r), !scan.prices.contains(where:{$0.rect.intersects(r)}),
                          r.minY >= floor(source.minY)-Air.pad(source.height),
                          r.maxY <= ceil(source.maxY)+Air.pad(source.height),
                          !result.contains(where:{$0.rect.insetBy(dx:-1,dy:-1).intersects(r)}),
                          !blocks.contains(where:{$0.intersects(r.insetBy(dx:-4,dy:0))}),
                          // Nothing else on this row within reach: the label must read as this price's.
                          !(amounts+blocks).contains(where:{$0.maxY > r.minY && $0.minY < r.maxY && $0.minX >= r.maxX && $0.minX-r.maxX < 24}) else {continue}
                    fallback = Badge(text:text,rect:r,fontSize:size)
                    break
                }
            }
            if let item = fallback {append(item,for:price)}
        }
        // Use a common width and axis only when a repeated price column
        // has space. Do not expand into an adjacent price or text column.
        // A wider, realigned panel would leave the rectangle just verified.
        if scan.requiresClearance || !scan.air.isEmpty {return result}
        let originals = result
        for (i, item) in originals.enumerated() {
            guard let a = item.anchor, a.rect.height < 24 else {continue}
            let column = originals.filter { other in
                guard let b = other.anchor else {return false}
                return abs(a.rect.midX-b.rect.midX) <= 3 && abs(a.rect.height-b.rect.height) <= 6 &&
                       abs(a.rect.midY-b.rect.midY) < 440 && abs(item.rect.width-other.rect.width) <= 20
            }
            guard column.count >= 3 else {continue}
            let axis = column.map{$0.rect.midX}.sorted()[column.count/2]
            let width = column.map{$0.rect.width}.max()!
            var rect = item.rect;rect.origin.x = round(axis-width/2);rect.size.width = width
            guard bounds.contains(rect), !cover || rect.contains(a.rect),
                  !scan.prices.contains(where:{$0 != a && $0.rect.intersects(rect)}),
                  !obstacles(for:a,in:scan).contains(where:{$0.intersects(rect)}),
                  !result.contains(where:{$0.anchor != a && $0.rect.intersects(rect)}) else {continue}
            var aligned = Badge(text:item.text,rect:rect,fontSize:item.fontSize,coversPrice:cover)
            aligned.anchor = a; result[i] = aligned
        }
        return result
    }
    func draw(colors:LabelColors = .original) {
        NSGraphicsContext.saveGraphicsState();defer {NSGraphicsContext.restoreGraphicsState()}
        NSBezierPath(rect:rect).addClip()
        if matched {
            guard let ctx = NSGraphicsContext.current?.cgContext else {return}
            let line = strictStyle?.line(text,fontSize,LabelColors.color(colors.text)) ?? Self.line(text,fontSize,LabelColors.color(colors.text),condensed:condensed)
            let ink = CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
            guard ink.width+2 <= rect.width, ink.height+1 <= rect.height else {return}
            LabelColors.color(colors.highlight).setFill(); rect.fill()
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x:rect.midX-ink.midX,y:rect.midY-ink.midY)
            CTLineDraw(line,ctx);return
        }
        let shape = coversPrice ? NSBezierPath(rect:rect) : NSBezierPath(roundedRect:rect,xRadius:6,yRadius:6)
        // Keep the measured contrast independent of whatever is underneath.
        LabelColors.color(colors.highlight).setFill();shape.fill()
        LabelColors.color(colors.text).withAlphaComponent(0.32).setStroke(); shape.lineWidth = 0.7; shape.stroke()
        let style:[NSAttributedString.Key:Any] = [.font:Self.font(fontSize),.foregroundColor:LabelColors.color(colors.text)]
        let s = text as NSString, measured = s.size(withAttributes:style)
        NSGraphicsContext.saveGraphicsState();defer {NSGraphicsContext.restoreGraphicsState()}
        guard let context = NSGraphicsContext.current?.cgContext else {return}
        context.translateBy(x:rect.midX,y:rect.midY)
        context.scaleBy(x:min(1,max(1,rect.width-4)/measured.width),y:min(1,max(1,rect.height-1)/measured.height))
        s.draw(at:NSPoint(x:-measured.width/2,y:-measured.height/2),withAttributes:style)
    }
}

final class LabelView: NSView {
    var colors:LabelColors = .original {didSet {if colors != oldValue {needsDisplay = true}}}
    var badge:Badge? {didSet {if oldValue != badge {needsDisplay = true}}}
    override var isOpaque:Bool {false}
    override func draw(_ dirtyRect:NSRect) {
        dirtyRect.intersection(bounds).fill(using:.clear)
        guard let badge else {return}
        var local = Badge(text:badge.text,rect:bounds,fontSize:badge.fontSize,coversPrice:badge.coversPrice)
        local.strictStyle = badge.strictStyle;local.matched = badge.matched;local.condensed = badge.condensed;local.draw(colors:colors)
    }
}

@MainActor final class PricePanel {
    let window:NSPanel
    let view:LabelView
    var lastLight: Bool?
    init() {
        let small = CGRect(x:0,y:0,width:1,height:1)
        window = NSPanel(contentRect:small,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isFloatingPanel = true; window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
        window.level = .statusBar; window.isOpaque = false; window.backgroundColor = .clear
        window.hasShadow = false;window.ignoresMouseEvents = true; window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        view = LabelView(frame:small);window.contentView = view
    }
    func place(_ badge:Badge, origin:CGPoint) {
        let frame = badge.rect.offsetBy(dx:origin.x,dy:origin.y)
        if let old = view.badge, old.coversPrice != badge.coversPrice ||
            abs(old.rect.midX - badge.rect.midX) > 4 || abs(old.rect.midY - badge.rect.midY) > 4 {
            lastLight = nil
        }
        if window.frame != frame {window.setFrame(frame,display:false)}
        view.badge = badge
    }
    #if OFFLINE_FIXTURE
    private(set) var presented = false
    func show() {presented = true}
    func hide() {presented = false;view.badge = nil;lastLight = nil}
    #else
    var presented:Bool {window.isVisible}
    func show() {
        // Both placements are click-through. Pointer movement is not a price edit.
        if !window.isVisible {window.orderFrontRegardless()}
    }
    func hide() {
        if window.isVisible {window.orderOut(nil)}
        view.badge = nil; lastLight = nil
    }
    #endif
}

@MainActor final class Overlay {
    let frame:CGRect
    private(set) var panels:[PricePanel] = []
    private var scan = Scan()
    private var used = 0
    private var cover = false, sameSize = false, priceOnly = false
    let lighting = LabelLighting()
    private var automatic = true
    private var colors = LabelColors.original
    func setColors(_ next:LabelColors) {
        colors = next
        for panel in panels { panel.lastLight = nil }
        refreshContrast(force: true)
    }
    func setAutomatic(_ enabled: Bool) {
        automatic = enabled
        for panel in panels { panel.lastLight = nil }
        refreshContrast(force: true)
    }
    func refreshContrast(force: Bool = false) {
        guard used > 0 else { return }
        let grid = automatic ? lighting.current(onlyIfChanged: !force) : nil
        if !force && grid == nil { return }
        for panel in panels.prefix(used) {
            guard let badge = panel.view.badge else { continue }
            var resolved = colors
            if let grid {
                let level = grid.luminance(behind: badge.rect, displayHeight: frame.height, previouslyLight: panel.lastLight)
                resolved = colors.adapted(to: level, previouslyLight: panel.lastLight, previous: panel.view.colors)
                panel.lastLight = resolved.lightHighlight
            }
            if panel.view.colors != resolved { panel.view.colors = resolved }
        }
    }
    func setCover(_ enabled:Bool,quote:Quote?,sameSize:Bool = false,priceOnly:Bool = false) {
        cover = enabled;self.sameSize = enabled && sameSize;self.priceOnly = priceOnly;priceChanged(quote)
    }
    init(frame:NSRect) {self.frame = frame}
    func set(_ fresh:Scan, quote:Quote?) {
        // A different reading of an unchanged glyph may move its rectangle by
        // two horizontal points. Use the existing anchor only for the same amount/currency.
        // Actual source edits/moves have already cleared the old reading.
        var next = fresh
        for i in next.prices.indices where !fresh.requiresClearance {
            let p = next.prices[i], r = p.rect
            if let old = scan.prices.first(where: {
                let b = $0.rect
                return $0.amount == p.amount && $0.currency == p.currency &&
                    abs(b.minX-r.minX) <= 2.5 && abs(b.minY-r.minY) <= 1.5 &&
                    abs(b.maxX-r.maxX) <= 2.5 && abs(b.maxY-r.maxY) <= 1.5
            }) {next.prices[i] = old}
        }
        scan = next;priceChanged(quote)
    }
    func priceChanged(_ quote:Quote?) {
        let bounds = CGRect(origin:.zero,size:frame.size)
        var layout = Badge.layout(scan,quote,in:bounds,cover:cover,sameSize:sameSize,priceOnly:priceOnly)
        // Recalculating a common baseline after one OCR box disappears can
        // shift every neighbor. Keep only safe, genuinely unchanged anchors.
        for i in layout.indices where !scan.requiresClearance && scan.air.isEmpty && !sameSize && !priceOnly {
            let item = layout[i]
            guard let price = item.anchor,
                  let previous = panels.lazy.compactMap({$0.view.badge}).first(where:{
                      $0.anchor == price && $0.coversPrice == item.coversPrice && $0.text == item.text
                  }), previous.rect != item.rect,
                  abs(previous.rect.midX-item.rect.midX) <= 6,
                  abs(previous.rect.midY-item.rect.midY) <= 8,
                  !scan.prices.contains(where:{$0 != price && previous.rect.intersects($0.rect)}),
                  !scan.lines.contains(where:{!$0.intersects(price.rect) && !$0.intersects(item.rect) && previous.rect.intersects($0)}),
                  !layout.contains(where:{$0.anchor != price && $0.rect.intersects(previous.rect)}) else {continue}
            layout[i] = previous
        }
        while panels.count < layout.count {
            let panel = PricePanel();panel.view.colors = colors;panels.append(panel)
        }
        // Reuse the same native panel for a surviving label instead of
        // shuffling it through a missing neighbor when OCR order changes.
        var assignments = Array<PricePanel?>(repeating:nil,count:layout.count)
        var spare = panels
        for (i,badge) in layout.enumerated() {
            if let j = spare.firstIndex(where: { panel in
                guard let old = panel.view.badge else {return false}
                return old.coversPrice == badge.coversPrice && abs(old.rect.midX-badge.rect.midX) <= 5 && abs(old.rect.midY-badge.rect.midY) <= 8
            }) { assignments[i] = spare.remove(at:j) }
        }
        for i in assignments.indices where assignments[i] == nil {assignments[i] = spare.removeFirst()}
        panels = assignments.compactMap{$0} + spare
        for (i,badge) in layout.enumerated() {panels[i].place(badge,origin:frame.origin)}
        if used > layout.count {for i in layout.count..<used {panels[i].hide()}}
        used = layout.count
        refreshContrast(force: true)
        for panel in panels.prefix(used) { panel.show() }
    }
    func clear() {set(Scan(),quote:nil)}
}

import AppKit
import Vision

@MainActor func checkReplacement() throws {
    let domain = "com.loopxxi.lens.tests."+UUID().uuidString
    let defaults = UserDefaults(suiteName:domain)!
    defer {defaults.removePersistentDomain(forName:domain)}
    var pickers = [String]()
    let preference = CoverPreference(defaults:defaults), palette = ColorPreferences(defaults:defaults,present:{pickers.append($0.title)})
    let menu = NSMenu();menu.addItem(preference.strictItem);menu.addItem(preference.menuItem);menu.addItem(preference.matchItem)
    var toggles = 0
    let settings = LensSettings(preference,palette) {toggles += 1}
    func sync() {settings.update("Loop Lens is off","Show Sats",shortcut:true)}
    preference.onChange = {_ in sync()};sync()
    palette.onChange = {_ in sync()};palette.onContrastChange = {_ in sync()}
    func selected(_ index:Int) -> Bool {
        settings.placements.filter{$0.state == .on}.map{$0.tag} == [index]
    }
    func click(_ index:Int) {
        let b = settings.placements[index];_ = NSApp.sendAction(b.action!,to:b.target,from:b)
    }
    check(selected(0) && settings.window == nil,"new app defaults to below")
    check(settings.placements.map{$0.title} == ["Below Price","Cover Fiat Prices","Replace at Same Size","Price Only (Same Size)"],"all placement names visible")
    for index in [1,2,0,2] {
        click(index)
        check(selected(index) && CoverPreference(defaults:defaults).mode.rawValue == index,"settings placement retained")
    }
    click(3);click(3)
    check(preference.priceOnly && preference.strictItem.state == .on && selected(3) && CoverPreference(defaults:defaults).priceOnly,"repeat selection does not toggle off")
    menu.performActionForItem(at:0)
    check(selected(2) && !CoverPreference(defaults:defaults).priceOnly && preference.matchItem.state == .on,"menu restores previous placement")
    click(3);click(1)
    check(!preference.priceOnly && selected(1) && preference.menuItem.state == .on && preference.matchItem.state == .off,"cover directly replaces strict")
    menu.performActionForItem(at:1);check(selected(0),"menu check off updates window")
    menu.performActionForItem(at:1);check(selected(1),"menu check on updates window")
    click(0);check(preference.menuItem.state == .off && !CoverPreference(defaults:defaults).enabled,"below restores original prices")
    check(settings.paletteButtons.map{$0.title} == ["Text Color…","Highlight Color…","Restore Default Colors"],"color names mirror the menu")
    for b in settings.paletteButtons.prefix(2) {_ = NSApp.sendAction(b.action!,to:b.target,from:b)}
    check(pickers == ["Loop Lens: Text Color","Loop Lens: Highlight Color"],"settings reaches both color pickers without showing them")
    NSColorPanel.shared.setAction(nil);NSColorPanel.shared.setTarget(nil)
    defaults.set("FF0000",forKey:ColorPreferences.Part.text.rawValue);palette.reload()
    let restore = settings.paletteButtons[2];_ = NSApp.sendAction(restore.action!,to:restore.target,from:restore)
    check(palette.colors == .original && selected(0),"reset restores colors only")
    try checkUsageLayout()
    _ = NSApp.sendAction(settings.power.action!,to:settings.power.target,from:settings.power)
    check(toggles == 1 && settings.window == nil,"only explicit control triggers power")
    _ = NSApp.sendAction(settings.automatic.action!,to:settings.automatic.target,from:settings.automatic)
    check(!palette.automatic,"settings reaches shared contrast preference")
    settings.update("Allow screen access for Loop Lens","Open Screen Recording Settings…",shortcut:false)
    for view in settings.content.subviews {
        check(settings.content.bounds.contains(view.frame),"control in settings bounds")
        if let field = view as? NSTextField {check(field.intrinsicContentSize.width <= field.frame.width,"settings label fits: \(field.stringValue)")}
        if let button = view as? NSButton {check(button.intrinsicContentSize.width <= button.frame.width+2,"button fits: \(button.title)")}
    }
    let first = settings.preparedWindow()
    check(!first.isVisible && first.contentView === settings.content && first.title == "Loop Lens Settings","prepare one native window offscreen")
    check(!first.isReleasedWhenClosed && settings.preparedWindow() === first && toggles == 1,"reopen reuses one window without toggling power")
    let display = CGRect(x:0,y:0,width:1280,height:720)
    check(LensSettings.reachable(CGRect(x:40,y:20,width:566,height:590),on:[display]),"normal title bar is reachable")
    for point in [CGPoint(x:-900,y:0),CGPoint(x:1240,y:24),CGPoint(x:0,y:700),CGPoint(x:-325,y:30),CGPoint(x:120,y:-130)] {
        check(!LensSettings.reachable(CGRect(origin:point,size:first.frame.size),on:[display]),"lost and inaccessible title bars require centering")
    }
    print("PASS: Settings window reuse, misplaced window recovery, menu sync, four modes, both colors, reset, contrast, pause and bounds")
    let q = Quote(usd:100000,received:Date()), bounds = CGRect(x:0,y:0,width:640,height:180)
    let example = canvas(bounds.size) {
        NSColor.white.setFill();bounds.fill()
        centered("$12.50",.systemFont(ofSize:22,weight:.medium),.black,320,115)
        centered("$12.50 / month",.systemFont(ofSize:22,weight:.medium),.black,320,30)
        NSColor.black.setFill();CGRect(x:229,y:27,width:1,height:35).fill()
    }
    let scan = try Reader.recognize(VNImageRequestHandler(cgImage:example,options:[:]),size:bounds.size,grid:PixelGrid(example))
    let tags = Badge.layout(scan,q,in:bounds,sameSize:true)
    check(scan.prices.count == 2 && tags.count == 1 && tags[0].text == "≈ 12,500 sats" && tags[0].rect.minY > 90,"Vision replaces an isolated price and protects the crowded monthly price")
    let ambiguous = canvas(bounds.size,scale:1) {
        NSColor.white.setFill();bounds.fill();NSColor.black.setFill()
        CGRect(x:260,y:65,width:8,height:20).fill()
        for x in [275,287,299] {CGRect(x:x,y:65,width:7,height:13).fill()}
    }
    let ambiguousAir = PixelGrid(ambiguous)!.air(around:CGRect(x:255,y:60,width:60,height:32),size:bounds.size)!
    check(ambiguousAir.digitHeight == nil,"isolated tall sign is not a digit-height measurement")
    let coded = canvas(bounds.size,scale:1) {
        NSColor.white.setFill();bounds.fill();NSColor.black.setFill()
        for x in [250,260,270] {CGRect(x:x,y:65,width:7,height:20).fill()}
        for x in [287,299] {CGRect(x:x,y:65,width:7,height:13).fill()}
    }
    let grid = PixelGrid(coded)!, row = CGRect(x:245,y:60,width:70,height:32)
    check(grid.air(around:row,size:bounds.size,numericRuns:[false,false,false,true,true])?.digitHeight == 13,"CHF letters cannot set the digit height")
    check(grid.air(around:row,size:bounds.size,numericRuns:[false,false,false,true,true,true])?.digitHeight == nil,"uncertain letter mapping suppresses replacement")
    var passes = 0
    for scale:CGFloat in [1,2] {for dark in [false,true] {for pt:CGFloat in [13,17,22,32,42] {
        let font = NSFont.systemFont(ofSize:pt,weight:.medium)
        let measured = ("$12.50" as NSString).size(withAttributes:[.font:font])
        let rect = CGRect(x:floor(320-measured.width/2)-3,y:54,width:ceil(measured.width)+6,height:ceil(measured.height)+10)
        let price = Price(amount:12.50,rect:rect)
        func scan(_ tight:Bool) -> Scan {
            let img = canvas(bounds.size,scale:scale) {
                (dark ? NSColor.black : NSColor.white).setFill();bounds.fill()
                centered("$12.50",font,dark ? .white : .black,320,59)
                if tight {
                    (dark ? NSColor.white : NSColor.black).setFill()
                    for x in [rect.minX-4,rect.maxX+2] {CGRect(x:x,y:54,width:2,height:rect.height).fill()}
                }
            }
            let air = PixelGrid(img)!.air(around:rect,size:bounds.size)!
            return Scan(prices:[price],requiresClearance:true,air:[air])
        }
        let open = scan(false)
        func match(_ scan:Scan) -> [Badge] {Badge.layout(scan,q,in:bounds,cover:true,sameSize:true)}
        guard let tag = match(open).first,let height = open.air[0].digitHeight else {check(false,"open price missing at \(pt) @\(scale)");return}
        let actual = CTLineGetBoundsWithOptions(Badge.line("0",tag.fontSize,condensed:tag.condensed),.useGlyphPathBounds).height
        check(abs(height-actual) <= 0.5 && abs(height-font.capHeight) < 2.1,"digit height \(height) vs \(actual), source cap \(font.capHeight)")
        check(tag.matched && tag.text == "≈ 12,500 sats" && tag.rect.contains(rect) && open.air[0].maskBounds.contains(tag.rect),"full label within measured blank area")
        let drawn = canvas(bounds.size,scale:scale){tag.draw()}
        let bytes = drawn.dataProvider!.data!;defer {withExtendedLifetime(bytes){}};let data = CFDataGetBytePtr(bytes)!
        var ink = 0, outside = 0
        for y in 0..<drawn.height {for x in 0..<drawn.width {
            let offset = y*drawn.bytesPerRow+4*x
            if data[offset+3] != 0 {
                if data[offset] > 100 {ink += 1}
                let point = CGPoint(x:(CGFloat(x)+0.5)/scale,y:bounds.height-(CGFloat(y)+0.5)/scale)
                if !tag.rect.contains(point) {outside += 1}
            }
        }}
        check(ink > 15 && outside == 0,"rendered text and no paint outside mask")
        check(match(scan(true)).isEmpty,"unrecognized neighboring pixels block expansion")
        var blocked = open;blocked.text = [rect.insetBy(dx:1,dy:1)]
        check(match(blocked).isEmpty,"overlapping words veto replacement")
        blocked = open;blocked.air = [];check(match(blocked).isEmpty,"no clearance means no mask")
        blocked = open;blocked.air[0].digitHeight = nil;check(match(blocked).isEmpty,"no measured digits means no mask")
        check(Badge.layout(open,Quote(usd:100000,received:Date(timeIntervalSinceNow:-301)),in:bounds,sameSize:true).isEmpty,"stale rate leaves fiat")
        passes += 1
    }}}
    print("PASS: \(passes) replacement fixtures: 1x/2x light/dark, five sizes, full value, glyph height, rendered bounds, unrecognized ink, no clearance and stale rate")
}

// Reconstructed dense Usage rows, not a captured screen. Fixed example rate.
@MainActor private func checkUsageLayout() throws {
 let q=Quote(usd:100000,received:Date()),size=CGSize(width:610,height:340),bounds=CGRect(origin:.zero,size:size)
 var tested = 0, recognized = 0, placed = 0
 for scale:CGFloat in [2,1] {for dark in [false,true] {
 var avoid=[CGRect]()
 let source=canvas(size,scale:scale){
 (dark ? NSColor(white:0.13,alpha:1) : NSColor.white).setFill();bounds.fill()
 func write(_ s:String,_ pt:CGFloat,_ x:CGFloat,_ y:CGFloat, _ protect:Bool=true,_ bold:Bool=false){let a=NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:pt,weight:bold ? .semibold:.regular),.foregroundColor:dark ? NSColor.white:NSColor.black]);a.draw(at:CGPoint(x:x,y:y));if protect {avoid.append(CGRect(origin:CGPoint(x:x,y:y),size:a.size()))}}
 write("Usage",24,26,292,true,true);write("Max plan",14,510,296)
 write("Claude Duet credit",16,26,245,true,true);write("$100.36 of $500",16,26,220,false)
 write("Resets Sunday at 11:00 PM",14,26,200)
 write("Usage credits",16,26,153,true,true);write("$0",19,520,153,false);write("Available for any task.",14,26,132)
 write("Monthly spend limit",16,26,86,true,true);write("$30.32 of $300.00 this month",16,26,62,false);write("Resets on the first day of each month",14,26,42)
 write("$300.00",16,435,62,false);write("Monthly limit",14,435,42)
 }
 let scan=try Reader.recognize(VNImageRequestHandler(cgImage:source,options:[:]),size:size,grid:PixelGrid(source))
 let tags=Badge.layout(scan,q,in:bounds,priceOnly:true)
 check(!tags.isEmpty && tags.count < scan.prices.count,"must both show and decline replacements")
 recognized += scan.prices.count;placed += tags.count;tested += 1
 for t in tags {
    guard let p=t.anchor,let h=scan.air.first(where:{$0.rect==p.rect})?.exactHeight,let style=t.strictStyle else {check(false,"unmeasured price-only tag");return}
    check(t.rect == p.rect.integral && t.coversPrice && !avoid.contains(where:{$0.intersects(t.rect)}),"price box only, no next-line fallback")
    let target=CTLineGetBoundsWithOptions(style.line("0",t.fontSize,.black),.useGlyphPathBounds).height
    check(abs(h-target) < 0.5,"price-only digit height mismatch")
    func count(_ s:String)->String{s.replacingOccurrences(of:"≈ ",with:"").replacingOccurrences(of:",",with:"")}
    check(count(t.text)==count(p.label(q)!) && t.text.hasSuffix(" sats"),"all digits and unit remain intact")
    var veto=scan;veto.text.append(p.rect)
    check(!Badge.layout(veto,q,in:bounds,priceOnly:true).contains{$0.anchor==p},"colliding copy blocks price-only")
    veto=scan;veto.withheld.append(p.rect)
    check(!Badge.layout(veto,q,in:bounds,priceOnly:true).contains{$0.anchor==p},"unresolved money blocks price-only")
 }
 let paint=canvas(size,scale:scale){for t in tags{t.draw()}}
 let bytes=paint.dataProvider!.data!;defer{withExtendedLifetime(bytes){}}
 let pixels=CFDataGetBytePtr(bytes)!
 var ink=0
 for y in 0..<paint.height {for x in 0..<paint.width {
    let offset=y*paint.bytesPerRow+4*x
    let point=CGPoint(x:(CGFloat(x)+0.5)/scale,y:size.height-(CGFloat(y)+0.5)/scale)
    let inside=tags.contains{$0.rect.contains(point)}
    check(pixels[offset+3] == (inside ? 255:0),"price mask must cover every source pixel and nothing else")
    if inside && pixels[offset] > 90 {ink += 1}
 }}
 check(ink>10,"visible sats ink")
 check(Badge.layout(scan,nil,in:bounds,priceOnly:true).isEmpty,"no blind mask")
 var missing=scan;missing.air=[];check(Badge.layout(missing,q,in:bounds,priceOnly:true).isEmpty,"no unverified mask")
 }}
 check(Badge.priceBox(CGRect(x:0,y:0,width:24,height:22),text:"≈ 300,000 sats",height:12) == nil,"short price stays visible")
 print("PASS: reconstructed Usage, \(tested) light/dark 1x/2x fixtures, \(placed)/\(recognized) price-only replacements, full alpha inside and zero painted pixels outside OCR price boxes")
}

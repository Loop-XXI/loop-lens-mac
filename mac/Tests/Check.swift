import AppKit
import Vision
import CoreVideo

func check(_ good: Bool,_ message:String) {
    if !good { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8));exit(1) }
}
func canvas(_ size:CGSize,scale:CGFloat=2,draw:()->Void) -> CGImage {
    let ctx = CGContext(data:nil,width:Int(scale*size.width),height:Int(scale*size.height),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x:scale,y:scale)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:false)
    draw();NSGraphicsContext.restoreGraphicsState();return ctx.makeImage()!
}
func pixelBuffer(_ image:CGImage) -> CVPixelBuffer {
    var target:CVPixelBuffer?
    let rc = CVPixelBufferCreate(nil,image.width,image.height,kCVPixelFormatType_32BGRA,[kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&target)
    check(rc == kCVReturnSuccess,"create BGRA")
    let t = target!;CVPixelBufferLockBaseAddress(t,[]);defer{CVPixelBufferUnlockBaseAddress(t,[])}
    let ctx = CGContext(data:CVPixelBufferGetBaseAddress(t),width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(t),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height));return t
}
func centered(_ str:String,_ font:NSFont,_ color:NSColor,_ x:CGFloat,_ y:CGFloat) {
    let a = NSAttributedString(string:str,attributes:[.font:font,.foregroundColor:color]);a.draw(at:CGPoint(x:x-a.size().width/2,y:y))
}
let screen = CGSize(width:630,height:136)
func fixture(_ show:Bool, amount:String = "$100") -> CGImage {
    canvas(screen) {
        NSColor(srgbRed:0.969,green:0.971,blue:0.976,alpha:1).setFill();CGRect(origin:.zero,size:screen).fill()
        let values: [String] = show ? ["$12.50",amount,"$1,299.99"] : ["12.50","100","1,299.99"]
        for i in 0..<values.count {
            let value:String = values[i]
            let x:CGFloat = CGFloat(i)*204.0+111.0
            let dark:Bool = (i == 1)
            (dark ? NSColor(srgbRed:0.12,green:0.15,blue:0.21,alpha:1) : NSColor.white).setFill()
            NSBezierPath(roundedRect:CGRect(x:x-96,y:10,width:192,height:116),xRadius:12,yRadius:12).fill()
            centered(value,.systemFont(ofSize:31,weight:.semibold),dark ? .white : .black,x,61)
        }
    }
}
final class Delivery: @unchecked Sendable {
    let lock = NSLock();var results:[Scan]=[];let ready=DispatchSemaphore(value:0)
    func add(_ item:Scan) {lock.lock();results.append(item);lock.unlock();ready.signal()}
    func nextScan() -> Scan? {
        guard ready.wait(timeout: .now()+5) == .success else { return nil }
        lock.lock(); defer { lock.unlock() }; return results.removeFirst()
    }
    func receivedCounts() -> [Int] {lock.lock();defer{lock.unlock()};return results.map{$0.prices.count}}
    func waitPrices(_ amounts:[Double])->Bool {
        let end = DispatchTime.now()+6
        while ready.wait(timeout:end) == .success {
            lock.lock();let item=results.removeFirst();lock.unlock()
            if item.prices.map({$0.amount}).sorted() == amounts {return true}
        };return false
    }
    func wait(_ count:Int)->Bool {
        let end = DispatchTime.now()+6
        while ready.wait(timeout:end) == .success {
            lock.lock();let item = results.removeFirst();lock.unlock();if item.prices.count == count {return true}
        };return false
    }
}
@main struct Check {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        await checkSafety()
        try checkMarkets(); checkPriceForms()
        try checkNumberContext()
        try checkQuorums()
        checkGeneratedReceipts()
        checkGroupedRanges()
        checkRangeOwnership()
        checkSatoshiRounding()
        try checkContactSheet()
        try checkStorefront()
        try checkSamples()
        try checkClearance()
        try checkReplacement()
        #if OFFLINE_FIXTURE
        print("SKIP: native window presentation and global shortcut disabled for offline testing")
        #else
        checkShortcut()
        #endif
        try await checkStability()
        try await checkReadOrder()
        await checkPickup()
        await checkRotatingMotion()
        try checkSmallMoney()
        try checkPricesInLine()
        checkFaintRemoval()
        let q = Quote(usd:100000,received:Date()), bounds = CGRect(origin:.zero,size:screen)
        check(Quote.agreed([100000,100100,80000]) == 100000,"outlier")
        check(Quote.agreed([100000,100100,nil]) == 100050,"one down")
        check(Quote.agreed([nil,0,Double.nan]) == nil && Quote.agreed([1000,90000,50000]) == nil,"no reliable quote")
        check(Reader.matches("C$20 CAD, A$100, NZ$5, HK$23, 42, §150, 12% and €15").map{$0.2} == [.cad,.aud,.eur],"only explicitly supported fiat")
        check(Reader.matches("$100 $1,249.95 US$3.50 $5/mo USD 8.95").map{$0.0} == [100,1249.95,3.5,5,8.95],"mixed prices")
        check(Reader.matches("refund -$10").first?.0 == -10,"negative")
        check(Reader.matches("A $100 gift card, $20-$40").map{$0.0} == [100,20,40],"ordinary article and range")
        for invalid in ["19.999 USD", "$12.345 USD", "7.5000 USD", "12,34 USD", "10.000,50 USD", "ABC123 USD", "BTCUSD 40", "12 345.67 USD", "$1, 299.99", "$1 299.99", "£123 USD", "NZ$24", "AUS$24"] {
            check(Reader.matches(invalid).isEmpty,"never price a fragment: \(invalid)")
        }
        check(Reader.matches("Day pass - $20, 15% off - $10").map{$0.0} == [20,10],"a spaced separator in a sale title is not a refund")
        check(Reader.matches("Refund -$15 and − $8").map{$0.0} == [-15,-8],"retain attached and explicit minus signs")
        check(Reader.matches("CA$-10, A$-20.00, NZ$−9.99, CAD $-50, C$-10").map{$0.2} == [.cad,.aud,.cad,.cad],"never reinterpret a foreign refund as USD")
        check(Reader.matches("$5 $-10 $- 7.50").map{$0.0} == [5,-10,-7.5],"a second signed price is not a range")
        check(Reader.matches("100 USD - 250 USD").map{$0.0} == [100,250],"USD suffix followed by a range")
        let signed = "Café: $-19.95, USD −42.00 and ($7.50)"
        let refunds = Reader.matches(signed)
        check(refunds.map{$0.0} == [-19.95,-42,-7.5],"currency-first negative amounts")
        check(refunds.map{String(signed[$0.1])} == ["$-19.95","USD −42.00","($7.50)"],"mask uses original signed text, not a normalized offset")
        check(Reader.matches("Was $80, now $65; 1,299.99 USD; $1.2M-$1.5M").map{$0.0} == [80,65,1299.99,1200000,1500000],"sale, grouped amounts, abbreviations and range dashes")
        check(Reader.matches("$5-$100, USD 9.95, US$20, refund -$5, $5/month").map{$0.0} == [5,100,9.95,20,-5,5],"valid adjacent numbers")
        print("PASS: no partial USD or ticker matches; signed refunds and original spans")
        let desktop = CGSize(width:1440,height:900)
        let body = canvas(desktop) {
            NSColor.white.setFill();CGRect(origin:.zero,size:desktop).fill()
            centered("Total due: $100 today",.systemFont(ofSize:16),.black,720,612)
            centered("$14.95",.systemFont(ofSize:14,weight:.medium),.black,500,348)
            centered("Order 12345",.systemFont(ofSize:15),.black,950,725)
        }
        let tiny = try Reader.recognize(VNImageRequestHandler(cgImage:body,options:[:]),size:desktop)
        print("Retina inline test",tiny.prices.map{($0.amount,$0.rect.integral)})
        check(tiny.prices.map{$0.amount}.sorted() == [14.95,100],"14 and 16 pt prices")
        check(tiny.prices.contains{$0.amount == 100 && abs($0.rect.midX-733)<12 && $0.rect.width<60 && abs($0.rect.minY-612)<6},"substring not whole sentence")
        let image = fixture(true), plain = fixture(false)
        let scan = try Reader.recognize(VNImageRequestHandler(cgImage:image,options:[:]),size:screen)
        print("Vision fixture",scan.prices.map{($0.amount,$0.rect.integral)})
        check(scan.prices.map{$0.amount}.sorted() == [12.5,100,1299.99],"recognize styled screen")
        check(try Reader.recognize(VNImageRequestHandler(cgImage:plain,options:[:]),size:screen).prices.isEmpty,"numbers alone")
        check(Badge.layout(scan,nil,in:bounds).isEmpty && Badge.layout(scan,Quote(usd:100000,received:Date(timeIntervalSinceNow:-305)),in:bounds).isEmpty,"no stale or default labels")
        let labels = Badge.layout(scan,q,in:bounds).sorted{$0.rect.minX < $1.rect.minX}
        check(labels.map{$0.text} == ["≈ 12,500 sats","≈ 100,000 sats","≈ 1,299,990 sats"],"exact values, no shortening")
        for (item,price) in zip(labels,scan.prices.sorted(by:{$0.rect.minX < $1.rect.minX})) {
            check(item.rect.maxY < price.rect.minY && price.rect.minY-item.rect.maxY <= 10 && abs(item.rect.midX-price.rect.midX)<1 && bounds.contains(item.rect),"directly under, original untouched")
        }
        check(Set(labels.map{$0.rect.maxY}).count == 1 && Set(labels.map{$0.fontSize}).count == 1,"similar prices in a row share one baseline and font")
        let pair = Scan(prices:[Price(amount:10,rect:CGRect(x:235,y:68,width:30,height:16)),Price(amount:15,rect:CGRect(x:270,y:68,width:30,height:16))])
        for cover in [false,true] {
            let close = Badge.layout(pair,q,in:bounds,cover:cover).sorted{$0.rect.midX<$1.rect.midX}
            check(close.count==2 && !close[0].rect.intersects(close[1].rect),"crowded pair has two distinct badges")
            for (badge,price) in zip(close,pair.prices) {
                check(badge.rect.minX<=price.rect.midX && badge.rect.maxX>=price.rect.midX && bounds.contains(badge.rect),"label stays anchored to the right price")
                check(cover ? badge.rect.contains(price.rect) : badge.rect.maxY<=price.rect.minY,"neighbor layout respects placement")
            }
        }
        // The small live browser panel: two ranges split around a larger single price.
        let packed = Scan(prices:[Price(amount:21.99,rect:CGRect(x:45,y:63,width:52,height:13)),
            Price(amount:29.99,rect:CGRect(x:108,y:63,width:51,height:13)),
            Price(amount:100,rect:CGRect(x:200,y:55,width:78,height:27)),
            Price(amount:10,rect:CGRect(x:337,y:60,width:38,height:18)),
            Price(amount:15,rect:CGRect(x:381,y:60,width:38,height:18))])
        let slim = CGRect(x:0,y:0,width:480,height:136)
        for mode in [false,true] {
            let layout = Badge.layout(packed,Quote(usd:47851,received:Date()),in:slim,cover:mode).sorted{$0.rect.minX<$1.rect.minX}
            check(layout.count==5 && zip(layout,layout.dropFirst()).allSatisfy{$0.rect.maxX <= $1.rect.minX},"all five prices fit without overlapping in a narrow browser panel")
            for (item,price) in zip(layout,packed.prices) {
                let width = (item.text as NSString).size(withAttributes:[.font:Badge.font(item.fontSize)]).width
                check(slim.contains(item.rect) && item.rect.minX<=price.rect.midX && item.rect.maxX>=price.rect.midX && item.rect.width-4 >= width*0.8,"room for full readable count anchored to the correct price")
            }
        }
        func saleFrame(_ text:String, _ color:NSColor = .white, size:CGFloat=38) -> CGImage {
            canvas(screen) {
                NSColor.black.setFill();bounds.fill()
                centered(text,.monospacedDigitSystemFont(ofSize:size,weight:.bold),color,315,60)
            }
        }
        let ranges:[(String,[Double])] = [("$5-$100",[5,100]),("$10 $15",[10,15]),("$21.99 – $29.99",[21.99,29.99])]
        for (text,expected) in ranges {
            let read=try Reader.recognize(VNImageRequestHandler(cgImage:saleFrame(text),options:[:]),size:screen)
            let parts=read.prices.sorted{$0.rect.midX<$1.rect.midX}
            check(parts.map{$0.amount}==expected && parts[0].rect.maxX<=parts[1].rect.minX,"real Vision separates \(text) rather than masking the row with one quote")
            for cover in [false,true] {
                let tags=Badge.layout(read,q,in:bounds,cover:cover).sorted{$0.rect.midX<$1.rect.midX}
                check(tags.count==2 && !tags[0].rect.intersects(tags[1].rect),"range has two separate labels in both placements: \(text)")
                check(zip(tags,parts).allSatisfy{tag,price in tag.text==price.label(q) && (!cover || tag.rect.contains(price.rect))},"values stay with the right price")
            }
        }
        print("PASS: Vision splits joined price ranges; neighboring labels stay distinct and anchored in either placement")
        let domain = "com.loopxxi.lens.tests."+UUID().uuidString
        let prefs = UserDefaults(suiteName:domain)!
        defer {prefs.removePersistentDomain(forName:domain)}
        let preference = CoverPreference(defaults:prefs), menu = NSMenu()
        menu.addItem(preference.menuItem)
        var toggled:[Bool] = []
        preference.onChange = {toggled.append($0)}
        check(!preference.enabled && preference.menuItem.state == .off,"new install is below by default")
        menu.performActionForItem(at:0)
        check(preference.enabled && preference.menuItem.state == .on && toggled == [true],"native menu command enables cover")
        check(CoverPreference(defaults:UserDefaults(suiteName:domain)!).enabled,"setting retained")
        let masks = Badge.layout(scan,q,in:bounds,cover:preference.enabled).sorted{$0.rect.minX < $1.rect.minX}
        check(masks.count == 3 && masks.map{$0.text} == labels.map{$0.text},"cover changes placement, not value")
        for (item,price) in zip(masks,scan.prices.sorted(by:{$0.rect.minX < $1.rect.minX})) {
            check(item.coversPrice && item.rect.contains(price.rect) && bounds.contains(item.rect),"full price covered")
            let layer = canvas(item.rect.size){Badge(text:item.text,rect:CGRect(origin:.zero,size:item.rect.size),fontSize:item.fontSize,coversPrice:true).draw()}
            let data = layer.dataProvider!.data!, p = CFDataGetBytePtr(data)!
            var opaque = true
            for row in 0..<layer.height {for col in 0..<layer.width {if p[row*layer.bytesPerRow+col*4+3] != 255 {opaque = false}}}
            check(opaque,"transparent price mask pixel")
        }
        let corners = [CGRect(x:0,y:0,width:47,height:15),CGRect(x:568,y:116,width:62,height:20),CGRect(x:136,y:32,width:120,height:30),CGRect(x:259,y:32,width:62,height:29)]
        let edge = Scan(prices:corners.map{Price(amount:100,rect:$0)})
        let tiles = Badge.layout(edge,q,in:bounds,cover:true)
        check(tiles.count == 4 && corners.allSatisfy{ price in tiles.contains{bounds.contains($0.rect) && $0.rect.contains(price)}},"complete screen-edge or neighboring price cover")
        check(Badge.layout(scan,nil,in:bounds,cover:true).isEmpty,"no blind masks when rate unavailable")
        menu.performActionForItem(at:0)
        check(!preference.enabled && preference.menuItem.state == .off && toggled == [true,false],"native setting toggles back off")
        check(Badge.layout(scan,q,in:bounds,cover:preference.enabled).sorted{$0.rect.minX < $1.rect.minX} == labels,"below geometry restored after toggle")
        print("PASS: native menu on/off, fresh preference read, full alpha mask, edges, neighbors, no-rate fallback")
        let panel = PricePanel()
        panel.place(labels[1],origin:CGPoint(x:80,y:120))
        check(panel.window.frame == labels[1].rect.offsetBy(dx:80,dy:120) && panel.view.bounds.size == labels[1].rect.size,"label-sized native window follows display coordinates")
        check(panel.window.ignoresMouseEvents && !panel.window.canBecomeKey && !panel.window.isOpaque,"panel is transparent, click-through and non-key")
        for badge in [labels[1],masks[1]] {
            panel.place(badge,origin:CGPoint(x:-3000,y:-3000))
            panel.show()
            check(panel.presented && panel.window.ignoresMouseEvents,"both modes remain visible and click-through")
            panel.hide()
            check(!panel.presented && panel.view.badge == nil,"explicit removal clears each placement")
        }
        var shown:[String] = []
        let controls = ColorPreferences(defaults:prefs,present:{shown.append($0.title)})
        let settings = NSMenu();controls.add(to:settings)
        check(settings.items.map{$0.title} == ["Auto Contrast","Text Color…","Highlight Color…","Restore Default Colors"],"native color settings")
        check(controls.colors == .original && controls.colors.contrast>4.5,"original palette")
        let placement = Overlay(frame:CGRect(x:-3000,y:-3000,width:screen.width,height:screen.height))
        placement.set(scan,quote:q)
        var changes = 0
        controls.onChange = {new in changes += 1;placement.setColors(new)}
        check(controls.automatic && controls.autoItem.state == .on,"adaptive by default")
        controls.onContrastChange = {placement.setAutomatic($0)}
        settings.performActionForItem(at:0)
        check(!controls.automatic && !ColorPreferences(defaults:prefs).automatic,"manual override is persistent")
        settings.performActionForItem(at:1)
        let picker = NSColorPanel.shared
        check(shown == ["Loop Lens: Text Color"] && !picker.showsAlpha && picker.isContinuous && picker.accessoryView != nil,"text picker with preview")
        check(LabelColors.rgb(picker.color) == LabelColors.original.text,"starts at saved text color")
        func pick(_ rgb:UInt32) {
            picker.color = LabelColors.color(rgb)
            _ = NSApp.sendAction(#selector(ColorPreferences.colorChanged(_:)),to:controls,from:picker)
        }
        pick(0x152342)
        check(controls.colors == LabelColors(text:0x152342,highlight:LabelColors.original.highlight),"independent text")
        let hint = picker.accessoryView?.subviews.compactMap{$0 as? NSTextField}.first
        check(hint?.stringValue.contains("low contrast") == true,"warn when hard to read")
        settings.performActionForItem(at:2)
        check(shown.last == "Loop Lens: Highlight Color" && LabelColors.rgb(picker.color) == LabelColors.original.highlight,"initial highlight stays independent")
        pick(0xFFDA72)
        let custom = LabelColors(text:0x152342,highlight:0xFFDA72)
        check(hint?.stringValue == "Preview" && controls.colors == custom && changes == 2,"both choices live")
        check(placement.panels.count==3 && placement.panels.allSatisfy{$0.view.colors == custom},"all current prices updated")
        check(ColorPreferences(defaults:UserDefaults(suiteName:domain)!).colors == custom,"fresh read remembers both colors")
        for over in [false,true] {
            placement.setCover(over,quote:q)
            let v = placement.panels[0].view
            check(v.colors == custom && v.badge?.coversPrice == over,"kept on placement change")
            let rendered = canvas(v.bounds.size){v.draw(v.bounds)}
            let bytes = rendered.dataProvider!.data!,p = CFDataGetBytePtr(bytes)!
            var ink=0,background=0,transparent=0
            for row in 0..<rendered.height {for col in 0..<rendered.width {
                let n = row*rendered.bytesPerRow+col*4
                if p[n+3] != 255 {transparent += 1;continue}
                if p[n]<65 && p[n+1]<75 && p[n+2]>40 && p[n+2]<110 {ink += 1}
                if p[n]>230 && p[n+1]>175 && p[n+2]<160 {background += 1}
            }}
            check(ink>20 && background>100 && (!over || transparent==0),"custom text and background pixels in both modes; no transparency in cover")
        }
        placement.clear()
        menu.performActionForItem(at:0)
        settings.performActionForItem(at:3)
        check(!controls.automatic && controls.colors == .original && preference.enabled && changes==3,"reset colors, not placement")
        check(LabelColors.rgb(picker.color)==LabelColors.original.highlight,"open picker synchronized on reset")
        check(prefs.object(forKey:"satsTextRGB")==nil && prefs.object(forKey:"satsHighlightRGB")==nil,"remove saved colors on reset")
        prefs.set("INVALID",forKey:"satsTextRGB");controls.reload()
        check(controls.colors == .original,"malformed value falls back safely")
        picker.setAction(nil);picker.setTarget(nil);picker.orderOut(nil)
        print("PASS: NSMenu + NSColorPanel text/highlight, live swatches and preview, contrast, persisted choices, below/cover pixels, full opacity, reset without changing cover")
        for color:NSColor in [.red,.magenta] {
            let updates=Delivery(), reader=FrameReader(size:screen,publish:{updates.add($0)},ended:{})
            reader.queue.sync {reader.accept(pixelBuffer(saleFrame("$100",color)))}
            check(updates.waitPrices([100]),"color OCR control")
            reader.queue.sync {reader.accept(pixelBuffer(saleFrame("$101",color)))}
            check(updates.receivedCounts().first==0,"changing colored digits must discard the previous amount immediately")
            check(updates.waitPrices([101]),"replacement color price")
            reader.stop()
        }
        print("PASS: red and magenta changed prices clear before the next Vision result")
        // Keep an unrelated patch moving. The old global settle timer made an
        // edited price wait for 2.2s every time, even when the price was still.
        let responses = Delivery()
        let moving = FrameReader(size:screen,publish:{responses.add($0)},ended:{})
        let edited = fixture(true,amount:"$101")
        let motionFrames = [NSColor.black,NSColor.white].map{ color in
            pixelBuffer(canvas(screen){
                NSGraphicsContext.current!.cgContext.draw(edited,in:bounds)
                color.setFill();CGRect(x:6,y:15,width:30,height:30).fill()
            })
        }
        moving.queue.sync {moving.accept(pixelBuffer(image))}
        check(responses.waitPrices([12.5,100,1299.99]),"initial price before motion")
        let started=ProcessInfo.processInfo.systemUptime
        var elapsed:Double?
        for n in 0..<24 {
            moving.queue.sync {moving.accept(motionFrames[n%2])}
            if elapsed==nil && responses.receivedCounts().contains(3) {elapsed=ProcessInfo.processInfo.systemUptime-started}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        check(responses.receivedCounts()==[2,3] && responses.waitPrices([12.5,101,1299.99]),"only the changed label clears and the replacement is correct")
        check((elapsed ?? 10)<1.7 && moving.queue.sync{moving.readCount}==2,"timely replacement, then resume throttling unrelated motion")
        moving.stop()
        print("PASS: price replaced under continuous animation in",elapsed ?? -1,"seconds; one follow-up recognition")
        let tracker = Delivery(), sink = FrameReader(size:screen,publish:{tracker.add($0)},ended:{})
        sink.queue.sync {sink.accept(pixelBuffer(image))}
        check(tracker.wait(3),"BGRA recognition pipeline")
        // This animation occupies 3% of the screen but does not touch a price.
        let repeated = pixelBuffer(image)
        for _ in 0..<12 {sink.queue.sync {sink.accept(repeated)}}
        try await Task.sleep(nanoseconds:1_100_000_000)
        check(sink.queue.sync{sink.readCount} == 1,"identical frames triggered more OCR")
        print("PASS: twelve repeat frames, zero extra OCR jobs")
        let changing=canvas(screen){
            NSGraphicsContext.current!.cgContext.draw(image,in:bounds)
            NSColor.blue.setFill();CGRect(x:12,y:14,width:162,height:23).fill()
        }
        sink.queue.sync {sink.accept(pixelBuffer(changing))}
        check(!tracker.receivedCounts().contains(0),"an unrelated change cleared all price badges")
        sink.queue.sync {sink.accept(pixelBuffer(fixture(true,amount:"$101")))}
        check(tracker.waitPrices([12.5,1299.99]),"only changed number clears")
        check(tracker.waitPrices([12.5,101,1299.99]),"new digit recognized")
        print("PASS: no blink when another region changes, only the edited price clears, $100 to $101 verified")
        sink.queue.sync {sink.accept(pixelBuffer(plain))}
        check(tracker.wait(0),"label removal after change")
        sink.stop()
        print("PASS: amounts, rates, actual Vision, BGRA, negatives, original preserved, placement, non-interception, stale and changed screen")
        var quote = q
        if CommandLine.arguments.contains("--live") {
            guard let live = await Quote.fetch() else {print("No live quote");exit(2)}
            quote = live;print("Verified live markets",live.rates.keys.map{$0.rawValue}.sorted(),live.received,"$100",Price(amount:100,rect:.zero).label(live) ?? "NOT FOUND")
        }
        let dest = CommandLine.arguments.dropFirst().first.flatMap { $0.hasSuffix(".png") ? $0 : nil }
        checkTexture()
        try checkContrast(scan, quote, image, dest, CommandLine.arguments.contains("--custom") ? custom : nil)
        try checkMotion(dest,quote:quote)
        try checkReceipt()
    }
}

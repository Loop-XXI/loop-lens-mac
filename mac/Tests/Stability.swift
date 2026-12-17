import AppKit
import Vision
import CoreVideo

// A small compositor color change can cross an 8-level rounding boundary
// at hundreds of individual samples. The text itself has not changed.
private func shade(_ source: CGImage, steps: Int) -> CVPixelBuffer {
    let b = pixelBuffer(source)
    precondition(CVPixelBufferLockBaseAddress(b, []) == kCVReturnSuccess)
    defer { CVPixelBufferUnlockBaseAddress(b, []) }
    let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(b)
    for y in 0..<CVPixelBufferGetHeight(b) {
        for x in 0..<CVPixelBufferGetWidth(b) {
            let pos = y * stride + x * 4
            for channel in 0..<3 {
                let v = Int(base[pos + channel])
                base[pos + channel] = UInt8(clamping: v + (v > 127 ? -steps : steps))
            }
        }
    }
    return b
}

@MainActor func checkStability() async throws {
    let image = fixture(true), stable = [12.5, 100.0, 1299.99]
    let updates = Delivery(), reader = FrameReader(size: screen, publish: { updates.add($0) }, ended: {})
    defer { reader.stop() }
    let original = pixelBuffer(image), noise = shade(image, steps: 3)
    reader.queue.sync { reader.accept(original) }
    check(updates.waitPrices(stable), "stationary price control")
    for n in 0..<24 { reader.queue.sync { reader.accept(n % 2 == 0 ? noise : original) } }
    check(updates.receivedCounts().isEmpty, "minor per-channel variation must not flash unchanged labels")
    // An animated line directly below the amount is outside its source glyphs.
    let input = try Reader.recognize(VNImageRequestHandler(cgImage: image, options: [:]), size: screen)
    let below = pixelBuffer(canvas(screen) {
        NSGraphicsContext.current!.cgContext.draw(image, in: CGRect(origin: .zero, size: screen))
        NSColor.systemBlue.setFill()
        for p in input.prices {
            CGRect(x: p.rect.minX, y: floor(p.rect.minY) - 5, width: p.rect.width, height: 4).fill()
        }
    })
    reader.queue.sync { reader.accept(below) }
    guard let blocked = updates.nextScan() else {check(false,"missing fresh clearance after adjacent redraw");return}
    check(blocked.prices.map{$0.amount}.sorted() == stable, "redrawing below must not erase the price")
    let quote = Quote(usd:50_000,received:Date())
    let layout = Badge.layout(blocked,quote,in:CGRect(origin:.zero,size:screen))
    for p in input.prices {
        let stripe = CGRect(x:p.rect.minX,y:floor(p.rect.minY)-5,width:p.rect.width,height:4)
        check(!layout.contains{$0.rect.intersects(stripe)},"new ink below a stationary amount invalidates a stale placement")
    }
    let edit = shade(fixture(true, amount: "$101"), steps: 2)
    reader.queue.sync { reader.accept(edit) }
    check(updates.receivedCounts() == [2], "an actual edit still removes only the edited label immediately")
    check(updates.waitPrices([12.5, 101, 1299.99]), "replace the changed price under a small color shift")
    let removed = pixelBuffer(fixture(false))
    reader.queue.sync { reader.accept(removed) }
    check(updates.receivedCounts() == [0], "all prices gone: clear immediately")
    print("PASS: stationary labels survive color noise and adjacent redraws; edits and removals still clear")
}

// Hold an OCR job in flight, then change the color but not the luminance.
// The coarse screen-motion test cannot see this; the per-price RGB check must.
@MainActor func checkReadOrder() async throws {
    let bounds = CGRect(origin: .zero, size: screen)
    let mark = Price(amount: 100, rect: CGRect(x: 210, y: 42, width: 74, height: 32))
    let moved = Price(amount: 100, rect: mark.rect.offsetBy(dx: 90, dy: 0))
    func frame(_ p: Price, _ color: NSColor, stamp: Bool = false) -> CVPixelBuffer {
        pixelBuffer(canvas(screen) {
            NSColor.black.setFill(); bounds.fill()
            color.setFill(); p.rect.fill()
            if stamp { NSColor.white.setFill(); CGRect(x: 1, y: 1, width: 15, height: 15).fill() }
        })
    }
    let red = frame(mark, .red), blue = frame(mark, .blue)
    let begin = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    let events = Delivery()
    let r = FrameReader(size:screen, publish:{ events.add($0) }, ended:{}, recognize:{ buffer, _ in
        if buffer === red {
            begin.signal(); _ = resume.wait(timeout:.now()+3)
            return Scan(prices:[mark])
        }
        return Scan(prices:[Price(amount:101,rect:mark.rect)])
    })
    defer { r.stop() }
    r.queue.sync { r.accept(red) }
    let started: Bool = await withCheckedContinuation { done in
        DispatchQueue.global().async { done.resume(returning: begin.wait(timeout:.now()+3) == .success) }
    }
    check(started,"started delayed recognition")
    r.queue.sync { r.accept(blue) }; resume.signal()
    check(events.nextScan()?.prices.map { $0.amount } == [101] && r.queue.sync { r.readCount == 2 },"only the latest equal-brightness edit may publish")
    check(events.receivedCounts().isEmpty,"delayed callbacks drained")
    let deliveries = Delivery()
    let shifted = frame(moved,.red), tick = frame(mark,.red,stamp:true)
    var call = 0
    let subject = FrameReader(size:screen, publish:{deliveries.add($0)}, ended:{}, recognize:{ buffer, _ in
        call += 1
        if buffer === shifted { return Scan(prices:[moved]) }
        if call == 2 || call == 4 { return Scan() }
        if call == 5 { throw CocoaError(.coderReadCorrupt) }
        return Scan(prices:[mark])
    })
    defer { subject.stop() }
    subject.queue.sync { subject.accept(red) }
    check(deliveries.waitPrices([100]),"initial price before unrelated motion")
    subject.queue.sync { subject.accept(tick) }
    for _ in 0..<75 {
        if subject.queue.sync(execute: {subject.readCount >= 3}) {break}
        try await Task.sleep(nanoseconds:50_000_000)
    }
    try await Task.sleep(nanoseconds:150_000_000)
    check(subject.queue.sync{subject.readCount == 3} && deliveries.receivedCounts().isEmpty,"one OCR miss verified again without a blink")
    subject.queue.sync { subject.accept(red) }
    check(deliveries.wait(0) && subject.queue.sync{subject.readCount == 5},"a second miss clears rather than holding indefinitely")
    subject.queue.sync { subject.accept(tick) }
    check(deliveries.waitPrices([100]),"recognition restored")
    subject.queue.sync { subject.accept(shifted) }
    check(deliveries.receivedCounts() == [0] && deliveries.wait(0),"a moved price clears the former location immediately")
    check(deliveries.nextScan()?.prices == [moved],"moved price returns at new location")
    let context = Delivery()
    let suffix = FrameReader(size:screen,publish:{context.add($0)},ended:{},recognize:{ b, _ in
        // The USD glyph crop is unchanged. OCR still read the line, but the
        // parser rejected the amount in its new context.
        if b === tick {return Scan(lines:[mark.rect.insetBy(dx:-36,dy:0)])}
        return Scan(prices:[mark],lines:[mark.rect])
    })
    defer {suffix.stop()}
    check(Reader.matches("$100 MXN").isEmpty,"foreign suffix rejected")
    suffix.queue.sync {suffix.accept(red)}
    check(context.waitPrices([100]),"price before currency context change")
    suffix.queue.sync {suffix.accept(tick)}
    check(context.wait(0) && suffix.queue.sync{suffix.readCount == 2},"rejected currency clears on the first read")
    print("PASS: stale OCR rejected, single miss confirmed, currency change clears, moved prices re-anchor")
}

// A dim price disappearing is a real change, even when the whole-screen
// luminance detector does not notice it. No system-specific OCR threshold.
@MainActor func checkFaintRemoval() {
    let size = CGSize(width: 144, height: 48)
    let area = CGRect(x:30,y:12,width:70,height:24)
    let price = Price(amount:100,rect:area)
    func sample(_ glyph: Bool, _ boost: UInt8) -> CVPixelBuffer {
        let image = canvas(size) { NSColor.black.setFill(); CGRect(origin:.zero,size:size).fill() }
        let p = pixelBuffer(image)
        precondition(CVPixelBufferLockBaseAddress(p,[]) == kCVReturnSuccess)
        defer {CVPixelBufferUnlockBaseAddress(p,[])}
        let raw=CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to:UInt8.self)
        let stride=CVPixelBufferGetBytesPerRow(p)
        for y in 0..<CVPixelBufferGetHeight(p) {
            for x in 0..<CVPixelBufferGetWidth(p) {
                let inDigit = (105..<111).contains(x) && (28..<64).contains(y)
                let value: UInt8 = (glyph && inDigit ? 110 : 100) + boost
                for offset in 0..<3 {raw[y*stride+x*4+offset] = value}
            }
        }
        return p
    }
    let start=sample(true,0), slight=sample(true,3), gone=sample(false,0)
    let delivered=Delivery()
    let subject=FrameReader(size:size,publish:{delivered.add($0)},ended:{},recognize:{ b, _ in
        return b === gone ? Scan() : Scan(prices:[price])
    })
    defer {subject.stop()}
    subject.queue.sync {subject.accept(start)}
    check(delivered.waitPrices([100]),"low contrast control delivered")
    subject.queue.sync {subject.accept(slight)}
    check(delivered.receivedCounts().isEmpty,"a harmless three-level shift must stay visible")
    subject.queue.sync {subject.accept(gone)}
    check(delivered.receivedCounts() == [0],"a faint ten-level digit disappearing must clear immediately")
    let tiny = Delivery()
    let minimal = sample(false,0), quiet = sample(false,2)
    let low = FrameReader(size:size, publish:{tiny.add($0)}, ended:{}, recognize:{b,_ in
        if b === quiet {return Scan(lines:[area])}
        return Scan(prices:[price],lines:[area])
    })
    defer {low.stop()}
    low.queue.sync {low.accept(minimal)}
    check(tiny.waitPrices([100]),"subthreshold control")
    low.queue.sync {low.accept(quiet)}
    check(tiny.receivedCounts().isEmpty && tiny.wait(0),"a two-level change must verify quietly, not keep an old price indefinitely")
    print("PASS: faint removal clears; subthreshold changes verify without first hiding the label")
}

// No real screen data: substitute a deterministic recognizer so the time budget
// measures scheduling rather than a particular Mac's Vision model or load.
@MainActor func checkPickup() async {
    let size = CGSize(width:640,height:320), frame = CGRect(origin:.zero,size:size)
    let area = CGRect(x:390,y:140,width:82,height:28)
    let mark = Price(amount:12.5,rect:area)
    func sample(_ color:NSColor, moving:Bool=false)->CVPixelBuffer {
        pixelBuffer(canvas(size) {
            NSColor.white.setFill();frame.fill();color.setFill();area.fill()
            if moving {NSColor.black.setFill();CGRect(x:6,y:18,width:42,height:42).fill()}
        })
    }
    let clear = sample(.white), busy = sample(.white,moving:true)
    let amount = sample(.blue), movingAmount = sample(.blue,moving:true)
    let blank = Scan(lines:[area]), hit = Scan(prices:[mark],lines:[area])
    let clock = {ProcessInfo.processInfo.systemUptime}
    let delivery = Delivery()
    let reader = FrameReader(size:size,publish:delivery.add,ended:{},recognize:{ buffer,_ in
        buffer === amount || buffer === movingAmount ? hit:blank
    })
    defer {reader.stop()}
    reader.queue.sync {reader.accept(clear)}
    check(delivery.wait(0),"blank before moving page")
    for i in 0..<5 {
        reader.queue.sync {reader.accept(i%2==0 ? busy:clear)}
        try? await Task.sleep(nanoseconds:90_000_000)
    }
    let appeared=clock()
    for i in 0..<6 {
        reader.queue.sync {reader.accept(i%2==0 ? amount:movingAmount)}
        try? await Task.sleep(nanoseconds:75_000_000)
        if delivery.receivedCounts().contains(1) {break}
    }
    check(delivery.receivedCounts().contains(1) && clock()-appeared<0.60,"new price during unrelated animation")
    check(delivery.waitPrices([12.5]),"correct new amount")
    reader.queue.sync {reader.accept(clear)}
    check(delivery.receivedCounts().first==0,"immediate removal after short appearance")
    for mode in ["equal-luma","fade","throw-once","permanent-error","empty"] {
        let events=Delivery()
        var calls=0
        let subject=FrameReader(size:size,publish:events.add,ended:{},recognize:{buffer,_ in
            calls += 1
            if mode=="permanent-error" || (mode=="throw-once" && calls==1) {throw CocoaError(.coderReadCorrupt)}
            if mode=="empty" || (calls==1 && mode != "throw-once") {return blank}
            return hit
        })
        defer {subject.stop()}
        if mode=="equal-luma" || mode=="fade" {
            let seed=mode=="fade" ? clear:sample(.red)
            subject.queue.sync {subject.accept(seed)}
            check(events.wait(0),"baseline for \(mode)")
            if mode=="fade" {
                for i in 1...14 {
                    let step=sample(NSColor(white:1-CGFloat(i)*0.018,alpha:1))
                    subject.queue.sync {subject.accept(step)}
                }
            } else {subject.queue.sync {subject.accept(amount)}}
        } else {subject.queue.sync {subject.accept(amount)}}
        if mode=="permanent-error" || mode=="empty" {
            try? await Task.sleep(nanoseconds:850_000_000)
            check(subject.queue.sync{subject.readCount} == (mode=="empty" ? 1:2),"bounded attempts: \(mode)")
            check(!events.receivedCounts().contains(1),"no false price on a failed or empty frame")
        } else {
            let deadline=clock()+0.70
            while !events.receivedCounts().contains(1) && clock()<deadline {try? await Task.sleep(nanoseconds:10_000_000)}
            check(events.receivedCounts().contains(1) && events.waitPrices([12.5]),"discover without another frame: \(mode)")
        }
    }
    print("PASS: prompt new price amid motion, immediate removal, gradual fade, equal luma, one retry on error, no loop on blank or permanent error")
}

// Every change is away from the unchanged price. Visiting six quiet regions
// in turn must not buy six different permits for the same moving rectangle.
@MainActor func checkRotatingMotion() async {
    let size = CGSize(width:400,height:180), bounds = CGRect(origin:.zero,size:size)
    let price = Price(amount:12.5,rect:CGRect(x:312,y:20,width:28,height:20))
    let second = Price(amount:7,rect:CGRect(x:168,y:40,width:29,height:19))
    func frame(_ index:Int?, addPrice:Bool = false) -> CVPixelBuffer {
        pixelBuffer(canvas(size) {
            NSColor.white.setFill();bounds.fill();NSColor.black.setFill();price.rect.fill()
            if addPrice {second.rect.fill()}
            if let index {CGRect(x:index*48+5,y:156,width:14,height:14).fill()}
        })
    }
    let idle=frame(nil), moving=(0..<6).map {frame($0)}, events=Delivery()
    let both=(0..<6).map {frame($0,addPrice:true)}
    let reader=FrameReader(size:size,publish:events.add,ended:{},recognize:{buffer,_ in
        Scan(prices:both.contains(where:{$0 === buffer}) ? [price,second]:[price])
    })
    defer {reader.stop()}
    reader.queue.sync {reader.accept(idle)}
    check(events.waitPrices([12.5]),"initial price for motion budget")
    let start=reader.queue.sync{reader.readCount}
    for i in 0..<23 {
        reader.queue.sync {reader.accept(moving[i % moving.count])}
        try? await Task.sleep(nanoseconds:166_666_667)
    }
    let extra=reader.queue.sync{reader.readCount}-start
    check((1...3).contains(extra) && events.receivedCounts().isEmpty,"global motion budget and unchanged label: \(extra)")
    let reveal=ProcessInfo.processInfo.systemUptime
    for i in 23..<26 {
        reader.queue.sync {reader.accept(both[i % both.count])}
        try? await Task.sleep(nanoseconds:166_666_667)
        if events.receivedCounts().contains(2) {break}
    }
    check(events.receivedCounts() == [2] && ProcessInfo.processInfo.systemUptime-reveal < 0.60,
          "do not suppress a second stationary price during sustained motion")
    check(events.waitPrices([7,12.5]),"both amounts remain correctly anchored")
    print("PASS: rotating six-region animation, \(extra) extra reads across 23 frames, second price under 600 ms, no label blink")
}

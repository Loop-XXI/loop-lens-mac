import AppKit
import Vision

// Drive the same BGRA reader, per-display lighting state and native label
// views used by the app. Only generated images are used in this test.
@MainActor func checkContrast(_ scan: Scan, _ quote: Quote, _ image: CGImage, _ dest: String?, _ custom: LabelColors?) throws {
    let bounds = CGRect(origin: .zero, size: screen)
    let overlay = Overlay(frame: bounds.offsetBy(dx: -5000, dy: -5000))
    let source = FrameReader(size: screen, publish: {_ in}, ended: {}, lighting: overlay.lighting, recognize: { _, _ in scan })
    defer { source.stop(); overlay.clear() }
    func send(_ img: CGImage) {
        let pixels = pixelBuffer(img)
        source.queue.sync { source.accept(pixels) }
        overlay.refreshContrast()
    }
    func visible() -> [PricePanel] {
        overlay.panels.filter { $0.presented }.sorted { $0.window.frame.midX < $1.window.frame.midX }
    }
    let base = LabelColors.original, inverse = LabelColors(text:base.highlight,highlight:base.text)
    let expected = [base, inverse, base]
    send(image)
    overlay.set(scan, quote: quote)
    for over in [false, true] {
        overlay.setCover(over, quote: quote)
        let panels = visible()
        check(panels.map { $0.view.colors } == expected, "middle label needs light highlight on a dark card")
        for (i,panel) in panels.enumerated() {
            let colors = panel.view.colors
            check(colors.contrast > 16, "digit contrast on both cards")
            let paper = LabelColors.luminance(i == 1 ? 0x1F2636 : 0xFFFFFF)
            check(LabelColors.ratio(paper,LabelColors.luminance(colors.highlight)) > 12, "chip contrast against its card")
            let bitmap = canvas(panel.view.bounds.size) { panel.view.draw(panel.view.bounds) }
            let bytes = bitmap.dataProvider!.data!, p = CFDataGetBytePtr(bytes)!
            var light = 0, dark = 0, transparent = 0
            for y in 0..<bitmap.height {for x in 0..<bitmap.width {
                let n = y * bitmap.bytesPerRow + x * 4
                if p[n+3] != 255 { transparent += 1; continue }
                if p[n] > 200 && p[n+1] > 200 && p[n+2] > 180 {light += 1}
                if p[n] < 40 && p[n+1] < 40 && p[n+2] < 40 {dark += 1}
            }}
            check(min(light,dark) > 20 && (light > dark) == (i == 1) && (!over || transparent == 0), "rendered text, fill polarity and solid mask")
        }
        if let dest {
            if let custom {overlay.setAutomatic(false);overlay.setColors(custom)}
            let result = canvas(screen) {
                NSGraphicsContext.current!.cgContext.draw(image, in: bounds)
                for panel in panels {
                    guard let label = panel.view.badge else {continue}
                    let layer = canvas(label.rect.size) {panel.view.draw(panel.view.bounds)}
                    NSGraphicsContext.current!.cgContext.draw(layer,in:label.rect)
                }
            }
            let output = over ? String(dest.dropLast(4)) + "-cover.png" : dest
            try NSBitmapImageRep(cgImage:result).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output))
            overlay.setColors(base);overlay.setAutomatic(true)
        }
    }
    print("PASS: mixed Retina cards, Apple Vision positions, actual light/dark panel pixels, below and cover; text ratio", base.contrast)
    overlay.setCover(false, quote: quote)
    let panels = visible(), before = panels.map { $0.view.badge! }
    let middle = before[1].rect, ids = panels.map { $0.window.windowNumber }
    func under(_ value: UInt32, scale: CGFloat = 2) -> CGImage {
        canvas(screen,scale:scale) {
            NSGraphicsContext.current!.cgContext.draw(image,in:bounds)
            LabelColors.color(value).setFill();middle.fill()
        }
    }
    // Only the patch below the middle price changes, not a single digit.
    send(under(0xFFFFFF))
    check(visible().map{$0.view.colors} == [base,base,base], "badge sees background change without a new OCR publication")
    overlay.setCover(true,quote:quote)
    check(visible().map{$0.view.colors} == expected, "cover uses its own area, not below")
    overlay.setCover(false,quote:quote)
    send(under(0x0000FF,scale:1))
    check(visible().map{$0.view.colors} == expected, "dark blue at 1x")
    send(under(0x00FF00))
    check(visible().map{$0.view.colors} == [base,base,base], "green must use actual luminance")
    let gray = [under(0x6F6F6F),under(0x727272)]
    for i in 0..<24 {
        send(gray[i % 2])
        check(visible().map{$0.view.colors} == [base,base,base], "gray noise must not flip colors")
    }
    send(image)
    check(visible().map{$0.window.windowNumber} == ids && visible().map{$0.view.badge!} == before,"same windows, positions and conversion values")
    let accent = LabelColors(text:0x152342,highlight:0xFFDA72)
    overlay.setColors(accent)
    check(visible()[1].view.colors == accent && visible()[0].view.colors.text == accent.highlight,"custom high contrast pair follows each surface")
    let boundary = (LabelColors.luminance(accent.text) + 0.05) * 3 - 0.05
    let fallback = accent.adapted(to: boundary - 0.002, previouslyLight: false)
    check(fallback == base && accent.adapted(to: boundary + 0.002, previouslyLight: false, previous: fallback) == base, "custom pair does not flicker near the fallback boundary")
    check(accent.adapted(to: 1, previouslyLight: false, previous: fallback).text == accent.highlight,"return to saved colors with clear contrast")
    let poor = LabelColors(text:0x222222,highlight:0x242424)
    overlay.setColors(poor)
    check(visible().map{$0.view.colors} == expected,"unsafe pair falls back without mutating choices")
    overlay.setAutomatic(false)
    check(visible().allSatisfy{$0.view.colors == poor},"manual overrides are exact")
    overlay.setAutomatic(true)
    check(visible().map{$0.view.colors} == expected,"return to automatic colors without a new frame")
    for byte in 0...255 {
        let level = LabelColors.linear[byte]
        for previous: Bool? in [nil,false,true] {
            for pair in [base,inverse,poor,accent] {
                let out = pair.adapted(to:level,previouslyLight:previous)
                check(out.contrast >= 7 && LabelColors.ratio(LabelColors.luminance(out.highlight),level) >= 3,"contrast floor across the gray scale")
            }
        }
    }
    overlay.clear();send(image)
    check(visible().isEmpty,"new lighting cannot resurrect cleared prices")
    source.stop();source.queue.sync {}
    check(overlay.lighting.current(onlyIfChanged:false) == nil,"stopping forgets lighting")
    print("PASS: backdrop-only changes, 1x/2x, stable gray, all 256 grays, saved/manual choices, stop and no stale panels")
}

// With point sampling, one white dot per black 4x4 block can look like a
// perfectly white surface. Check all phases, inverse palettes and both modes.
@MainActor func checkTexture() {
    let bounds = CGRect(x:0,y:0,width:173,height:73)
    let price = Price(amount:100,rect:CGRect(x:51,y:33,width:75,height:22))
    let scan = Scan(prices:[price]), quote = Quote(usd:100000,received:Date())
    let overlay = Overlay(frame:bounds.offsetBy(dx:-5000,dy:-5000))
    let reader = FrameReader(size:bounds.size,publish:{_ in},ended:{},lighting:overlay.lighting,recognize:{_,_ in scan})
    defer {reader.stop();overlay.clear()}
    var passed = 0
    for inverted in [false,true] {
        for phase in 0..<16 {
            let b = pixelBuffer(canvas(bounds.size,scale:1) {
                (inverted ? NSColor.white : NSColor.black).setFill();bounds.fill()
                (inverted ? NSColor.black : NSColor.white).setFill()
                for y in stride(from:phase / 4,to:Int(bounds.height),by:4) {
                    for x in stride(from:phase % 4,to:Int(bounds.width),by:4) {
                        CGRect(x:x,y:y,width:1,height:1).fill()
                    }
                }
            })
            reader.queue.sync { reader.accept(b) }
            for cover in [false,true] {
                overlay.clear();overlay.setCover(cover,quote:quote);overlay.set(scan,quote:quote)
                if let view = overlay.panels.first?.view, view.badge?.coversPrice == cover, view.colors.lightHighlight != inverted {passed += 1}
            }
        }
    }
    print("Texture checks:",passed,"of 64")
    check(passed == 64,"sparse bright or dark dots must not reverse the dominant surface")
    print("PASS: dotted light and dark backgrounds, 16 alignments, both placements and partial edge blocks")
}

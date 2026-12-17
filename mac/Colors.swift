import AppKit

/// Persist only the two opaque sRGB values, never an archived object or a screen sample.
struct LabelColors: Equatable {
    static let original = LabelColors(text:0xF2E9D6,highlight:0x0A0A0A)
    let text:UInt32
    let highlight:UInt32
    static func color(_ rgb:UInt32) -> NSColor {
        NSColor(srgbRed:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
    }
    static func rgb(_ input:NSColor) -> UInt32? {
        guard let color = input.usingColorSpace(.sRGB) else {return nil}
        func byte(_ value:CGFloat) -> UInt32 {UInt32((min(1,max(0,value))*255).rounded())}
        return (byte(color.redComponent)<<16) | (byte(color.greenComponent)<<8) | byte(color.blueComponent)
    }
    static let linear: [Double] = (0...255).map { byte in
        let c = Double(byte) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    static func luminance(_ rgb: UInt32) -> Double {
        0.2126 * linear[Int((rgb >> 16) & 255)] + 0.7152 * linear[Int((rgb >> 8) & 255)] + 0.0722 * linear[Int(rgb & 255)]
    }
    static func ratio(_ a: Double, _ b: Double) -> Double {
        (max(a,b) + 0.05) / (min(a,b) + 0.05)
    }
    var contrast: Double { Self.ratio(Self.luminance(text), Self.luminance(highlight)) }
}

@MainActor final class ColorPreferences: NSObject {
    enum Part:String {case text = "satsTextRGB", highlight = "satsHighlightRGB"}
    private let defaults:UserDefaults
    private let present:@MainActor (NSColorPanel)->Void
    private var editing:Part?
    private var updating = false
    private var picker:NSColorPanel?
    private let sample = LabelView(frame:CGRect(x:0,y:0,width:144,height:26))
    private let hint = NSTextField(labelWithString:"Preview")
    private lazy var preview:NSView = {
        let box = NSView(frame:CGRect(x:0,y:0,width:226,height:61))
        hint.font = .systemFont(ofSize:12);hint.alignment = .center
        hint.frame = CGRect(x:0,y:36,width:226,height:18);hint.autoresizingMask = [.width]
        sample.setFrameOrigin(CGPoint(x:41,y:6));sample.autoresizingMask = [.minXMargin,.maxXMargin]
        sample.badge = Badge(text:"≈ 100,000 sats",rect:sample.bounds,fontSize:14,coversPrice:true)
        box.addSubview(hint);box.addSubview(sample);return box
    }()
    static let autoKey = "autoContrastEnabled"
    private(set) var automatic: Bool
    let autoItem = NSMenuItem(title:"Auto Contrast",action:#selector(toggleContrast),keyEquivalent:"")
    var onContrastChange: ((Bool) -> Void)?
    let textItem = NSMenuItem(title:"Text Color…",action:#selector(choose(_:)),keyEquivalent:"")
    let highlightItem = NSMenuItem(title:"Highlight Color…",action:#selector(choose(_:)),keyEquivalent:"")
    let resetItem = NSMenuItem(title:"Restore Default Colors",action:#selector(reset),keyEquivalent:"")
    private(set) var colors:LabelColors
    var onChange:((LabelColors)->Void)?
    init(defaults:UserDefaults = .standard, present:@escaping @MainActor (NSColorPanel)->Void = { panel in
        NSApp.activate();panel.makeKeyAndOrderFront(nil);panel.orderFrontRegardless()
    }) {
        self.defaults = defaults;self.present = present;self.colors = Self.read(defaults)
        self.automatic = defaults.object(forKey:Self.autoKey) as? Bool ?? true
        super.init()
        autoItem.toolTip = "Choose a light or dark highlight for each price. Turn off to use your exact colors."
        for item in [autoItem,textItem,highlightItem,resetItem] {item.target = self}
        updateAppearance()
    }
    private static func read(_ prefs:UserDefaults) -> LabelColors {
        func saved(_ part:Part,_ fallback:UInt32) -> UInt32 {
            guard let s = prefs.string(forKey:part.rawValue),s.utf8.count == 6,let rgb = UInt32(s,radix:16),rgb<=0xFFFFFF else {return fallback}
            return rgb
        }
        return LabelColors(text:saved(.text,LabelColors.original.text),highlight:saved(.highlight,LabelColors.original.highlight))
    }
    func add(to menu:NSMenu) {
        menu.addItem(autoItem);menu.addItem(textItem);menu.addItem(highlightItem);menu.addItem(resetItem)
    }
    @objc private func toggleContrast() {
        defaults.set(!automatic, forKey:Self.autoKey)
        reload()
    }
    private func swatch(_ value:UInt32) -> NSImage {
        NSImage(size:NSSize(width:16,height:16),flipped:false){ _ in
            let path = NSBezierPath(roundedRect:CGRect(x:1.5,y:1.5,width:13,height:13),xRadius:3,yRadius:3)
            LabelColors.color(value).setFill();path.fill()
            NSColor.labelColor.withAlphaComponent(0.48).setStroke();path.lineWidth = 1;path.stroke();return true
        }
    }
    private func updateAppearance() {
        autoItem.state = automatic ? .on : .off
        textItem.image = swatch(colors.text);highlightItem.image = swatch(colors.highlight)
        textItem.toolTip = String(format:"Sats text: #%06X",colors.text)
        highlightItem.toolTip = String(format:"Label background: #%06X",colors.highlight)
        sample.colors = colors
        if automatic {
            hint.stringValue = colors.contrast < 7 ? "Low contrast: using defaults" : "Colors adapt to the background"
        } else {
            hint.stringValue = colors.contrast < 4.5 ? "Preview: low contrast" : "Preview"
        }
    }
    private func syncPicker() {
        guard let picker, let editing else {return}
        updating = true;defer{updating = false}
        picker.color = LabelColors.color(editing == .text ? colors.text : colors.highlight)
    }
    @objc private func choose(_ sender:NSMenuItem) {
        let panel = NSColorPanel.shared
        panel.setAction(nil);panel.setTarget(nil)
        editing = sender === textItem ? .text : .highlight;picker = panel
        panel.title = editing == .text ? "Loop Lens: Text Color" : "Loop Lens: Highlight Color"
        panel.showsAlpha = false; panel.isContinuous = true
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+1)
        if panel.accessoryView !== preview {panel.accessoryView = preview}
        syncPicker()
        panel.setTarget(self);panel.setAction(#selector(colorChanged(_:)))
        present(panel)
    }
    @objc func colorChanged(_ sender:NSColorPanel) {
        guard !updating, let editing, sender === picker,let rgb = LabelColors.rgb(sender.color) else {return}
        if rgb == (editing == .text ? colors.text : colors.highlight) {return}
        defaults.set(String(format:"%06X",rgb),forKey:editing.rawValue)
        reload(sync:false)
    }
    @objc private func reset() {
        defaults.removeObject(forKey:Part.text.rawValue);defaults.removeObject(forKey:Part.highlight.rawValue)
        reload()
    }
    func reload(sync:Bool = true) {
        let fresh = Self.read(defaults)
        let auto = defaults.object(forKey:Self.autoKey) as? Bool ?? true
        let paletteChanged = fresh != colors, modeChanged = auto != automatic
        guard paletteChanged || modeChanged else {return}
        automatic = auto; colors = fresh; updateAppearance()
        if sync && paletteChanged {syncPicker()}
        if paletteChanged {onChange?(colors)}
        if modeChanged {onContrastChange?(automatic)}
    }
}

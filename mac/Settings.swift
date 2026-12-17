import AppKit

/// Settings is an ordinary window in a menu-bar app. Opening it never starts a scan.
@MainActor final class LensSettings: NSObject {
    private let choice: CoverPreference, appearance: ColorPreferences
    private let toggle: () -> Void
    let content = NSView(frame:NSRect(x:0,y:0,width:566,height:558))
    private(set) var window:NSWindow?
    private let status = NSTextField(labelWithString:"")
    private let shortcutHint = NSTextField(labelWithString:"")
    private let sample = LabelView(frame:.zero)
    private let original = NSTextField(labelWithString:"$12.50")
    private(set) var placements = [NSButton]()
    private(set) var paletteButtons = [NSButton]()
    let power = NSButton(title:"Show Sats",target:nil,action:nil)
    let automatic = NSButton(checkboxWithTitle:"Auto Contrast",target:nil,action:nil)
    init(_ choice:CoverPreference,_ appearance:ColorPreferences,toggle:@escaping ()->Void) {
        self.choice = choice;self.appearance = appearance;self.toggle = toggle
        super.init()
        func put(_ view:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            view.frame = NSRect(x:x,y:y,width:w,height:h);content.addSubview(view)
        }
        func label(_ field:NSTextField,_ y:CGFloat,_ pt:CGFloat,_ weight:NSFont.Weight = .regular) {
            field.font = .systemFont(ofSize:pt,weight:weight);field.alignment = .center
            put(field,16,y,534,ceil(pt*1.5))
        }
        func divider(_ y:CGFloat) {let line = NSBox();line.boxType = .separator;put(line,28,y,510,1)}
        label(NSTextField(labelWithString:"Loop Lens"),510,23,.semibold)
        label(status,487,13,.medium)
        let card = NSBox();card.boxType = .custom;card.fillColor = .controlBackgroundColor
        card.borderColor = .separatorColor;card.borderWidth = 1;card.cornerRadius = 12
        put(card,28,363,510,108)
        label(original,433,20,.semibold)
        put(sample,185,398,196,26)
        let example = NSTextField(labelWithString:"Example: $12.50 at $100,000 per bitcoin")
        label(example,372,12);example.textColor = .secondaryLabelColor
        // Use the very same names as the menu, with one unambiguous selection.
        let options = [("Below Price","Keep the original price visible."),
                       (choice.menuItem.title,"Shrink the label to fit if needed."),
                       (choice.matchItem.title,"Match digits using nearby empty space."),
                       (choice.strictItem.title,"USD only. Stay inside the price box.")]
        for (i,option) in options.enumerated() {
            let y = 319 - CGFloat(i)*34
            let b = NSButton(radioButtonWithTitle:option.0,target:self,action:#selector(changePlacement(_:)))
            b.tag = i;b.setAccessibilityHelp(option.1);b.toolTip = option.1
            put(b,32,y,210,24);placements.append(b)
            let detail = NSTextField(labelWithString:option.1)
            detail.font = .systemFont(ofSize:13);detail.textColor = .secondaryLabelColor
            detail.alignment = .right;put(detail,244,y+2,290,19)
        }
        divider(201)
        automatic.target = self;automatic.action = #selector(contrast);put(automatic,32,163,136,24)
        let note = NSTextField(labelWithString:"Adjust colors for light and dark backgrounds.")
        note.font = .systemFont(ofSize:13);note.textColor = .secondaryLabelColor;note.alignment = .right
        put(note,178,165,356,19)
        for (i,item) in colors.enumerated() {
            let b = NSButton(title:item.title,target:self,action:#selector(color(_:)))
            b.tag = i;put(b,24+CGFloat(i)*175,119,168,32);paletteButtons.append(b)
        }
        divider(106)
        label(NSTextField(labelWithString:"Screen text stays on this Mac. Check the original price before paying."),79,12)
        label(shortcutHint,59,12);shortcutHint.textColor = .secondaryLabelColor
        let quit = NSButton(title:"Quit Loop Lens",target:NSApp,action:#selector(NSApplication.terminate(_:)))
        quit.keyEquivalent = "q";quit.keyEquivalentModifierMask = .command;put(quit,24,14,176,36)
        power.target = self;power.action = #selector(switchPower);power.bezelStyle = .rounded
        power.controlSize = .large;power.bezelColor = .controlAccentColor;put(power,211,14,331,36)
    }
    private var colors:[NSMenuItem] {[appearance.textItem,appearance.highlightItem,appearance.resetItem]}
    @objc private func color(_ sender:NSButton) {performItem(colors[sender.tag])}
    @objc private func contrast() {performItem(appearance.autoItem)}
    private func performItem(_ item:NSMenuItem) {
        if let action = item.action {NSApp.sendAction(action,to:item.target,from:item)}
    }
    @objc private func switchPower() {toggle()}
    @objc private func changePlacement(_ sender:NSButton) {
        if let next = CoverPreference.Mode(rawValue:sender.tag) {choice.select(next)}
        else if sender.tag == 3 && !choice.priceOnly {choice.toggleStrict()}
    }
    func update(_ title:String,_ control:String,shortcut:Bool) {
        status.stringValue = title; power.title = control
        shortcutHint.stringValue = shortcut ? "Control + Option + L toggles sats. Right-click the menu bar icon for settings." : "Click the menu bar icon to toggle sats. Right-click for settings."
        let selected = choice.priceOnly ? 3 : choice.mode.rawValue
        for button in placements {button.state = button.tag == selected ? .on : .off}
        automatic.state = appearance.automatic ? .on : .off
        for (button,item) in zip(paletteButtons,colors) {
            button.image = item.image;button.imagePosition = item.image == nil ? .noImage : .imageLeading
            button.toolTip = item.toolTip
        }
        original.isHidden = choice.enabled
        let match = choice.mode == .match
        sample.frame = choice.priceOnly ? NSRect(x:239,y:413,width:88,height:23) : NSRect(x:185,y:choice.enabled ? 410 : 402,width:196,height:match ? 32 : 25)
        var badge = Badge(text:"≈ 12,500 sats",rect:sample.bounds,fontSize:match ? Badge.matchedFont(original.font!.capHeight) : 14,coversPrice:choice.enabled)
        badge.matched = match
        sample.badge = choice.priceOnly ? Badge.priceBox(sample.bounds,text:"≈ 12,500 sats",height:original.font!.capHeight) : badge
        sample.colors = appearance.automatic ? appearance.colors.adapted(to:1,previouslyLight:nil) : appearance.colors
        sample.setAccessibilityElement(true);sample.setAccessibilityLabel("Example: approximately 12,500 sats")
    }
    // Recover a window parked on a disconnected display. Never use the existence
    // of a visible overlay, color panel or menu as a reason to skip this window.
    static func reachable(_ frame:CGRect, on visible:[CGRect]) -> Bool {
        visible.contains { $0.contains(frame) }
    }
    func preparedWindow() -> NSWindow {
        if let window {return window}
        let panel = NSWindow(contentRect:content.bounds,styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:true)
        panel.title = "Loop Lens Settings";panel.isReleasedWhenClosed = false;panel.contentView = content
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+1)
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary];panel.center();window = panel
        return panel
    }
    func present() {
        let panel = preparedWindow()
        if NSApp.isHidden {NSApp.unhide(nil)}
        if panel.isMiniaturized {panel.deminiaturize(nil)}
        if !Self.reachable(panel.frame,on:NSScreen.screens.map(\.visibleFrame)),
           let screen = NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main {
            let area = screen.visibleFrame
            let x = max(area.minX, round(area.midX-panel.frame.width/2))
            let top = min(area.maxY, round(area.midY+panel.frame.height/2))
            panel.setFrameTopLeftPoint(NSPoint(x:x,y:top))
        }
        NSApp.activate();panel.makeKeyAndOrderFront(nil);panel.orderFrontRegardless()
    }
}

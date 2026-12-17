import AppKit
import ScreenCaptureKit
import OSLog

@MainActor final class Lens: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem:"com.loopxxi.lens.mac",category:"state")
    private let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    private let cover = CoverPreference()
    private let menu = NSMenu()
    private let shortcut = LensShortcut()
    private let appearance = ColorPreferences()
    private lazy var settings = LensSettings(cover,appearance) { [weak self] in self?.toggle() }
    // ScreenCaptureKit may omit a menu-bar-only process until it owns a window.
    private let filterAnchor = PricePanel()
    private let action = NSMenuItem(title:"",action:#selector(toggle),keyEquivalent:"")
    private let message = NSMenuItem(title:"",action:nil,keyEquivalent:"")
    private var timer:Timer?, feed:Task<Void,Never>?
    private var displays = [CGDirectDisplayID:DisplaySession]()
    private var quote:Quote?
    private var version = 0, ticks = 0
    private var gate = CaptureGate()
    private var waiting = false, failed = false, starting = false
    private var everHadRate = false
    private var nextRate = Date.distantPast

    func applicationDidFinishLaunching(_ notification:Notification) {
        action.target = self
        menu.addItem(action);menu.addItem(message);menu.addItem(.separator())
        menu.addItem(withTitle:"Loop Lens Settings…",action:#selector(openSettings),keyEquivalent:",").target = self
        menu.addItem(cover.strictItem);menu.addItem(cover.menuItem);menu.addItem(cover.matchItem);appearance.add(to:menu);menu.addItem(.separator())
        appearance.onChange = { [weak self] colors in
            guard let self else {return}
            for d in self.displays.values {d.overlay.setColors(colors)}
            self.status();self.log.notice("Label colors updated")
        }
        appearance.onContrastChange = { [weak self] enabled in
            guard let self else {return}
            for d in self.displays.values {d.overlay.setAutomatic(enabled)}
            self.status()
        }
        cover.onChange = { [weak self] enabled in
            guard let self else {return}
            for d in self.displays.values {d.overlay.setCover(enabled,quote:self.quote,sameSize:self.cover.mode == .match,priceOnly:self.cover.priceOnly)}
            self.status()
            self.log.notice("Label placement updated")
        }
        menu.addItem(withTitle:"Quit Loop Lens",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        if let button = item.button {
            button.setAccessibilityLabel("Loop Lens")
            button.target = self;button.action = #selector(activate(_:))
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        }
        if shortcut.install({ [weak self] in self?.toggle() }) {
            log.notice("Toggle shortcut registered")
        } else {log.notice("Shortcut unavailable; menu bar toggle active")}
        let ws = NSWorkspace.shared.notificationCenter
        for note in [NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(self,selector:#selector(sleepDisplay),name:note,object:nil)
        }
        for note in [NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(self,selector:#selector(wakeDisplay),name:note,object:nil)
        }
        ws.addObserver(self,selector:#selector(reset),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(reset),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        timer = Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {self?.tick()}
        }
        // No reads, market requests or permission prompts before Show Sats.
        openSettings()
    }
    @objc private func openSettings() {
        cover.reload();appearance.reload();status();settings.present()
    }
    @objc private func activate(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.maxY),in:sender)
        } else {toggle()}
    }
    private func status() {
        let title:String, control:String, icon:String
        if waiting {(title,control,icon) = ("Allow screen access for Loop Lens","Open Screen Recording Settings…","exclamationmark.circle")}
        else if gate.paused {(title,control,icon) = ("Loop Lens is off","Show Sats","pause.circle")}
        else if failed {(title,control,icon) = ("Screen reading stopped","Restart Loop Lens","pause.circle")}
        else {
            control = "Hide Sats";icon = "bitcoinsign.circle"
            if starting || displays.isEmpty {title = "Starting Loop Lens…"}
            else if let quote {title = Fiat.allCases.filter{quote.rates[$0] != nil}.map{$0.rawValue}.joined(separator:" · ")}
            else {title = everHadRate || nextRate > Date() ? "Rate unavailable. Retrying…" : "Getting the Bitcoin price…"}
        }
        let keys = shortcut.available ? "   ⌃⌥L" : ""
        action.title = control + keys;message.title = title
        settings.update(title,control,shortcut:shortcut.available)
        item.button?.toolTip = "Loop Lens: " + control + keys + "\nRight-click for settings"
        item.button?.setAccessibilityLabel("Loop Lens: " + control)
        item.button?.image = NSImage(systemSymbolName:icon,accessibilityDescription:"Loop Lens: " + title)
    }
    @objc private func toggle() {
        if waiting {
            gate.updatePermission(approved:CGPreflightScreenCaptureAccess(),waiting:&waiting)
            status()
            if waiting {NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)}
            return
        }
        if gate.paused && !CGPreflightScreenCaptureAccess() {
            guard CGRequestScreenCaptureAccess() else {
                waiting = true;gate.paused = true;status();return
            }
        }
        gate.paused = !(gate.paused || failed); failed = false
        if gate.paused {log.notice("Overlay off")} else {log.notice("Overlay on")}
        reset()
    }
    @objc private func sleepDisplay(_ note: Notification) {
        if note.name == NSWorkspace.screensDidSleepNotification { gate.screensAsleep = true }
        else { gate.sessionInactive = true }
        stop()
    }
    @objc private func wakeDisplay(_ note: Notification) {
        if note.name == NSWorkspace.screensDidWakeNotification { gate.screensAsleep = false }
        else { gate.sessionInactive = false }
        reset()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        openSettings()
        return false
    }
    private func tick() {
        ticks = (ticks + 1) % 20
        if ticks == 0 {cover.reload();appearance.reload()}
        if waiting && gate.paused && ticks == 0 && CGPreflightScreenCaptureAccess() {
            gate.updatePermission(approved:true,waiting:&waiting);status()
        }
        guard gate.allowsCapture, !failed else {return}
        if ticks == 0 {
            let approved = CGPreflightScreenCaptureAccess()
            if approved == waiting {reset();return}
        }
        guard !waiting else {return}
        if let rate = quote,!rate.valid() {apply(nil)}
        if appearance.automatic {
            for display in displays.values { display.overlay.refreshContrast() }
        }
        if !displays.isEmpty && feed == nil && Date() >= nextRate {refresh()}
    }
    private func apply(_ fresh:Quote?) {
        if let fresh, !everHadRate {
            log.notice("Verified fiat rate count: \(fresh.rates.count,privacy:.public)")
            everHadRate = true
        }
        quote = fresh;for d in displays.values {d.overlay.priceChanged(fresh)};status()
    }
    private func refresh() {
        let current = version
        feed = Task { [weak self] in
            let value = await Quote.fetch()
            guard let self,!Task.isCancelled,self.version == current else {return}
            self.feed = nil;self.nextRate = Date().addingTimeInterval(value == nil ? 20 : 60)
            if let value {self.apply(value)} else {self.status()}
        }
    }
    private func stop() {
        version += 1; starting = false;feed?.cancel();feed = nil
        for display in displays.values {display.stop()};displays.removeAll()
    }
    private func unavailable() {
        stop();waiting = !CGPreflightScreenCaptureAccess();failed = !waiting;if waiting {gate.paused = true};status();log.notice("Screen reading stopped")
    }
    @objc private func reset() {
        stop()
        guard gate.allowsCapture, !failed else {status();return}
        waiting = !CGPreflightScreenCaptureAccess()
        guard !waiting else {gate.paused = true;status();return}
        starting = true;status();let current = version
        Task { [weak self] in
            guard let self, self.version == current else {return}
            do {
                // Register a transparent, noninteractive window first. Never feed our labels back to OCR.
                self.filterAnchor.window.orderFrontRegardless()
                defer {self.filterAnchor.window.orderOut(nil)}
                let pid = ProcessInfo.processInfo.processIdentifier
                let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
                guard self.version == current else {return}
                var owner = content.applications.first(where:{$0.processID == pid}) ?? content.windows.first(where:{$0.owningApplication?.processID == pid})?.owningApplication
                if owner == nil, #available(macOS 14.4,*) {
                    let selfOnly = try await SCShareableContent.currentProcess
                    guard self.version == current else {return}
                    owner = selfOnly.applications.first(where:{$0.processID == pid})
                }
                guard let owner else {self.log.error("Could not exclude own windows");self.unavailable();return}
                self.log.notice("Own app excluded from screen reading")
                for screen in NSScreen.screens {
                    guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                          let display = content.displays.first(where:{$0.displayID == id}) else {continue}
                    let session = try DisplaySession(display:display,frame:screen.frame,exclude:[owner],output:{ [weak self] scan in
                        DispatchQueue.main.async {
                            guard let self,self.version == current else {return}
                            self.displays[id]?.overlay.set(scan,quote:self.quote)
                        }
                    },failure:{ [weak self] in
                        DispatchQueue.main.async {if self?.version == current {self?.unavailable()}}
                    })
                    session.overlay.setAutomatic(self.appearance.automatic)
                    session.overlay.setColors(self.appearance.colors)
                    session.overlay.setCover(self.cover.enabled,quote:self.quote,sameSize:self.cover.mode == .match,priceOnly:self.cover.priceOnly)
                    self.displays[id] = session
                    try await session.stream.startCapture()
                    guard self.version == current else {session.stop();return}
                }
                guard !self.displays.isEmpty else {self.unavailable();return}
                self.starting = false;self.status();self.log.notice("Screen reading started")
            } catch {if self.version == current {self.unavailable()}}
        }
    }
    func applicationWillTerminate(_ notification: Notification) {shortcut.remove();timer?.invalidate();stop()}
}

@main struct LoopLensApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = Lens();app.delegate = delegate
        withExtendedLifetime(delegate){app.run()}
    }
}

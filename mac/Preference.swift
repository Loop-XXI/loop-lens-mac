import AppKit

@MainActor final class CoverPreference: NSObject {
    enum Mode:Int {case below, fit, match}
    static let key = "coverDollarAmounts", matchKey = "matchPriceDigits"
    let menuItem = NSMenuItem(title:"Cover Fiat Prices",action:#selector(toggleCover),keyEquivalent:"")
    let matchItem = NSMenuItem(title:"Replace at Same Size",action:#selector(toggleMatch),keyEquivalent:"")
    static let strictKey = "priceOnlyUSD"
    let strictItem = NSMenuItem(title:"Price Only (Same Size)",action:#selector(toggleStrict),keyEquivalent:"")
    private(set) var priceOnly:Bool
    private let defaults:UserDefaults
    private(set) var mode:Mode
    var enabled:Bool {priceOnly || mode != .below}
    var onChange:((Bool)->Void)?
    private static func read(_ prefs:UserDefaults) -> Mode {
        prefs.bool(forKey:key) ? (prefs.bool(forKey:matchKey) ? .match : .fit) : .below
    }
    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults;mode = Self.read(defaults);priceOnly = defaults.bool(forKey:Self.strictKey)
        super.init()
        menuItem.target = self;matchItem.target = self;strictItem.target = self;sync()
        strictItem.toolTip = "Only replace USD inside its own bounds. Skip prices that cannot fit."
        menuItem.toolTip = "Replace the price with a label sized to fit."
        matchItem.toolTip = "Match the printed digits. Leave the original price if the full label won't fit."
    }
    private func sync() {
        menuItem.state = !priceOnly && mode == .fit ? .on : .off
        matchItem.state = !priceOnly && mode == .match ? .on : .off
        strictItem.state = priceOnly ? .on : .off
    }
    func select(_ choice:Mode) {
        defaults.set(false,forKey:Self.strictKey)
        defaults.set(choice == .match,forKey:Self.matchKey)
        defaults.set(choice != .below,forKey:Self.key)
        reload()
    }
    @objc func toggleStrict() {defaults.set(!priceOnly,forKey:Self.strictKey);reload()}
    @objc private func toggleCover() {select(!priceOnly && mode == .fit ? .below : .fit)}
    @objc private func toggleMatch() {select(!priceOnly && mode == .match ? .below : .match)}
    func reload() {
        let next = Self.read(defaults)
        let strict = defaults.bool(forKey:Self.strictKey)
        guard next != mode || strict != priceOnly else {return}
        mode = next;priceOnly = strict;sync();onChange?(enabled)
    }
}

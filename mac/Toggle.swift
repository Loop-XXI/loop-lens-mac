import AppKit
import Carbon.HIToolbox

// Register one chord with macOS, never a keyboard listener. If another app
// owns the chord, the menu-bar button still works. Release each registration.
@MainActor final class LensShortcut {
    static let signature: UInt32 = 0x4c584c53
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    private var callback: (() -> Void)?
    var available: Bool { key != nil }
    @discardableResult func install(_ action: @escaping () -> Void) -> Bool {
        remove()
        let target = GetApplicationEventTarget()
        let specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(target, { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr else {return OSStatus(eventNotHandledErr)}
            let kind = GetEventKind(event)
            return MainActor.assumeIsolated {
                let owner = Unmanaged<LensShortcut>.fromOpaque(pointer).takeUnretainedValue()
                return owner.handle(id, kind:kind)
            }
        }, specs.count, specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else {return false}
        let id = EventHotKeyID(signature:Self.signature,id:1)
        guard RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey), id, target,
                                   OptionBits(kEventHotKeyExclusive), &key) == noErr else {remove();return false}
        callback = action
        return true
    }
    private func handle(_ id: EventHotKeyID, kind: UInt32) -> OSStatus {
        guard id.signature == Self.signature, id.id == 1 else {return OSStatus(eventNotHandledErr)}
        if kind == UInt32(kEventHotKeyReleased) {held = false}
        else if !held {held = true;callback?()}
        return noErr
    }
    func remove() {
        if let key {UnregisterEventHotKey(key); self.key = nil}
        if let handler {RemoveEventHandler(handler); self.handler = nil}
        held = false;callback = nil
    }
}

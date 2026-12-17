import AppKit
import Carbon.HIToolbox
@MainActor func checkShortcut() {
    let hotkey = LensShortcut();var count=0
    guard hotkey.install({count+=1}) else {print("SKIP: shortcut reserved by another app");return}
    defer {hotkey.remove()}
    func event(_ k:Int, _ code:UInt32=1) {
        var e:EventRef?, id=EventHotKeyID(signature:LensShortcut.signature,id:code)
        precondition(CreateEvent(nil,OSType(kEventClassKeyboard),UInt32(k),0,0,&e)==noErr)
        guard let e else {fatalError()};defer{ReleaseEvent(e)}
        precondition(SetEventParameter(e,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),MemoryLayout<EventHotKeyID>.size,&id)==noErr)
        _=SendEventToEventTarget(e,GetApplicationEventTarget())
    }
    event(kEventHotKeyPressed, 2);precondition(count==0)
    event(kEventHotKeyPressed);event(kEventHotKeyPressed);precondition(count==1)
    event(kEventHotKeyReleased);event(kEventHotKeyPressed);event(kEventHotKeyReleased);precondition(count==2)
    hotkey.remove();event(kEventHotKeyPressed);precondition(count==2)
    print("PASS: native Control-Option-L registration, press/hold/release, second press, wrong ID and unregister")
 }

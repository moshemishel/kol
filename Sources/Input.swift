import Cocoa

/// Global keyboard listener (needs the Accessibility permission).
/// It can swallow keys (Esc and slips while recording); everything else passes through untouched.
final class EventTap {
    var onRightAlt: ((Bool, CGEventFlags) -> Void)?   // true = pressed, false = released
    var onOtherModifier: ((Int64, CGEventFlags) -> Void)?   // any other modifier key went down or up (its keycode)
    var onKeyDown: ((CGEvent) -> Bool)?          // return true to swallow the key
    private var port: CFMachPort?

    func start() -> Bool {
        if port != nil { return true }
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let p = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, ctx in
                Unmanaged<EventTap>.fromOpaque(ctx!).takeUnretainedValue().handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        port = p
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, p, 0), .commonModes)
        CGEvent.tapEnable(tap: p, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }   // macOS switched us off: switch back on
            klog("event tap re-enabled")
        case .keyDown:
            guard e.getIntegerValueField(.eventSourceUserData) != syntheticMarker else { break }
            if onKeyDown?(e) == true { return nil }
        case .flagsChanged:
            let code = e.getIntegerValueField(.keyboardEventKeycode)
            if code == Key.rightAlt {
                onRightAlt?(e.flags.rawValue & rightAltMask != 0, e.flags)
            } else {
                onOtherModifier?(code, e.flags)
            }
        default:
            break
        }
        return Unmanaged.passUnretained(e)
    }
}

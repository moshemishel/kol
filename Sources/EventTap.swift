import Cocoa

/// Key codes and modifier bits Kol reads (physical keys: the same under every keyboard layout).
enum KeyCode {
    static let rightOption: Int64 = 61, rightCommand: Int64 = 54
    static let esc: Int64 = 53, ret: Int64 = 36, enter: Int64 = 76
    static let delete: Int64 = 51, forwardDelete: Int64 = 117
    static let v: Int64 = 9, c: Int64 = 8

    static let rightOptionBit: UInt64 = 0x40    // NX_DEVICERALTKEYMASK
    static let leftOptionBit: UInt64 = 0x20     // NX_DEVICELALTKEYMASK
    static let rightCommandBit: UInt64 = 0x10   // NX_DEVICERCMDKEYMASK

    /// Tags Kol's own ⌘V / ⌘C, so the tap lets them through untouched.
    static let syntheticMarker: Int64 = 0x4B4F4C
}

/// A key event, as the gestures read it.
enum KeyEvent {
    case rightOption(down: Bool, flags: UInt64)
    case modifier(code: Int64, flags: UInt64)    // any other modifier key went down or up
    case key(code: Int64, flags: UInt64)
}

/// What the tap does with the event.
enum KeyAnswer: Equatable {
    case pass
    case swallow
    case retag(flags: UInt64)   // with other modifier flags (⌘⇥ during a hold, without the held ⌥)
}

/// The global keyboard listener (needs the Accessibility permission). It turns raw events into `KeyEvent`s and does
/// what the answer says, synchronously: the handler must be quick and never touch Accessibility or the disk.
/// Accessibility revoked and granted again leaves a dead tap behind: `start()` then makes a new one.
final class EventTap {
    var handler: ((KeyEvent) -> KeyAnswer)?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// A tap that macOS still delivers to.
    var isOn: Bool { port.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if isOn { return true }
        if port != nil { stop(); klog("event tap: the old tap was dead — making a new one") }
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let p = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, ctx in
                Unmanaged<EventTap>.fromOpaque(ctx!).takeUnretainedValue().handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, p, 0)
        port = p
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: p, enable: true)
        return true
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let event: KeyEvent
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }   // macOS switched us off: switch back on
            klog("event tap re-enabled")
            return Unmanaged.passUnretained(e)
        case .keyDown:
            guard e.getIntegerValueField(.eventSourceUserData) != KeyCode.syntheticMarker else { return Unmanaged.passUnretained(e) }
            event = .key(code: e.getIntegerValueField(.keyboardEventKeycode), flags: e.flags.rawValue)
        case .flagsChanged:
            let code = e.getIntegerValueField(.keyboardEventKeycode), flags = e.flags.rawValue
            event = code == KeyCode.rightOption
                ? .rightOption(down: flags & KeyCode.rightOptionBit != 0, flags: flags)
                : .modifier(code: code, flags: flags)
        default:
            return Unmanaged.passUnretained(e)
        }
        switch handler?(event) ?? .pass {
        case .pass: break
        case .swallow: return nil
        case .retag(let flags): e.flags = CGEventFlags(rawValue: flags)
        }
        return Unmanaged.passUnretained(e)
    }
}

import Cocoa

/// Getting the text into the app you are in.
///  1. Target  — is the caret in a text field? (Accessibility, just before pasting)
///  2. Spacing — a space in front when the text would otherwise stick to the word before the caret
///  3. Paster  — ⌘V, then the user's clipboard goes back
///  4. Selection — the selected text, for a ⌘ command (Accessibility, or a quick ⌘C)

/// What is under the caret.
enum Target {
    enum Kind: String { case text, notText = "no-text-field", unknown }
    struct Info { var kind: Kind; var role: String; var before: Character?; var app = "" }

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// Things that surely don't take typing. Anything unclear still gets the paste, as before.
    static let nonTextRoles: Set<String> = [
        "AXButton", "AXList", "AXOutline", "AXTable", "AXRow", "AXCell", "AXColumn", "AXImage", "AXStaticText",
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXSlider", "AXTabGroup", "AXToolbar",
        "AXBrowser", "AXLink", "AXMenuItem", "AXDisclosureTriangle",
    ]
    /// Terminals: their "selection" is not the input cursor, and a leading space changes shell behaviour.
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty", "io.alacritty",
    ]

    /// The decision, from what Accessibility reported (checked by `--selftest unit`).
    static func classify(role: String, hasCaret: Bool, finder: Bool) -> Kind {
        if hasCaret || textRoles.contains(role) { return .text }
        if nonTextRoles.contains(role) || finder { return .notText }   // Finder and the desktop: no caret, no text
        return .unknown
    }

    static func inspect() -> Info {
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.bundleIdentifier ?? ""
        if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return Info(kind: .unknown, role: "Kol", before: nil, app: app)   // our own window: asking ourselves would block
        }
        let finder = app == "com.apple.finder"
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        guard let ref = attr(sys, kAXFocusedUIElementAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return Info(kind: finder ? .notText : .unknown, role: "none", before: nil, app: app)
        }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.2)
        let role = attr(el, kAXRoleAttribute) as? String ?? "?"
        let caret = selection(el)
        let kind = classify(role: role, hasCaret: caret != nil, finder: finder)
        var before: Character?
        if kind == .text, let c = caret, c.location > 0, !terminals.contains(front?.bundleIdentifier ?? "") {
            before = character(el, at: c.location - 1)
        }
        return Info(kind: kind, role: role, before: before, app: app)
    }

    enum Selected { case text(String), none, unknown }

    /// The selected text in the app you are in, as Accessibility reports it.
    /// none = surely nothing selected (an empty selection range); unknown = the app doesn't say.
    static func selected() -> Selected {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return .none }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        guard let ref = attr(sys, kAXFocusedUIElementAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return .unknown
        }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.2)
        if let t = attr(el, kAXSelectedTextAttribute) as? String, !t.isEmpty { return .text(t) }
        if let r = selection(el), r.length == 0 { return .none }
        return .unknown
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func selection(_ el: AXUIElement) -> CFRange? {
        guard let v = attr(el, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
    }

    /// The character at a UTF-16 position: asked for directly, or read from a small field's value.
    private static func character(_ el: AXUIElement, at i: Int) -> Character? {
        var r = CFRange(location: i, length: 1)
        if let arg = AXValueCreate(.cfRange, &r) {
            var v: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString,
                                                          arg, &v) == .success, let s = v as? String, let c = s.last {
                return c
            }
        }
        guard let n = attr(el, kAXNumberOfCharactersAttribute) as? Int, n < 50_000, i < n,   // size first: no
              let s = attr(el, kAXValueAttribute) as? String else { return nil }               // huge document copies
        let u = s.utf16
        guard i < u.count else { return nil }
        return String(utf16CodeUnits: [u[u.index(u.startIndex, offsetBy: i)]], count: 1).first
    }
}

enum Spacing {
    /// Chat messages don't end with a period: "נדבר מחר." → "נדבר מחר". "…", "?" and "!" stay.
    static func withoutFinalPeriod(_ text: String) -> String {
        var t = text
        while let c = t.last, c.isWhitespace { t.removeLast() }
        guard t.hasSuffix("."), !t.hasSuffix("..") else { return text }
        t.removeLast()
        return t
    }

    /// " " when the text would otherwise stick to what is before the caret ("שלום" + "מה" → "שלום מה").
    static func lead(before: Character?, text: String) -> String {
        guard let b = before, let f = text.first, !b.isWhitespace, !f.isWhitespace else { return "" }
        let afterWord = b.isLetter || b.isNumber || ".,;:!?)]}…".contains(b)
        let startsWord = f.isLetter || f.isNumber || f == "("
        return afterWord && startsWord ? " " : ""
    }
}

/// The selected text, for a ⌘ command. Accessibility first; apps that don't say get a quick ⌘C,
/// and the user's clipboard goes back right after. nil = nothing selected.
enum Selection {
    static func read(done: @escaping (String?) -> Void) {
        switch Target.selected() {
        case .text(let t): done(t)
        case .none: done(nil)
        case .unknown: copy(done)
        }
    }

    private static func copy(_ done: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let saved = Paster.save(pb)
        let before = pb.changeCount
        Paster.post(Key.c)
        var waited = 0
        func check() {
            if pb.changeCount == before, waited < 12 {   // up to ~0.35 s for the app to copy
                waited += 1
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { check() }
            }
            guard pb.changeCount != before else { return done(nil) }   // nothing was copied: nothing selected
            let t = pb.string(forType: .string)
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
            done(t?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? t : nil)
        }
        check()
    }
}

/// Pastes text into the focused app, then puts the user's clipboard back.
enum Paster {
    /// A copy of everything on the clipboard, to put back later.
    static func save(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).compactMap { item in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy.types.isEmpty ? nil : copy
        }
    }

    /// The text being pasted right now. The clipboard holds a promise of it, so we learn when the app reads it.
    private static var pending: Promise?

    /// restore: false → the text stays on the clipboard (a normal copy), for when the ⌘V may land nowhere.
    ///
    /// The user's clipboard goes back only AFTER the app has read our text. A fixed 0.35 s was too short for a
    /// busy browser tab (2026-11-30): it read the clipboard after the restore and pasted the user's older copy
    /// (an earlier dictation copied from the history menu) instead of the new dictation.
    /// Nothing read within 3 s → the ⌘V landed nowhere: the result stays on the clipboard for the user's own ⌘V.
    static func paste(_ text: String, restore: Bool = true) {
        let pb = NSPasteboard.general
        guard restore else { copy(text); return post(Key.v) }
        let saved = save(pb)
        let promise = Promise(text)
        pending = promise
        pb.clearContents()
        pb.writeObjects([promise.item()])
        let cc = pb.changeCount
        let sent = Date()
        post(Key.v)
        func check() {
            guard pb.changeCount == cc else { pending = nil; return }   // the user copied something meanwhile: keep theirs
            let waited = Date().timeIntervalSince(sent)
            if let read = promise.readAt {
                // a moment after the read, for an app that asks twice; never sooner than before (0.35 s)
                guard Date().timeIntervalSince(read) >= 0.25, waited >= 0.35 else { return again() }
                klog(String(format: "paste: read after %.2fs — clipboard restored", read.timeIntervalSince(sent)))
                pb.clearContents()
                if !saved.isEmpty { pb.writeObjects(saved) }
                pending = nil
            } else if waited >= 3 {
                klog("paste: not read in 3s — the result stays on the clipboard")
                copy(text)   // real data instead of the promise, so it outlives us
                pending = nil
            } else {
                again()
            }
        }
        func again() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { check() } }
        again()
    }

    /// A clipboard item whose text is handed over only when an app asks for it — and remembers when that was.
    final class Promise: NSObject, NSPasteboardItemDataProvider {
        let text: String
        private(set) var readAt: Date?
        init(_ text: String) { self.text = text }

        func item() -> NSPasteboardItem {
            let item = NSPasteboardItem()
            item.setDataProvider(self, forTypes: [.string])
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))   // clipboard managers skip it
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            return item
        }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            if readAt == nil { readAt = Date() }
            item.setString(text, forType: type)
        }

        func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}
    }

    /// A normal copy: it stays on the clipboard for the user's own ⌘V.
    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    /// ⌘ + a key (V, C) by physical key code, so it works under the Hebrew layout too.
    static func post(_ key: Int64) {
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            e.post(tap: .cghidEventTap)
        }
    }
}

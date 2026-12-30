import Cocoa

/// What is under the caret, read through Accessibility just before a paste. Never called inside the event tap:
/// it runs on its own queue (AX calls are messages to the other app; each may wait up to 0.2s).
enum Target {
    enum Kind: String { case text, notText = "no-text-field", unknown }
    struct Info { var kind: Kind; var role: String; var before: Character?; var app = "" }

    /// The app in front, read on main (NSWorkspace) and handed to the AX queue.
    struct App { let pid: pid_t; let bundle: String; var isKol: Bool { pid == ProcessInfo.processInfo.processIdentifier } }
    @MainActor static func front() -> App? {
        NSWorkspace.shared.frontmostApplication.map { App(pid: $0.processIdentifier, bundle: $0.bundleIdentifier ?? "") }
    }

    /// The AX reads' own queue: never the main thread, which also runs the keyboard tap.
    static let queue = DispatchQueue(label: "kol.ax", qos: .userInitiated)

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// Things that surely don't take typing. Anything unclear still gets the paste.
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
    /// A caret alone proves nothing: Chromium reports one for a read-only page, a button or a slider, and Finder for its
    /// file list (measured 2026-12-28). It only keeps such an element from being surely not text.
    static func classify(role: String, editable: Bool, hasCaret: Bool, finder: Bool) -> Kind {
        if textRoles.contains(role) { return .text }
        if finder { return .notText }   // a name being edited there is a text field, by its role
        if editable { return .text }
        if nonTextRoles.contains(role), !hasCaret { return .notText }
        return .unknown
    }

    /// On `queue`.
    static func inspect(_ front: App?) -> Info {
        let app = front?.bundle ?? ""
        if front?.isKol == true { return Info(kind: .unknown, role: "Kol", before: nil, app: app) }   // asking ourselves would block
        let finder = app == "com.apple.finder"
        guard let el = focused() else { return Info(kind: finder ? .notText : .unknown, role: "none", before: nil, app: app) }
        let role = attr(el, kAXRoleAttribute) as? String ?? "?"
        let caret = selectedRange(el)
        // Chromium's and Electron's word for an editor with a role of its own (it names the element itself too)
        let editable = !textRoles.contains(role) && !finder && attr(el, "AXEditableAncestor") != nil
        let kind = classify(role: role, editable: editable, hasCaret: caret != nil, finder: finder)
        var before: Character?
        if kind != .notText, let c = caret, c.location > 0, !terminals.contains(app) {
            before = character(el, at: c.location - 1)
        }
        return Info(kind: kind, role: role, before: before, app: app)
    }

    enum Selected { case text(String), none, unknown }

    /// The selected text in the app in front, as Accessibility reports it. On `queue`.
    /// none = surely nothing selected (an empty selection range); unknown = the app doesn't say.
    static func selected(_ front: App?) -> Selected {
        if front?.isKol == true { return .none }
        guard let el = focused() else { return .unknown }
        if let t = attr(el, kAXSelectedTextAttribute) as? String, !t.isEmpty { return .text(t) }
        if let r = selectedRange(el), r.length == 0 { return .none }
        return .unknown
    }

    private static func focused() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        guard let ref = attr(sys, kAXFocusedUIElementAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.2)
        return el
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func selectedRange(_ el: AXUIElement) -> CFRange? {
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

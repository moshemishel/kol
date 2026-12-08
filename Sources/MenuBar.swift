import Cocoa

/// The microphone icon in the menu bar. A click opens Kol's window (on the page seen last); a click while the
/// window is in front closes it. No menu (owner, 2026-12-08: "the menu is redundant, the window has everything"):
/// the warnings that the menu's first line held are a bar at the top of the window (`Controller.attention`),
/// the history and the counter are the window's היסטוריה page, and quitting is at the bottom of הגדרות.
///   red icon  = recording · orange dot = an error you haven't seen (opening the window = seen)
final class MenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private unowned let c: Controller
    private var badge = false
    private var recording = false

    init(_ c: Controller) {
        self.c = c
        super.init()
        item.autosaveName = "kol"                    // macOS keeps the icon's position
        item.button?.target = self
        item.button?.action = #selector(click)
        item.button?.toolTip = "Kol"
        refresh()
    }

    func setRecording(_ on: Bool) { recording = on; refresh() }
    func setBadge(_ on: Bool) { badge = on; refresh() }

    @objc private func click() {
        setBadge(false)
        c.toggleWindow()
    }

    private func refresh() {
        guard let b = item.button else { return }
        let img = NSImage(systemSymbolName: recording ? "mic.fill" : "mic", accessibilityDescription: "Kol")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        img?.isTemplate = true
        b.image = img
        b.contentTintColor = recording ? .systemRed : nil
        b.imagePosition = badge ? .imageLeading : .imageOnly
        b.attributedTitle = badge
            ? NSAttributedString(string: "•", attributes: [.foregroundColor: NSColor.systemOrange,
                                                            .font: NSFont.menuBarFont(ofSize: 0)])
            : NSAttributedString(string: "")
    }

    static func openPrivacy(_ anchor: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(u)
        }
    }
}

extension Controller {
    /// The one thing that needs attention now, shown as a bar at the top of the window — or nil.
    func attention() -> SettingsModel.Attention? {
        if micStatus == .denied || micStatus == .restricted {
            return .init(text: "חסרה הרשאת מיקרופון", button: "לפתיחת ההגדרות") { MenuBar.openPrivacy("Privacy_Microphone") }
        }
        if !accessibilityOK {
            return .init(text: "חסרה הרשאת נגישות", button: "לפתיחת ההגדרות") { MenuBar.openPrivacy("Privacy_Accessibility") }
        }
        if Keychain.apiKey() == nil {
            return .init(text: "חסר מפתח OpenAI", button: "להוספת מפתח") { [unowned self] in openKeyPlace() }
        }
        if unsent != nil {
            return .init(text: "ההקלטה האחרונה לא נשלחה", button: "שליחה חוזרת") { [unowned self] in resend() }
        }
        if let e = stats.error {
            return .init(text: "\(e.short) · \u{2066}\(e.at)\u{2069}", button: "הלוג", detail: e.detail,
                         dismiss: { [unowned self] in clearError() }) { NSWorkspace.shared.open(Log.url) }
        }
        return nil
    }
}

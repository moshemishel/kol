import Cocoa

/// The microphone icon in the menu bar. A click opens Kol's window, or closes it when it is in front.
/// No menu (a decision: "the menu is redundant, the window has everything") — warnings are a bar in the window.
///   red icon = recording · orange dot = a failure not seen yet (opening the window = seen)
@MainActor final class StatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let onClick: () -> Void

    var recording = false { didSet { if recording != oldValue { redraw() } } }
    var badge = false { didSet { if badge != oldValue { redraw() } } }

    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init()
        item.autosaveName = "kol"                    // macOS keeps the icon's position
        item.button?.target = self
        item.button?.action = #selector(click)
        item.button?.toolTip = "Kol"
        redraw()
    }

    @objc private func click() {
        badge = false
        onClick()
    }

    private func redraw() {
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
}

import Cocoa

/// The text of a transcribed recording, to read: a dark card above the pill's spot, in the pill's colours.
/// A voice message is read, not typed, so it is shown here instead of being pasted. Already copied, or a copy button.
/// Closes with Esc, its ✕, or by itself after a reading time (not while the mouse is over it). RAM only.
final class Card: NSObject {
    static let width: CGFloat = 520, pad: CGFloat = 16, radius: CGFloat = 14, gap: CGFloat = 8

    private var panel: CardPanel?
    private var closeTimer: DispatchWorkItem?
    private var text = ""
    var isShown: Bool { panel != nil }

    /// title: one line above the text ("הודעה קולית · 0:26"). copied: it is on the clipboard already; else a copy button.
    func show(_ text: String, title: String, copied: Bool) {
        close(animated: false)
        self.text = text
        let footer = copied ? "הועתק · לסגירה: \u{2066}Esc\u{2069}" : "לסגירה: \u{2066}Esc\u{2069}"
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vis = screen.visibleFrame
        let w = min(Card.width, vis.width - 40)
        let inner = w - 2 * Card.pad

        let body = NSTextView(frame: NSRect(x: 0, y: 0, width: inner, height: 10))
        body.isEditable = false
        body.isSelectable = true
        body.drawsBackground = false
        body.textContainerInset = .zero
        body.textContainer?.lineFragmentPadding = 0
        body.textContainer?.widthTracksTextView = true
        let para = NSMutableParagraphStyle()
        para.alignment = .natural                 // Hebrew right, English left, each paragraph by its own language
        para.baseWritingDirection = .natural
        para.lineSpacing = 3
        body.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(white: 1, alpha: 0.95), .paragraphStyle: para,
        ]))
        body.layoutManager?.ensureLayout(for: body.textContainer!)
        let textH = ceil(body.layoutManager?.usedRect(for: body.textContainer!).height ?? 20)
        let shownH = min(textH, vis.height * 0.4)

        let titleH: CGFloat = 18, footH: CGFloat = 16
        let h = Card.pad + titleH + Card.gap + shownH + Card.gap + footH + Card.pad
        let view = CardView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        view.onHover = { [weak self] inside in inside ? self?.closeTimer?.cancel() : self?.armClose(6) }

        let scroll = NSScrollView(frame: NSRect(x: Card.pad, y: Card.pad + footH + Card.gap, width: inner, height: shownH))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = textH > shownH
        scroll.scrollerStyle = .overlay
        body.frame.size.height = max(textH, shownH)
        scroll.documentView = body
        view.addSubview(scroll)

        view.addSubview(label(title, size: 12, alpha: 0.6,
                              frame: NSRect(x: Card.pad + 22, y: h - Card.pad - titleH, width: inner - 22, height: titleH)))
        view.addSubview(label(footer, size: 11, alpha: 0.45,
                              frame: NSRect(x: Card.pad, y: Card.pad, width: inner, height: footH)))
        let x = NSButton(frame: NSRect(x: Card.pad - 4, y: h - Card.pad - titleH, width: 20, height: titleH))
        x.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "סגירה")
        x.contentTintColor = NSColor(white: 1, alpha: 0.55)
        x.isBordered = false
        x.target = self
        x.action = #selector(closeClicked)
        view.addSubview(x)
        if !copied {
            let b = NSButton(title: "העתקה", target: self, action: #selector(copyClicked(_:)))
            b.isBordered = false
            b.attributedTitle = NSAttributedString(string: "העתקה", attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: 0.9)])
            b.sizeToFit()
            b.frame = NSRect(x: Card.pad, y: Card.pad - 2, width: b.frame.width + 4, height: footH + 4)
            view.addSubview(b)
        }

        let p = Pill.overlay(CardPanel.self)   // a new window each time, like the pill (the Space bug)
        p.hasShadow = true
        p.contentView = view
        let y = vis.minY + Pill.bottom + Pill.h + 14   // above the pill's usual spot, so both can show
        let target = NSRect(x: (vis.midX - w / 2).rounded(), y: y.rounded(), width: w, height: h)
        p.setFrame(target.offsetBy(dx: 0, dy: -8), display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().setFrame(target, display: true)
            p.animator().alphaValue = 1
        }
        panel = p
        armClose(Card.readingTime(text))
    }

    /// Long enough to read it: 8s, plus about 3 words a second, at most 2 minutes.
    static func readingTime(_ text: String) -> Double {
        min(8 + Double(Usage.words(in: text)) / 3, 120)
    }

    func close(animated: Bool = true) {
        closeTimer?.cancel()
        closeTimer = nil
        guard let p = panel else { return }
        panel = nil
        guard animated else { p.orderOut(nil); p.close(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            p.animator().alphaValue = 0
        }, completionHandler: { p.orderOut(nil); p.close() })
    }

    @objc private func closeClicked() { close() }

    @objc private func copyClicked(_ b: NSButton) {
        Paster.copy(text)
        b.attributedTitle = NSAttributedString(string: "הועתק", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: 0.55)])
    }

    private func armClose(_ secs: Double) {
        closeTimer?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close() }
        closeTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    private func label(_ s: String, size: CGFloat, alpha: CGFloat, frame: NSRect) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: size)
        l.textColor = NSColor(white: 1, alpha: alpha)
        l.alignment = .right
        l.baseWritingDirection = .rightToLeft
        l.lineBreakMode = .byTruncatingTail
        l.frame = frame
        return l
    }
}

/// Can take the mouse (scroll, select) without bringing Kol forward: the app you were in stays in front.
private final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class CardView: NSView {
    var onHover: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Pill.bg.withAlphaComponent(0.985).cgColor   // text behind it must not show through
        layer?.cornerRadius = Card.radius
        layer?.borderWidth = 1
        layer?.borderColor = Pill.stroke.cgColor
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

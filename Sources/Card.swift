import Cocoa

/// A text to read: a dark card above the pill's spot, in the pill's colours. A voice message and the Mac's sound are
/// read, not typed, and a dictation may find no text field: they are shown here, with a copy button.
/// Closes with Esc, its ✕, or by itself after a reading time that pauses while the mouse is over it. RAM only.
/// Laid out in the UI's direction: the title and the footer on the leading side, ✕ and the copy button on the trailing one.
@MainActor final class Card: NSObject {
    static let width: CGFloat = 520, pad: CGFloat = 16, radius: CGFloat = 14, gap: CGFloat = 8
    static let titleH: CGFloat = 18, footH: CGFloat = 16, closeW: CGFloat = 20

    private var panel: CardPanel?
    /// What it shows now; nil: it is closed.
    private(set) var title: CardTitle?
    private var text = ""
    private var closeTimer: DispatchWorkItem?
    private var closesAt = 0.0          // now() when the reading time ends
    private var pausedLeft: Double?     // the reading time left, while the mouse is over the card

    var isShown: Bool { panel != nil }

    /// copied: it is on the clipboard already, and the footer says so.
    func show(_ text: String, title: CardTitle, copied: Bool) {
        close(animated: false)
        self.text = text
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vis = screen.visibleFrame
        let view = makeView(text, title: title, copied: copied, width: min(Card.width, vis.width - 40), maxTextHeight: vis.height * 0.4)
        view.onHover = { [weak self] inside in inside ? self?.pause() : self?.resume() }
        let w = view.frame.width, h = view.frame.height

        let p = Pill.overlay(CardPanel.self)   // a new window each time, like the pill (the Space bug)
        p.hasShadow = true
        p.becomesKeyOnlyIfNeeded = true   // a click on Copy leaves the keyboard with the app in front, for the ⌘V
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
        self.title = title
        armClose(title == .maybePasted ? Card.glance : Card.readingTime(text))
    }

    /// The card's content; the snapshots draw it too.
    func makeView(_ text: String, title: CardTitle, copied: Bool, width w: CGFloat, maxTextHeight: CGFloat) -> CardView {
        let inner = w - 2 * Card.pad
        let rtl = Loc.isRTL
        /// A frame given from the leading edge, mirrored in a right-to-left UI.
        func place(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
            NSRect(x: rtl ? w - x - width : x, y: y, width: width, height: height)
        }

        let body = textView(text, width: inner)
        let textH = ceil(body.layoutManager.map { $0.usedRect(for: body.textContainer!).height } ?? 20)
        let shownH = min(textH, maxTextHeight)
        let h = Card.pad + Card.titleH + Card.gap + shownH + Card.gap + Card.footH + Card.pad

        let view = CardView(frame: NSRect(x: 0, y: 0, width: w, height: h))

        let scroll = NSScrollView(frame: NSRect(x: Card.pad, y: Card.pad + Card.footH + Card.gap, width: inner, height: shownH))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = textH > shownH
        scroll.scrollerStyle = .overlay
        body.frame.size.height = max(textH, shownH)
        scroll.documentView = body
        view.addSubview(scroll)

        let titleY = h - Card.pad - Card.titleH
        view.addSubview(label(title.text, size: 12, alpha: 0.6,
                              frame: place(Card.pad, titleY, inner - Card.closeW - 4, Card.titleH)))
        let footer = copied ? tr("Copied · Esc to close", "הועתק · לסגירה: \(ltr("Esc"))") : tr("Esc to close", "לסגירה: \(ltr("Esc"))")
        view.addSubview(label(footer, size: 11, alpha: 0.45, frame: place(Card.pad, Card.pad, inner, Card.footH)))

        let x = NSButton(frame: place(w - Card.pad - Card.closeW + 4, titleY, Card.closeW, Card.titleH))
        x.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: tr("Close", "סגירה"))
        x.contentTintColor = NSColor(white: 1, alpha: 0.55)
        x.isBordered = false
        x.target = self
        x.action = #selector(closeClicked)
        view.addSubview(x)
        // also when it is copied: the clipboard may have changed since
        let b = NSButton(title: "", target: self, action: #selector(copyClicked(_:)))
        b.isBordered = false
        b.attributedTitle = buttonTitle(tr("Copy", "העתקה"), alpha: 0.9)
        b.sizeToFit()
        let bw = b.frame.width + 4
        b.frame = place(w - Card.pad - bw, Card.pad - 2, bw, Card.footH + 4)
        view.addSubview(b)
        return view
    }

    /// The text is probably in the app already: only long enough to notice that it isn't.
    static let glance: TimeInterval = 8

    /// Long enough to read it: 8s, plus about 3 words a second, at most 2 minutes.
    nonisolated static func readingTime(_ text: String) -> Double {
        min(8 + Double(Words.count(text)) / 3, 120)
    }

    func close(animated: Bool = true) {
        closeTimer?.cancel()
        closeTimer = nil
        pausedLeft = nil
        guard let p = panel else { return }
        panel = nil
        title = nil
        guard animated else { p.orderOut(nil); p.close(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            p.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { p.orderOut(nil); p.close() } })
    }

    // MARK: - the reading time

    private func armClose(_ secs: Double) {
        closeTimer?.cancel()
        closesAt = now() + secs
        let w = DispatchWorkItem { [weak self] in self?.close() }
        closeTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    /// The mouse is over the card: the clock stops.
    private func pause() {
        guard panel != nil, pausedLeft == nil else { return }
        pausedLeft = max(closesAt - now(), 0)
        closeTimer?.cancel()
        closeTimer = nil
    }

    /// The mouse left: the clock goes on from where it stopped, with a moment at least to move back.
    private func resume() {
        guard panel != nil, let left = pausedLeft else { return }
        pausedLeft = nil
        armClose(max(left, 2))
    }

    // MARK: - parts

    @objc private func closeClicked() { close() }

    @objc private func copyClicked(_ b: NSButton) {
        Paster.copy(text)
        b.attributedTitle = buttonTitle(tr("Copied", "הועתק"), alpha: 0.55)
    }

    private func buttonTitle(_ s: String, alpha: CGFloat) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                                   .foregroundColor: NSColor(white: 1, alpha: alpha)])
    }

    /// The transcript: each paragraph aligned by its own language (Hebrew right, English left), whatever the UI's.
    private func textView(_ text: String, width: CGFloat) -> NSTextView {
        let body = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 10))
        body.isEditable = false
        body.isSelectable = true
        body.drawsBackground = false
        body.textContainerInset = .zero
        body.textContainer?.lineFragmentPadding = 0
        body.textContainer?.widthTracksTextView = true
        let para = NSMutableParagraphStyle()
        para.alignment = .natural
        para.baseWritingDirection = .natural
        para.lineSpacing = 3
        body.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(white: 1, alpha: 0.95), .paragraphStyle: para,
        ]))
        if let c = body.textContainer { body.layoutManager?.ensureLayout(for: c) }
        return body
    }

    /// A line of the card's own words, in the UI's direction.
    private func label(_ s: String, size: CGFloat, alpha: CGFloat, frame: NSRect) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: size)
        l.textColor = NSColor(white: 1, alpha: alpha)
        l.alignment = Loc.isRTL ? .right : .left
        l.baseWritingDirection = Loc.writingDirection
        l.lineBreakMode = .byTruncatingTail
        l.frame = frame
        return l
    }
}

/// Can take the mouse (scroll, select) without bringing Kol forward: the app you were in stays in front.
private final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class CardView: NSView {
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

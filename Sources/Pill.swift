import Cocoa

/// The small status pill — the app's only visual surface.
///  • slides up softly when it appears, morphs its width when the text changes, sinks away when done
///  • while recording, four bars follow your real voice level (flat bars = the mic hears nothing)
///  • can be dragged anywhere: menu › "מיקום הכדור…"; the spot is saved (relative to the screen)
/// Rule: every pill string starts with Hebrew (a Latin start flips the whole line to LTR).
/// Ownership: hide(owner: job) only hides that job's pill, so a finishing older job never wipes
/// the pill of a recording in progress.
final class Pill: NSObject, NSWindowDelegate {
    enum Kind { case warming, rec, locked, listen, busy, error, info }

    static let h: CGFloat = 34, padX: CGFloat = 14, dotR: CGFloat = 4.5, gap: CGFloat = 9
    static let bottom: CGFloat = 28, margin: CGFloat = 12, minW: CGFloat = 116   // rec and busy share one width
    static let barCount = 4, barW: CGFloat = 3, barGap: CGFloat = 2, barMinH: CGFloat = 4, barMaxH: CGFloat = 16

    static let bg = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 0.94)
    static let stroke = NSColor(white: 1, alpha: 0.10)
    static let red = NSColor(srgbRed: 1.00, green: 0.27, blue: 0.27, alpha: 1)
    static let blue = NSColor(srgbRed: 0.42, green: 0.56, blue: 1.00, alpha: 1)
    static let orange = NSColor(srgbRed: 1.00, green: 0.62, blue: 0.18, alpha: 1)
    static let grey = NSColor(white: 0.6, alpha: 1)

    private struct Style {
        var color: NSColor
        var text = ""
        var pulse: Double? = nil
        var depth: CGFloat = 0
        var stroke: NSColor? = nil
        var meter = false
    }

    private static func style(_ k: Kind) -> Style {
        switch k {
        case .warming: return Style(color: grey, text: "רגע…")              // mic not open yet: don't speak
        case .rec:     return Style(color: red, text: "מקליט", pulse: 1.2, depth: 0.4, meter: true)
        case .locked:  return Style(color: red, text: "מקליט · ⌥ ימני לסיום", pulse: 1.2, depth: 0.4, meter: true)
        case .listen:  return Style(color: blue, text: "מקשיב למחשב · ⌥ ימני לסיום", pulse: 1.2, depth: 0.4, meter: true)
        case .busy:    return Style(color: blue, text: "מתמלל…", pulse: 0.9, depth: 0.25)
        case .error:   return Style(color: orange, stroke: orange.withAlphaComponent(0.55))
        case .info:    return Style(color: grey)
        }
    }

    /// Current microphone level (RMS, 0…1) while recording; drives the bars.
    var levelSource: (() -> Float)?

    private var panel = NSPanel()
    private let view = PillView()
    private(set) var owner: AnyObject?
    private var pending: DispatchWorkItem?
    private var autoHide: DispatchWorkItem?
    private var ticker: Timer?
    private var gen = 0
    private var onScreen = false

    private(set) var isPlacing = false
    private var placementIdle: DispatchWorkItem?
    private let placementOwner = NSObject()

    /// A delayed show is waiting (hold mode waits 0.15s so a quick tap never flashes the pill).
    var isPending: Bool { pending != nil }
    var hasCustomPosition: Bool { UserDefaults.standard.object(forKey: "pillX") != nil }

    override init() {
        super.init()
        rebuildPanel()
    }

    /// A fresh window, made each time the pill appears. A window reused for days got stuck in one Space
    /// (seen 2026-12-03: listed in the desktop Space only, invisible over a full-screen app), while a new
    /// window with these same settings was in every Space.
    private func rebuildPanel() {
        let old = panel
        old.delegate = nil
        old.isReleasedWhenClosed = false          // Swift owns it: close() must not free it a second time
        old.orderOut(nil)
        let p = Pill.overlay(NSPanel.self)
        p.hasShadow = false                       // the view draws its own soft shadow
        p.ignoresMouseEvents = !isPlacing
        p.isMovableByWindowBackground = isPlacing
        p.contentView = view                      // moves the view out of the old window
        p.delegate = self
        panel = p
        old.close()
    }

    /// A floating, see-through panel over everything, full-screen apps included, that never takes the focus from the
    /// app you are in. Shared with the card. Make a new one per appearance (see rebuildPanel: the Space bug).
    static func overlay<P: NSPanel>(_ type: P.Type) -> P {
        let p = P(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        return p
    }

    // MARK: - show / hide

    func show(_ kind: Kind, text: String? = nil, owner: AnyObject?) {
        cancelTimers()
        self.owner = owner
        gen += 1
        let st = Pill.style(kind)
        let meter = st.meter && levelSource != nil
        view.configure(text: text ?? st.text, color: st.color, stroke: st.stroke ?? Pill.stroke, meter: meter)
        let target = targetFrame(width: max(view.contentWidth + 2 * Pill.padX, Pill.minW))

        if onScreen {   // already visible: morph to the new width (also cuts a running fade-out)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
                panel.animator().alphaValue = 1
            }
        } else {        // appear: fade in while rising 8pt
            onScreen = true
            rebuildPanel()
            panel.setFrame(target.offsetBy(dx: 0, dy: -8), display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            checkVisible()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
                panel.animator().alphaValue = 1
            }
        }

        if meter { startMeter() } else if let period = st.pulse { startPulse(period, st.depth) }
    }

    /// Claims the pill now; shows it after `delay` with the kind computed at that moment.
    func showAfter(_ delay: TimeInterval, owner: AnyObject, content: @escaping () -> (Kind, String?)) {
        cancelTimers()
        self.owner = owner
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.owner === owner else { return }
            let (kind, text) = content()
            self.show(kind, text: text, owner: owner)
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func hideAfter(_ secs: TimeInterval, owner: AnyObject?) {
        autoHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide(owner: owner) }
        autoHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    func hide(owner: AnyObject? = nil) {
        if let owner, owner !== self.owner { return }
        cancelTimers()
        self.owner = nil
        guard onScreen else { return }
        gen += 1
        let g = gen
        let sink = panel.frame.offsetBy(dx: 0, dy: -6)
        NSAnimationContext.runAnimationGroup({ ctx in      // fade out while sinking 6pt
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(sink, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.gen == g else { return }   // a newer show() took over meanwhile
            self.panel.orderOut(nil)
            self.onScreen = false
        })
    }

    // MARK: - position (draggable)

    func beginPlacement() {
        show(.info, text: "לגרור למקום הרצוי · ↩ לסיום", owner: placementOwner)
        isPlacing = true
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = true
        armPlacementTimeout()
    }

    func endPlacement() {
        guard isPlacing else { return }
        isPlacing = false
        placementIdle?.cancel()
        placementIdle = nil
        panel.ignoresMouseEvents = true
        panel.isMovableByWindowBackground = false
        savePosition(snap: true)
        show(.info, text: "המיקום נשמר", owner: nil)   // also glides into the snapped spot
        hideAfter(1.2, owner: nil)
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: "pillX")
        UserDefaults.standard.removeObject(forKey: "pillY")
        UserDefaults.standard.removeObject(forKey: "pillTop")
        show(.info, text: "הכדור חזר למקומו", owner: nil)
        hideAfter(1.5, owner: nil)
    }

    func windowDidMove(_ notification: Notification) {
        // only real drags count — our own slide animations move the window too
        guard isPlacing, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        savePosition(snap: false)
        armPlacementTimeout()
    }

    private func armPlacementTimeout() {
        placementIdle?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.endPlacement() }
        placementIdle = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }

    /// Saved as: x = the pill's centre as a fraction of the screen width (snaps to the exact middle);
    /// y = distance from the nearer edge — from the very top of the screen when the pill sits in the
    /// upper half (so it stays in the menu bar band), else from above the Dock.
    private func savePosition(snap: Bool) {
        guard let s = panel.screen ?? NSScreen.main, s.frame.width > 0 else { return }
        let vis = s.visibleFrame, full = s.frame
        let body = panel.frame.insetBy(dx: Pill.margin, dy: Pill.margin)   // the pill itself, without the shadow room
        var fx = Double((body.midX - vis.minX) / vis.width)
        if snap, abs(body.midX - vis.midX) < 24 { fx = 0.5 }
        let top = body.midY > full.midY
        let d = UserDefaults.standard
        d.set(min(max(fx, 0), 1), forKey: "pillX")
        d.set(top, forKey: "pillTop")
        d.set(Double(max(top ? full.maxY - body.maxY : body.minY - vis.minY, 0)), forKey: "pillY")
    }

    private func targetFrame(width w: CGFloat) -> NSRect {
        let m = Pill.margin, h = Pill.h
        let s = NSScreen.main ?? NSScreen.screens[0]
        let vis = s.visibleFrame, full = s.frame
        let d = UserDefaults.standard
        let fx = d.object(forKey: "pillX") as? Double ?? 0.5
        let dy = CGFloat(d.object(forKey: "pillY") as? Double ?? Double(Pill.bottom))
        var y = d.bool(forKey: "pillTop") ? full.maxY - dy - h : vis.minY + dy
        y = min(max(y, full.minY + 2), full.maxY - h - 2)      // anywhere on screen, the menu bar band included
        var cx = min(max(vis.minX + vis.width * fx, full.minX + w / 2 + 4), full.maxX - w / 2 - 4)

        // the camera notch hides whatever is under it: slide sideways, out from under it
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea,
           y + h > full.maxY - s.safeAreaInsets.top, cx + w / 2 > l.maxX, cx - w / 2 < r.minX {
            cx = cx >= (l.maxX + r.minX) / 2 ? r.minX + 6 + w / 2 : l.maxX - 6 - w / 2
        }
        return NSRect(x: (cx - w / 2 - m).rounded(), y: (y - m).rounded(), width: w + 2 * m, height: h + 2 * m)
    }

    /// The pill went missing over a full-screen app again (2026-12-07, after the 2026-12-03 fix).
    /// Log why, once it has had time to appear, so the next miss says what the window saw.
    private func checkVisible() {
        let p = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.onScreen, self.panel === p else { return }
            let onSpace = p.isOnActiveSpace, seen = p.occlusionState.contains(.visible)
            guard !onSpace || !seen else { return }
            let screen = p.screen?.localizedName ?? "none"
            let main = NSScreen.main?.localizedName ?? "none"
            klog("pill: not seen — on active space \(onSpace), visible \(seen), window screen \(screen), main screen \(main), screens \(NSScreen.screens.count), frame \(NSStringFromRect(p.frame))")
        }
    }

    // MARK: - animation of the dot / bars

    private func startPulse(_ period: Double, _ depth: CGFloat) {   // soft breathing dot
        let t0 = now()
        ticker = makeTicker { [weak self] in
            self?.view.dotAlpha = 1 - depth + depth * cos((now() - t0) * 2 * .pi / period)
        }
    }

    private func startMeter() {   // bars follow the voice: quick rise, soft fall, a little life per bar
        var shown: CGFloat = 0
        let t0 = now()
        ticker = makeTicker { [weak self] in
            guard let self, let src = self.levelSource else { return }
            shown = max(CGFloat(Pill.normalize(src())), shown * 0.82)
            let t = now() - t0
            self.view.bars = (0..<Pill.barCount).map { i in
                shown * CGFloat(0.65 + 0.35 * sin(t * (7 + Double(i) * 2.3) + Double(i)))
            }
        }
    }

    private func makeTicker(_ tick: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in tick() }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    /// RMS → 0…1 on a speech-friendly scale: -55 dB is silent, -15 dB is loud.
    static func normalize(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return min(max((20 * log10(rms) + 55) / 40, 0), 1)
    }

    private func cancelTimers() {
        pending?.cancel(); pending = nil
        autoHide?.cancel(); autoHide = nil
        ticker?.invalidate(); ticker = nil
    }
}

/// Draws [text][gap][indicator] centred in a rounded dark pill; the indicator is a dot or level bars.
private final class PillView: NSView {
    private var text = ""
    private var color = Pill.grey
    private var stroke = Pill.stroke
    private var meter = false
    var dotAlpha: CGFloat = 1 { didSet { needsDisplay = true } }
    var bars: [CGFloat] = [] { didSet { needsDisplay = true } }

    private let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14),
        .foregroundColor: NSColor(white: 1, alpha: 0.95),
    ]

    private var textSize: NSSize { (text as NSString).size(withAttributes: attrs) }
    private var indicatorWidth: CGFloat {
        meter ? CGFloat(Pill.barCount) * Pill.barW + CGFloat(Pill.barCount - 1) * Pill.barGap : 2 * Pill.dotR
    }
    var contentWidth: CGFloat { ceil(textSize.width) + Pill.gap + indicatorWidth }

    // placement mode: a press anywhere on the pill drags the whole window, even though Kol is not active
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(text: String, color: NSColor, stroke: NSColor, meter: Bool) {
        self.text = text; self.color = color; self.stroke = stroke; self.meter = meter
        dotAlpha = 1
        bars = Array(repeating: 0, count: Pill.barCount)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let m = Pill.margin, h = Pill.h
        let r = NSRect(x: m, y: m, width: bounds.width - 2 * m, height: h)
        let path = NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2)

        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowBlurRadius = 10
        sh.shadowOffset = NSSize(width: 0, height: -2)
        sh.shadowColor = NSColor(white: 0, alpha: 0.35)
        sh.set()
        Pill.bg.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        stroke.setStroke()
        path.lineWidth = 1
        path.stroke()

        let ts = textSize
        let cw = contentWidth
        let x0 = r.minX + (r.width - cw) / 2
        let ix = x0 + cw - indicatorWidth            // the indicator sits on the right (leading in RTL)
        if meter {
            color.setFill()
            for (i, b) in bars.enumerated() {
                let bh = Pill.barMinH + (Pill.barMaxH - Pill.barMinH) * min(max(b, 0), 1)
                let bx = ix + CGFloat(i) * (Pill.barW + Pill.barGap)
                NSBezierPath(roundedRect: NSRect(x: bx, y: r.midY - bh / 2, width: Pill.barW, height: bh),
                             xRadius: Pill.barW / 2, yRadius: Pill.barW / 2).fill()
            }
        } else {
            let d = Pill.dotR
            color.withAlphaComponent(dotAlpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: ix, y: r.midY - d, width: 2 * d, height: 2 * d)).fill()
        }
        (text as NSString).draw(at: NSPoint(x: x0, y: r.midY - ts.height / 2), withAttributes: attrs)
    }
}

import Cocoa

/// The small status pill at the bottom of the screen: every piece of feedback, errors included, shows here.
///  • slides up softly when it appears, morphs its width when the text changes, sinks away when done
///  • while recording, four bars follow the real voice level (flat bars = the mic hears nothing)
///  • can be dragged anywhere (Settings › General › Pill position); the spot is saved relative to the screen
/// The indicator sits on the leading side of the text, and the text reads in the UI's direction, whatever script it
/// starts with. Ownership: hide(owner:) only hides that owner's pill, so a finishing older recording never wipes the
/// pill of the one in progress.
@MainActor final class Pill: NSObject, NSWindowDelegate {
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

    /// The indicator of each kind: its colour, a breathing dot (period, depth) or the level bars.
    private struct Style {
        var color: NSColor
        var pulse: (period: Double, depth: CGFloat)? = nil
        var stroke: NSColor? = nil      // nil: the usual faint line
        var meter = false
    }

    private static func style(_ k: Kind) -> Style {
        switch k {
        case .warming: Style(color: grey)   // the mic isn't open yet: don't speak
        case .rec, .locked: Style(color: red, pulse: (1.2, 0.4), meter: true)
        case .listen: Style(color: blue, pulse: (1.2, 0.4), meter: true)
        case .busy: Style(color: blue, pulse: (0.9, 0.25))
        case .error: Style(color: orange, stroke: orange.withAlphaComponent(0.55))
        case .info: Style(color: grey)
        }
    }

    /// The current level (RMS, 0…1) while recording; drives the bars.
    var levelSource: (() -> Float)?

    private var panel = NSPanel()
    private let view = PillView()
    private(set) var owner: AnyObject?
    /// What the pill goes back to instead of leaving, with its new owner; nil: nothing, it leaves.
    var next: (() -> (kind: Kind, text: String, owner: AnyObject)?)?
    /// A show waiting to appear (a hold waits a moment, so a quick tap never flashes the pill), and what it will show.
    private var pending: DispatchWorkItem?
    private var waiting: (kind: Kind, text: String, shown: (() -> Void)?)?
    private var autoHide: DispatchWorkItem?
    private var ticker: Timer?
    private var gen = 0
    private var onScreen = false

    private(set) var isPlacing = false
    private var placementIdle: DispatchWorkItem?
    private let placementOwner = NSObject()

    override init() {
        super.init()
        rebuildPanel()
    }

    /// A fresh window, made each time the pill appears. A window reused for days got stuck in one Space (2026-12-03:
    /// listed in the desktop Space only, invisible over a full-screen app), while a new one with the same settings was
    /// in every Space.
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

    /// after: it appears this late. A newer show for the owner already waiting replaces what will appear, not when.
    /// shown: runs once it is on screen.
    func show(_ kind: Kind, text: String, owner: AnyObject?, after delay: TimeInterval = 0, shown: (() -> Void)? = nil) {
        if pending != nil, let owner, owner === self.owner {
            waiting = (kind, text, shown)
            return
        }
        guard delay <= 0 else {
            cancelTimers()
            self.owner = owner
            waiting = (kind, text, shown)
            let w = DispatchWorkItem { [weak self] in
                guard let self, let next = waiting else { return }
                pending = nil
                waiting = nil
                present(next.kind, text: next.text, owner: owner)
                next.shown?()
            }
            pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
            return
        }
        present(kind, text: text, owner: owner)
        shown?()
    }

    private func present(_ kind: Kind, text: String, owner: AnyObject?) {
        cancelTimers()
        self.owner = owner
        gen += 1
        let st = Pill.style(kind)
        let meter = st.meter && levelSource != nil
        view.configure(text: text, color: st.color, stroke: st.stroke ?? Pill.stroke, meter: meter)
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

        if meter { startMeter() } else if let p = st.pulse { startPulse(p.period, p.depth) }
    }

    func hideAfter(_ secs: TimeInterval, owner: AnyObject?) {
        autoHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide(owner: owner) }
        autoHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    func hide(owner: AnyObject? = nil) {
        if let owner, owner !== self.owner { return }
        if !isPlacing, let n = next?() { return present(n.kind, text: n.text, owner: n.owner) }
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
            MainActor.assumeIsolated {
                guard let self, self.gen == g else { return }   // a newer show() took over meanwhile
                self.panel.orderOut(nil)
                self.onScreen = false
            }
        })
    }

    // MARK: - position (draggable)

    func beginPlacement() {
        show(.info, text: tr("Drag it where you like · Return to finish", "גוררים למקום הרצוי · \(ltr("Return")) לסיום"), owner: placementOwner)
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
        show(.info, text: tr("Position saved", "המיקום נשמר"), owner: nil)   // also glides into the snapped spot
        hideAfter(1.2, owner: nil)
    }

    func resetPosition() {
        Prefs.shared.pillSpot = nil
        show(.info, text: tr("The pill is back in its place", "הכדור חזר למקומו"), owner: nil)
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
        let y = top ? full.maxY - body.maxY : body.minY - vis.minY
        Prefs.shared.pillSpot = .init(x: min(max(fx, 0), 1), y: Double(max(y, 0)), top: top)
    }

    private func targetFrame(width w: CGFloat) -> NSRect {
        let m = Pill.margin, h = Pill.h
        guard let s = NSScreen.main ?? NSScreen.screens.first else { return .zero }   // no screen (lid closed, display asleep)
        let vis = s.visibleFrame, full = s.frame      // full, not visible: the menu bar band is allowed
        let spot = Prefs.shared.pillSpot
        let fx = CGFloat(spot?.x ?? 0.5)
        let dy = CGFloat(spot?.y ?? Double(Pill.bottom))
        var y = spot?.top == true ? full.maxY - dy - h : vis.minY + dy
        y = min(max(y, full.minY + 2), full.maxY - h - 2)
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

    // MARK: - the dot and the bars

    private func startPulse(_ period: Double, _ depth: CGFloat) {   // a soft breathing dot
        let t0 = now()
        ticker = makeTicker { [weak self] in
            let phase: Double = (now() - t0) * 2 * .pi / period
            self?.view.dotAlpha = 1 - depth + depth * CGFloat(cos(phase))
        }
    }

    private func startMeter() {   // bars follow the voice: quick rise, soft fall, a little life per bar
        var shown: CGFloat = 0
        let t0 = now()
        ticker = makeTicker { [weak self] in
            guard let self, let src = levelSource else { return }
            let level = CGFloat(Pill.normalize(src()))
            shown = max(level, shown * 0.82)
            view.bars = Pill.bars(level: shown, at: now() - t0)
        }
    }

    /// Each bar moves a little on its own: the level times a slow wave of its own speed.
    private static func bars(level: CGFloat, at t: Double) -> [CGFloat] {
        var out: [CGFloat] = []
        for i in 0..<barCount {
            let k = Double(i)
            let wave: Double = sin(t * (7 + k * 2.3) + k)
            out.append(level * CGFloat(0.65 + 0.35 * wave))
        }
        return out
    }

    private func makeTicker(_ tick: @escaping @MainActor () -> Void) -> Timer {
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    /// The pill as it looks, for the snapshots: a kind, its text, and the bars at a level.
    static func preview(_ kind: Kind, text: String, level: CGFloat = 0.6) -> NSView {
        let v = PillView()
        let st = style(kind)
        v.configure(text: text, color: st.color, stroke: st.stroke ?? stroke, meter: st.meter)
        if st.meter { v.bars = bars(level: level, at: 1) }
        v.frame = NSRect(x: 0, y: 0, width: max(v.contentWidth + 2 * padX, minW) + 2 * margin, height: h + 2 * margin)
        return v
    }

    /// RMS → 0…1 on a speech-friendly scale: -55 dB is silent, -15 dB is loud.
    nonisolated static func normalize(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return min(max((20 * log10(rms) + 55) / 40, 0), 1)
    }

    private func cancelTimers() {
        pending?.cancel(); pending = nil; waiting = nil
        autoHide?.cancel(); autoHide = nil
        ticker?.invalidate(); ticker = nil
    }
}

import SwiftUI

/// A greeting screen: "hello", then "שלום", each written as one pen stroke over soft drifting colour.
/// Words, colours, the caption and the button are set with `HelloStyle`.
///
///     HelloView(style: HelloStyle(caption: "Kol מוכן", button: "לניסיון")) { /* ended */ }
///     HelloWindow.play(HelloStyle()) { /* ended */ }        // macOS: over the whole screen

public enum HelloWord: Sendable {
    case hello, shalom
    /// SVG path data (absolute M / L / C only) in a 570 × 220 box, a slant, and how long the pen takes.
    var strokes: [String] {
        switch self {
        case .hello: ["M40,150 C70,140 100,95 112,55 C120,25 98,15 90,45 C80,85 82,125 80,160 C92,125 112,104 128,108 C145,113 138,145 142,156 C146,165 162,160 174,148 C196,130 222,118 216,100 C210,86 184,94 180,118 C175,146 200,162 228,148 C254,132 276,92 280,58 C284,26 262,20 259,52 C255,94 258,134 264,152 C270,164 288,158 300,144 C326,112 342,82 345,56 C349,26 327,20 324,52 C320,94 323,134 329,152 C335,164 352,158 364,142 C376,118 400,102 418,112 C436,124 428,158 404,160 C380,162 372,130 392,112 C408,99 428,106 446,110 C462,114 480,108 496,100"]
        // Right to left: ש like an "e" whose bar runs on into a tall looped ל; a short ו with a small head;
        // the ם's round body first, then its stem below the line.
        case .shalom: ["M540,140 C526,156 488,160 473,146 C460,133 464,104 488,95 C510,88 534,96 534,112 C534,120 518,124 474,124 C454,124 438,114 434,96 C430,70 440,40 454,40 C468,40 464,64 452,82 C440,100 434,128 432,150 C430,168 406,171 403,156 C400,140 420,135 436,142",
                       "M377,101 C380,96 386,97 385,105 C386,120 383,138 378,152",
                       "M358,124 C358,108 347,96 330,96 C318,96 308,100 305,110 C303,120 304,134 307,140 C313,149 321,152 330,152 C346,152 358,141 358,124",
                       "M298,97 C301,95 305,96 305,101 C308,128 304,160 296,186"]
        }
    }
    var slant: CGFloat { self == .shalom ? -6 : 0 }   // degrees, like running handwriting
    var duration: Double { self == .shalom ? 2.1 : 2.3 }
}

public struct HelloStyle {
    public var words: [HelloWord]
    public var colors: [Color]          // along each word, from its first letter to its last (left to right)
    public var shadow: Color
    public var background: Color
    public var blobs: [Color]           // up to four soft patches of colour that drift
    public var caption: String?         // shown after the last word
    public var button: String?          // with a button the screen waits; without, it ends by itself
    public var rightToLeft: Bool        // for the caption and the button

    public init(words: [HelloWord] = [.hello, .shalom],
                colors: [Color] = [Color(hex: 0x2f6bea), Color(hex: 0x5b5be6), Color(hex: 0x8b52d9)],
                shadow: Color = Color(hex: 0x2a2a6a),
                background: Color = Color(hex: 0xf5f5f7),
                blobs: [Color] = [Color(hex: 0xcfe0ff), Color(hex: 0xe4dcff), Color(hex: 0xdcefff), Color(hex: 0xffe6dc)],
                caption: String? = nil, button: String? = nil, rightToLeft: Bool = true) {
        self.words = words; self.colors = colors; self.shadow = shadow; self.background = background
        self.blobs = blobs; self.caption = caption; self.button = button; self.rightToLeft = rightToLeft
    }
}

public extension Color {
    init(hex: Int) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Pen {
    /// The path and its length.
    static func parse(_ d: String, _ t: CGAffineTransform = .identity) -> (path: Path, length: CGFloat) {
        var tokens: [String] = [], cur = ""
        for ch in d {
            if ch.isLetter { if !cur.isEmpty { tokens.append(cur); cur = "" }; tokens.append(String(ch)) }
            else if ch == "," || ch == " " { if !cur.isEmpty { tokens.append(cur); cur = "" } }
            else { cur.append(ch) }
        }
        if !cur.isEmpty { tokens.append(cur) }
        var i = 0, cmd = "M", last = CGPoint.zero, len: CGFloat = 0
        var p = Path()
        func num() -> CGFloat { defer { i += 1 }; return i < tokens.count ? CGFloat(Double(tokens[i]) ?? 0) : 0 }
        func pt() -> CGPoint { CGPoint(x: num(), y: num()).applying(t) }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter { cmd = tokens[i]; i += 1; continue }
            switch cmd {
            case "M": last = pt(); p.move(to: last); cmd = "L"
            case "L": let q = pt(); len += hypot(q.x - last.x, q.y - last.y); p.addLine(to: q); last = q
            case "C":
                let c1 = pt(), c2 = pt(), q = pt()
                var prev = last
                for s in 1...24 {   // the curve's length, from 24 points on it
                    let u = CGFloat(s) / 24, v = 1 - u
                    let x = v*v*v*last.x + 3*v*v*u*c1.x + 3*v*u*u*c2.x + u*u*u*q.x
                    let y = v*v*v*last.y + 3*v*v*u*c1.y + 3*v*u*u*c2.y + u*u*u*q.y
                    len += hypot(x - prev.x, y - prev.y); prev = CGPoint(x: x, y: y)
                }
                p.addCurve(to: q, control1: c1, control2: c2); last = q
            default: i += 1
            }
        }
        return (p, len)
    }

    /// cubic-bezier(.45,.05,.4,1): the pen starts slowly, runs, and settles.
    static func ease(_ x: Double) -> Double {
        let (x1, y1, x2, y2) = (0.45, 0.05, 0.4, 1.0)
        func b(_ t: Double, _ a: Double, _ c: Double) -> Double { 3*(1-t)*(1-t)*t*a + 3*(1-t)*t*t*c + t*t*t }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<30 { t = (lo + hi) / 2; if b(t, x1, x2) < x { lo = t } else { hi = t } }
        return b(t, y1, y2)
    }
}

/// One word on the timeline: its strokes, when each is drawn, and when the word fades.
struct Written {
    struct Stroke { let path: Path; let start: Double; let dur: Double }
    let strokes: [Stroke]
    let from: CGFloat, to: CGFloat      // the colours run across the word
    let drawn: Double                   // when the last stroke is done
    let fade: Double?                   // nil: the last word stays

    static let gap = 0.14, hold = 1.1, fadeTime = 0.45, pause = 0.1

    /// The words one after the other: each written, held, faded; the next begins as it goes.
    static func timeline(_ words: [HelloWord]) -> [Written] {
        var at = 0.3, out: [Written] = []
        for (n, w) in words.enumerated() {
            let slant = CGAffineTransform(a: 1, b: 0, c: tan(w.slant * .pi / 180), d: 1, tx: 0, ty: 0)
            let box = w.strokes.map { Pen.parse($0, slant).path.boundingRect }.reduce(CGRect.null) { $0.union($1) }
            let t = slant.concatenating(CGAffineTransform(translationX: 285 - box.midX, y: 110 - box.midY))   // in the middle
            let parsed = w.strokes.map { Pen.parse($0, t) }
            let sum = parsed.reduce(0) { $0 + $1.length }
            var s = at, list: [Stroke] = []
            for p in parsed {
                let d = w.duration * Double(p.length / sum)
                list.append(Stroke(path: p.path, start: s, dur: d))
                s += d + gap
            }
            let drawn = s - gap
            let last = n == words.count - 1
            let fade = last ? nil : drawn + hold
            out.append(Written(strokes: list, from: 285 - box.width / 2, to: 285 + box.width / 2, drawn: drawn, fade: fade))
            if let fade { at = fade + fadeTime + pause }
        }
        return out
    }

    func opacity(_ t: Double) -> Double {
        if t < strokes[0].start { return 0 }
        guard let fade else { return 1 }
        return max(0, min(1, 1 - (t - fade) / Self.fadeTime))
    }

    func draw(_ ctx: GraphicsContext, at time: Double, k: CGFloat, style: HelloStyle) {
        let parts = strokes.compactMap { s -> Path? in
            let f = Pen.ease(min(1, max(0, (time - s.start) / s.dur)))
            return f > 0 ? s.path.trimmedPath(from: 0, to: f) : nil
        }
        guard !parts.isEmpty else { return }
        let round = StrokeStyle(lineWidth: 17, lineCap: .round, lineJoin: .round)
        ctx.drawLayer { c in
            c.addFilter(.shadow(color: style.shadow.opacity(0.2), radius: 7 * k, x: 0, y: 7 * k))
            let shade = GraphicsContext.Shading.linearGradient(Gradient(colors: style.colors),
                                                               startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: 0))
            parts.forEach { c.stroke($0, with: shade, style: round) }
        }
        var hl = ctx   // a thin light line along the top of the stroke, for depth
        hl.translateBy(x: -1.5, y: -2.5)
        parts.forEach { hl.stroke($0, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)) }
    }
}

public struct HelloView: View {
    let style: HelloStyle
    let fixed: Double?
    let onEnd: () -> Void
    private let words: [Written]
    @State private var start = Date()
    @State private var drift = false
    @State private var ended = false

    /// fixed: show one moment, without the clock (a picture of the screen). Any click ends it.
    public init(style: HelloStyle = HelloStyle(), fixed: Double? = nil, onEnd: @escaping () -> Void = {}) {
        self.style = style; self.fixed = fixed; self.onEnd = onEnd
        words = Written.timeline(style.words)
    }

    /// Seconds until the last word is written and the caption shows.
    public var length: Double { words.last?.drawn ?? 0 }

    public var body: some View {
        GeometryReader { g in
            ZStack {
                style.background
                ForEach(Array(style.blobs.prefix(4).enumerated()), id: \.offset) { i, c in blob(c, i, g) }
                if let fixed { scene(fixed, g) } else {
                    TimelineView(.animation) { tl in scene(tl.date.timeIntervalSince(start), g) }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { end() }
        }
        .ignoresSafeArea()
        .onAppear {
            start = Date()
            withAnimation(.easeInOut(duration: 10).repeatForever(autoreverses: true)) { drift = true }
            if style.button == nil, fixed == nil {   // nothing to wait for: it ends by itself
                DispatchQueue.main.asyncAfter(deadline: .now() + length + 1.8) { end() }
            }
        }
    }

    private func end() { guard !ended else { return }; ended = true; onEnd() }

    @ViewBuilder private func scene(_ t: Double, _ g: GeometryProxy) -> some View {
        let w = min(g.size.width * 0.78, 640), k = w / 570
        ZStack {
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                for word in words {
                    var c = ctx
                    c.opacity = word.opacity(t)
                    if c.opacity > 0 { word.draw(c, at: t, k: k, style: style) }
                }
            }
            .frame(width: w, height: 220 * k)
            .position(x: g.size.width / 2, y: g.size.height * 0.47)

            if style.caption != nil || style.button != nil {
                VStack(spacing: 12) {
                    if let caption = style.caption {
                        Text(caption)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color(hex: 0x2b2140))
                    }
                    if let button = style.button {
                        Button(button) { end() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .opacity(min(1, max(0, (t - length) / 0.8)))
                .position(x: g.size.width / 2, y: g.size.height * 0.84)
                .environment(\.layoutDirection, style.rightToLeft ? .rightToLeft : .leftToRight)
            }
        }
    }

    private static let places: [(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, to: (CGFloat, CGFloat), scale: CGFloat)] = [
        (-0.10, -0.15, 0.60, 0.70, (0.18, 0.12), 1.15), (0.20, 0.55, 0.55, 0.65, (-0.14, -0.10), 1.10),
        (0.60, -0.10, 0.50, 0.60, (-0.12, 0.16), 1.20), (0.60, 0.60, 0.45, 0.55, (0.18, 0.12), 1.15)]

    private func blob(_ c: Color, _ i: Int, _ g: GeometryProxy) -> some View {
        let p = Self.places[i], W = g.size.width * p.w, H = g.size.height * p.h
        return Ellipse()
            .fill(c)
            .frame(width: W, height: H)
            .scaleEffect(drift ? p.scale : 1)
            .offset(x: drift ? W * p.to.0 : 0, y: drift ? H * p.to.1 : 0)
            .position(x: g.size.width * p.x + W / 2, y: g.size.height * p.y + H / 2)
            .blur(radius: 80)
            .opacity(0.7)
    }
}

#if os(macOS)
import AppKit

/// The greeting in a window without a frame over the whole main screen, menu bar included.
/// A click, Esc, Return, space or the button ends it; then `done` runs.
public final class HelloWindow: NSWindow {
    private static var showing: HelloWindow?   // kept until it ends
    private var onEnd: (() -> Void)?
    private var ended = false

    public override var canBecomeKey: Bool { true }

    public static func play(_ style: HelloStyle = HelloStyle(), then done: @escaping () -> Void = {}) {
        guard let screen = NSScreen.main else { return done() }
        let w = HelloWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.onEnd = done
        showing = w
        w.level = .statusBar + 1
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        w.backgroundColor = .clear
        w.contentView = NSHostingView(rootView: HelloView(style: style, onEnd: { [weak w] in w?.end() }))
        w.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.4; w.animator().alphaValue = 1 }
    }

    public override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, [53, 36, 49].contains(e.keyCode) { return end() }   // Esc, Return, space
        super.sendEvent(e)
    }

    public func end() {
        guard !ended else { return }
        ended = true
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; animator().alphaValue = 0 }) { [self] in
            orderOut(nil)
            contentView = nil
            onEnd?()
            onEnd = nil
            Self.showing = nil
        }
    }
}
#endif

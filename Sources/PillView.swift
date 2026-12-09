import Cocoa

/// Draws [indicator][gap][text] centred in a rounded dark pill, the indicator on the UI's leading side
/// (the left in English, the right in Hebrew). The indicator is a dot or level bars.
final class PillView: NSView {
    private var text = NSAttributedString()
    private var color = Pill.grey
    private var stroke = Pill.stroke
    private var meter = false
    private var rtl = false
    var dotAlpha: CGFloat = 1 { didSet { needsDisplay = true } }
    var bars: [CGFloat] = [] { didSet { needsDisplay = true } }

    private var indicatorWidth: CGFloat {
        meter ? CGFloat(Pill.barCount) * Pill.barW + CGFloat(Pill.barCount - 1) * Pill.barGap : 2 * Pill.dotR
    }
    var contentWidth: CGFloat { ceil(text.size().width) + Pill.gap + indicatorWidth }

    // placement: a press anywhere on the pill drags the whole window, even though Kol is not active
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(text: String, color: NSColor, stroke: NSColor, meter: Bool) {
        rtl = Loc.isRTL
        let para = NSMutableParagraphStyle()
        para.baseWritingDirection = Loc.writingDirection   // a line that starts with ⌥ or Latin keeps the UI's order
        self.text = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(white: 1, alpha: 0.95), .paragraphStyle: para,
        ])
        self.color = color
        self.stroke = stroke
        self.meter = meter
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

        let textSize = text.size()
        let x0 = r.minX + (r.width - contentWidth) / 2
        let indicatorX = rtl ? x0 + contentWidth - indicatorWidth : x0
        let textX = rtl ? x0 : x0 + indicatorWidth + Pill.gap
        if meter {
            color.setFill()
            for (i, b) in bars.enumerated() {
                let bh = Pill.barMinH + (Pill.barMaxH - Pill.barMinH) * min(max(b, 0), 1)
                let bx = indicatorX + CGFloat(i) * (Pill.barW + Pill.barGap)
                NSBezierPath(roundedRect: NSRect(x: bx, y: r.midY - bh / 2, width: Pill.barW, height: bh),
                             xRadius: Pill.barW / 2, yRadius: Pill.barW / 2).fill()
            }
        } else {
            let d = Pill.dotR
            color.withAlphaComponent(dotAlpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: indicatorX, y: r.midY - d, width: 2 * d, height: 2 * d)).fill()
        }
        text.draw(at: NSPoint(x: textX, y: r.midY - textSize.height / 2))
    }
}

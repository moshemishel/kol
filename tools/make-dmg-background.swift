// The background of the Kol.dmg window: soft orange, an arrow from Kol to Applications, and one line in English and Hebrew.
//   swiftc -O -o build/make-dmg-bg tools/make-dmg-background.swift && build/make-dmg-bg <out.png> <scale>
// The window is 920 × 440 points (Finder won't make a window with a tab bar narrower than about 920).
// Kol's icon sits on the right (x 620), Applications on the left (x 300), both at y 200 from the top: a Hebrew reader drags from right to left. tools/make-dmg.sh places them there.
import AppKit

let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "bg.png"
let scale = args.count > 2 ? CGFloat(Double(args[2]) ?? 1) : 1
let W: CGFloat = 920, H: CGFloat = 440

func rgb(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let top = { (y: CGFloat) in H - y }   // Finder counts from the top

rgb(0xf5f5f7).setFill()
NSRect(x: 0, y: 0, width: W, height: H).fill()
// soft patches of Kol's orange (Brand.swift), never the old blue-violet
for (hex, x, y, r) in [(0xffe3d1, 140.0, 70.0, 320.0), (0xffeadc, 420.0, 470.0, 340.0), (0xfff0e6, 860.0, 50.0, 300.0), (0xffd9c2, 880.0, 440.0, 280.0)] {
    let g = NSGradient(starting: rgb(hex, 0.95), ending: rgb(hex, 0))!
    g.draw(fromCenter: NSPoint(x: x, y: top(y)), radius: 0, toCenter: NSPoint(x: x, y: top(y)), radius: r, options: [])
}

// the arrow: from beside Kol's icon, over in a soft curve, to beside Applications
let arrow = NSBezierPath()
let from = NSPoint(x: 540, y: top(186)), to = NSPoint(x: 384, y: top(186))
arrow.move(to: from)
arrow.curve(to: to, controlPoint1: NSPoint(x: 504, y: top(154)), controlPoint2: NSPoint(x: 424, y: top(154)))
arrow.lineWidth = 7
arrow.lineCapStyle = .round
let head = NSBezierPath()
head.move(to: NSPoint(x: to.x + 4, y: to.y + 20))
head.line(to: to)
head.line(to: NSPoint(x: to.x + 22, y: to.y - 4))
head.lineWidth = 7
head.lineCapStyle = .round
head.lineJoinStyle = .round
let shadow = NSShadow()
shadow.shadowColor = rgb(0x7a2a0a, 0.18)
shadow.shadowOffset = NSSize(width: 0, height: -4)
shadow.shadowBlurRadius = 6
NSGraphicsContext.saveGraphicsState()
shadow.set()
rgb(0xff5a1f).setStroke()
arrow.stroke()
head.stroke()
NSGraphicsContext.restoreGraphicsState()

// the line under the icons
func line(_ s: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor, rtl: Bool = false) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style]
    NSAttributedString(string: s, attributes: a).draw(in: NSRect(x: 0, y: top(y) - size * 1.4, width: W, height: size * 1.6))
}
// one line, as dmg windows usually have, in Kol's two languages; the setup and the macOS warning are explained when
// Kol opens
line("Drag Kol to Applications", y: 314, size: 17, weight: .semibold, color: rgb(0x1d1d1f))
line("גוררים את \u{2066}Kol\u{2069} לתיקיית \u{2066}Applications\u{2069}", y: 344, size: 15, weight: .regular,
     color: rgb(0x6e6e73), rtl: true)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))

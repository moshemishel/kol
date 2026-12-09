// Draws the 1024×1024 app icon: a dark rounded square with a white microphone and Kol's orange dot (Brand.accent, the
// owner's choice, 2026-12-09: red stays for recording and deleting).
// usage: make-icon <out.png>   (build.sh turns it into AppIcon.icns)
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let S = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: S, pixelsHigh: S, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let s = CGFloat(S)
let body = NSRect(x: 100, y: 100, width: s - 200, height: s - 200)          // macOS icon grid: 824pt body
let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.21, blue: 0.25, alpha: 1),
           ending: NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1))!.draw(in: path, angle: -90)

let cfg = NSImage.SymbolConfiguration(pointSize: 400, weight: .medium)
if let sym = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let sz = sym.size
    let white = NSImage(size: sz, flipped: false) { r in
        sym.draw(in: r)
        NSColor.white.set()
        r.fill(using: .sourceAtop)
        return true
    }
    white.draw(in: NSRect(x: (s - sz.width) / 2, y: (s - sz.height) / 2 - 10, width: sz.width, height: sz.height))
}
NSColor(srgbRed: 1.00, green: 0x5A / 255.0, blue: 0x1F / 255.0, alpha: 1).setFill()   // #FF5A1F
NSBezierPath(ovalIn: NSRect(x: 700, y: 700, width: 90, height: 90)).fill()

NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: out)

import SwiftUI

/// Kol's colour: orange with black (owner, 2026-12-08: "not the purple"; then "a bit stronger, more neon").
/// Two oranges (owner, 2026-12-08): `accent`, the strong one, for icons, symbols and the name פימו;
/// `soft`, lighter, for the bar under the selected tab and the symbols on the drawn keys.
enum Brand {
    static let accent = dynamic("kol.accent", light: 0xFF5A1F, dark: 0xFF6B2C)
    static let soft = dynamic("kol.soft", light: 0xFFA071, dark: 0xFFB592)

    private static func dynamic(_ name: String, light: Int, dark: Int) -> Color {
        func c(_ v: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: name) { a in a.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? c(dark) : c(light) })
    }
    /// The setup wizard's step tiles: light to deep orange, with a black symbol on it.
    static let tile = LinearGradient(colors: [Color(red: 1.0, green: 0.690, blue: 0.404),     // #FFB067
                                              Color(red: 1.0, green: 0.353, blue: 0.122)],    // #FF5A1F
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
}

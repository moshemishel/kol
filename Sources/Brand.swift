import SwiftUI

/// Kol's look in every window: orange with black, never the old purple (a decision), and the UI language's direction.
enum Brand {
    /// The strong orange: icons, symbols, the wake word's name.
    static let accent = dynamic("kol.accent", light: 0xFF5A1F, dark: 0xFF6B2C)
    /// Orange for small text and the drawn keys' symbols: darker in a light window, where the bright one reads too
    /// faint (5.2:1 on white, 4.6:1 on a form's grey card; 6.4:1 in dark).
    static let accentText = dynamic("kol.accentText", light: 0xC2410C, dark: 0xFF7A3D)
    /// A warning in words (a key refused, access blocked): a readable amber, the system orange in dark.
    static let warningText = dynamic("kol.warningText", light: 0xB45309, dark: 0xFF9F0A)
    /// A lighter orange: the bar under the selected tab only.
    static let soft = dynamic("kol.soft", light: 0xFFA071, dark: 0xFFB592)

    /// The wizard's icon tiles: light to deep orange, with a black symbol on it.
    static let tile = LinearGradient(colors: [Color(red: 1.0, green: 0.690, blue: 0.404),     // #FFB067
                                              Color(red: 1.0, green: 0.353, blue: 0.122)],    // #FF5A1F
                                     startPoint: .topLeading, endPoint: .bottomTrailing)

    private static func dynamic(_ name: String, light: Int, dark: Int) -> Color {
        func c(_ v: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: name) { a in a.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? c(dark) : c(light) })
    }

    /// One sentence with **bold** parts, written whole in each language (never Text + Text, which only works in one
    /// word order). accent: the bold parts are orange too (the wake word in its examples, in the text orange).
    static func styled(_ markdown: String, accent: Bool = false) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var s = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        guard accent else { return s }
        for run in s.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            s[run.range].foregroundColor = Brand.accentText
        }
        return s
    }
}

/// Redraws a window's views when the user picks another UI language (Loc.changed).
@MainActor final class LanguageWatch: ObservableObject {
    @Published private(set) var language = Loc.language
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: Loc.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.language = Loc.language }
        }
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }
}

private struct KolWindowStyle: ViewModifier {
    @StateObject private var watch = LanguageWatch()

    func body(content: Content) -> some View {
        content
            .tint(Brand.accent)
            .environment(\.layoutDirection, Loc.direction)
            .environment(\.locale, Loc.locale)
            .id(watch.language)   // a new language: every view is built again, in it
    }
}

extension View {
    /// The root of each of Kol's windows: the brand tint, and the UI language's direction, redrawn when it changes.
    func kolWindow() -> some View { modifier(KolWindowStyle()) }
}

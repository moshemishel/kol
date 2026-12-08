import SwiftUI

/// "מקשים והוראות": everything Kol listens for, as a page of the settings window, in three tabs —
/// הקלטה (the keys), פימו (the AI stage), בתוך הכתבה (spoken layout and symbols).
/// The three panels sit on top of each other and only one shows, so the page is as tall as the
/// tallest tab and doesn't jump when the tab changes.
struct KeysView: View {
    @State var tab: Int = 0

    static let accent = Brand.accent

    var body: some View {
        VStack(spacing: 0) {
            strip
            ZStack(alignment: .topLeading) {
                ForEach(0..<3, id: \.self) { n in
                    panel(n)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .opacity(n == tab ? 1 : 0)
                        .accessibilityHidden(n != tab)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10))
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        .padding(16)
        .frame(width: 480)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: the tabs

    private var strip: some View {
        HStack(spacing: 0) {
            tabButton(0) { Image(systemName: "mic").foregroundStyle(tab == 0 ? Self.accent : .secondary) } title: { Text("הקלטה") }
            separator
            tabButton(1) { PimoIcon(full: tab == 1) } title: { Text(Wake.name) }
            separator
            tabButton(2) { Image(systemName: "text.quote").foregroundStyle(tab == 2 ? Self.accent : .secondary) } title: { Text("בתוך הכתבה") }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1) }
    }

    private var separator: some View { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1, height: 38) }

    private func tabButton<I: View, T: View>(_ n: Int, @ViewBuilder icon: () -> I, @ViewBuilder title: () -> T) -> some View {
        let on = n == tab
        return Button { tab = n } label: {
            HStack(spacing: 6) {
                icon()
                title().fontWeight(on ? .semibold : .regular)
            }
            .font(.system(size: 13))
            .foregroundStyle(on ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor))
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(on ? Color(nsColor: .textBackgroundColor) : Color.clear)
            .overlay(alignment: .bottom) { Rectangle().fill(on ? Brand.soft : .clear).frame(height: 2) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: the panels

    @ViewBuilder private func panel(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch n {
            case 0:
                row("הכתבה", "מחזיקים בזמן הדיבור") { hint("להחזיק"); Keycap("⌥", side: true) }
                Divider()
                row("בלי ידיים", "לחיצה נוספת לסיום ההקלטה") { hint("פעמיים"); Keycap("⌥", side: true) }
                Divider()
                row("מה שהמחשב משמיע", "הודעה קולית, סרטון, שיחה") { Keycap("⌥", side: true); hint("+"); Keycap("⌘", side: true) }
                Divider()
                row("ביטול", "שום דבר לא נשלח") { Keycap("esc"); hint("או"); Keycap("⌫") }
            case 1:
                // Three uses, each a row like the keys tab: what, one line of how, then the examples (owner, 2026-12-08).
                pimo("בכל מקום במשפט", "אומרים „\(Wake.name)” ובקשה, ופימו מבצע אותה:") {
                    example("בהתחלה", name + Text(", תנסח בנימוס: תשלח לי את הקובץ"))
                    example("באמצע", Text("תשלח לי, ") + name + Text(" תנסח בנימוס, את הקובץ"))
                    example("בסוף", Text("תשלח לי את הקובץ, ") + name + Text(" תנסח בנימוס"))
                }
                Divider()
                pimo("על טקסט מסומן", "מסמנים טקסט קודם, והבקשה חלה עליו:") {
                    example(nil, name + Text(", תתרגם לאנגלית"))
                }
                Divider()
                pimo("בזמן הקשבה למחשב", "מוסיפים הוראה למה שמתנגן:") {
                    example(nil, name + Text(", תסכם"))
                    example(nil, name + Text(", רק את המספרים והתאריכים"))
                }
            default:
                Text("אומרים את המילה, ומקבלים:").padding(.vertical, 8)
                say("שורה חדשה", Text("ירידת שורה").foregroundStyle(.secondary))
                Divider()
                say("פסקה חדשה", Text("שורה ריקה").foregroundStyle(.secondary))
                Divider()
                say("מקף", symbol("-"))
                Divider()
                say("קו תחתון", symbol("_"))
                Divider()
                say("סלש", symbol("/"))
                Text("אבל כשהמילה היא חלק מהמשפט, כמו „תוסיף שורה חדשה בסוף”, היא נשארת כמו שנאמרה.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// Reading order (D2): the action and its keys on one line, the explanation under it — right side only.
    private func row<K: View>(_ title: String, _ sub: String, @ViewBuilder keys: () -> K) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                HStack(spacing: 5) { keys() }
            }
            Text(sub).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func hint(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(.secondary) }

    private var name: Text { Text(Wake.name).bold().foregroundColor(Self.accent) }

    /// One use of פימו: the title, the line under it, then its examples.
    private func pimo<E: View>(_ title: String, _ sub: String, @ViewBuilder examples: () -> E) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13.5, weight: .medium))
            Text(sub).font(.system(size: 11.5)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) { examples() }.padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    /// „…” with a small grey label before it (בהתחלה / באמצע / בסוף), or none.
    private func example(_ label: String?, _ t: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let label { Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 44, alignment: .leading) }
            Text("\u{200F}„") + t + Text("”")
        }
    }

    private func say<G: View>(_ word: String, _ gives: G) -> some View {
        HStack(spacing: 8) {
            Text("\u{200F}„\(word)”")
            Text("←").foregroundStyle(.secondary)
            gives
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func symbol(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold, design: .monospaced))
            .frame(minWidth: 26, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .labelColor).opacity(0.08)))
    }
}

/// פימו's mark: a lasso with sparkles — you mark text, and it gets better (the owner's pick, 2026-12-07).
/// The sparkles are always orange; the lasso turns orange too when פימו's tab is the one open (owner, 2026-12-08).
struct PimoIcon: View {
    var full = true
    var body: some View {
        Image(systemName: "lasso.and.sparkles")
            .symbolRenderingMode(.palette)
            .foregroundStyle(KeysView.accent, full ? KeysView.accent : Color.secondary)   // layer 1 = the sparkles
    }
}

/// One key, drawn like the key on the keyboard. side: the small "ימני" under the symbol.
struct Keycap: View {
    private let label: String
    private let side: Bool

    init(_ label: String, side: Bool = false) { self.label = label; self.side = side }

    var body: some View {
        VStack(spacing: 0) {
            Text(label).font(.system(size: label.count > 1 ? 12.5 : 15, weight: .medium)).foregroundStyle(Brand.soft)
            if side { Text("ימני").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary) }
        }
        .frame(minWidth: 36, minHeight: side ? 34 : 26)
        .padding(.horizontal, label.count > 1 ? 6 : 0)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1.5))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

enum KeysSnapshot {
    /// Developer check: renders one tab to a PNG without showing anything on screen.
    ///   Kol --selftest keys <out.png> [0|1|2] [dark]
    static func render(to path: String, tab: Int, dark: Bool = false) -> Bool {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        return snapshot(NSHostingView(rootView: KeysView(tab: tab)), to: path, dark: dark)
    }

    static func snapshot(_ host: NSView, to path: String, dark: Bool) -> Bool {
        host.frame.size = host.fittingSize
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}

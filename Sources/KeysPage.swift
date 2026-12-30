import SwiftUI

/// "Keys & Instructions", a page of Kol's window, in three tabs: Recording (the keys), the wake word (the AI stage),
/// In a dictation (spoken layout and symbols). The panels sit on top of each other and only one shows, so the page is
/// as tall as the tallest tab and doesn't jump when the tab changes.
/// Reading order (a decision): the action and its keys on one line, the explanation under it, all on the leading side.
struct KeysPage: View {
    @State var tab = 0
    /// The user's transcription languages: which spoken commands apply.
    var languages = Prefs.shared.languages
    /// Whether the text model is on (Settings): without it the wake word and the spoken commands do nothing.
    @ObservedObject private var prefs = Prefs.shared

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
        .frame(width: MainView.width)
    }

    // MARK: - the tabs

    private var strip: some View {
        HStack(spacing: 0) {
            tabButton(0, tr("Recording", "הקלטה")) { Image(systemName: "mic").foregroundStyle(tab == 0 ? Brand.accent : .secondary) }
            separator
            tabButton(1, Wake.name) { PimoIcon(full: tab == 1) }
            separator
            tabButton(2, tr("In a dictation", "בתוך הכתבה")) {
                Image(systemName: "text.quote").foregroundStyle(tab == 2 ? Brand.accent : .secondary)
                    .compositingGroup()   // without it the left-to-right glyph draws blank in a full-width tab
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1) }
    }

    private var separator: some View { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1, height: 38) }

    private func tabButton<I: View>(_ n: Int, _ title: String, @ViewBuilder icon: () -> I) -> some View {
        let on = n == tab
        return Button { tab = n } label: {
            HStack(spacing: 6) {
                icon()
                Text(title).fontWeight(on ? .semibold : .regular)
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

    // MARK: - the panels

    @ViewBuilder private func panel(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch n {
            case 0: recording
            case 1: offNote; wake
            default: offNote; spoken
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// The keys. Each row: the action and its keys drawn as on the keyboard, then what to do, said in words — the side
    /// ("the right Option key") is part of the sentence, never a loose word beside a keycap. Hold and hands-free
    /// are one row: the same key, two ways.
    @ViewBuilder private var recording: some View {
        row("⌥", tr("Dictate", "הכתבה"), lines: [
            tr("Hold **\(KeyName.rightOption)** and speak. Let go, and the text is pasted.",
               "מחזיקים את **\(KeyName.rightOption)** ומדברים. משחררים, והטקסט מודבק."),
            tr("**Hands-free:** press it twice, and once more to finish.",
               "**בלי ידיים:** לוחצים עליו פעמיים, ולחיצה נוספת מסיימת."),
        ])
        Divider()
        row("⌥ + ⌘", tr("Transcribe what the Mac plays", "תמלול של מה שהמחשב משמיע"), lines: [
            tr("Kol writes what plays on the Mac, like a voice message or a video.",
               "\(ltr("Kol")) כותב את מה שמתנגן במחשב, כמו הודעה קולית או סרטון."),
        ] + (prefs.textModel ? [   // the mic listens for a request only when the text model can do it
            tr("You can also ask aloud: say “\(Wake.name), summarize it”, and it is done on the text. What you say without “\(Wake.name)” is left out.",
               "אפשר גם לבקש בקול: אומרים „\(Wake.name), תסכם”, והבקשה מתבצעת על הטקסט. מה שאומרים בלי „\(Wake.name)” לא נכנס."),
        ] : []) + [
            tr("Press **\(KeyName.rightOption)** and **\(KeyName.rightCommand)** together.",
               "לוחצים יחד על **\(KeyName.rightOption)** ועל **\(KeyName.rightCommand)**."),
            tr("Press the right Option key once more to finish.", "לחיצה נוספת על \(KeyName.rightOption) מסיימת."),
        ])
        Divider()
        row(tr("⎋ or ⌫", "⎋ או ⌫"), tr("Cancel", "ביטול"), lines: [
            tr("While recording: nothing is sent. By mistake? The recording waits in History, and can be transcribed from there.",
               "בזמן הקלטה: שום דבר לא נשלח. בטעות? ההקלטה מחכה בהיסטוריה, ואפשר לתמלל אותה משם."),
            tr("While listening to the Mac, only Esc cancels.", "בזמן הקשבה למחשב רק \(ltr("Esc")) מבטל."),
        ])
    }

    /// The wake word in its three uses, each with examples (a decision: anywhere in the sentence, on selected text,
    /// while listening to the Mac).
    @ViewBuilder private var wake: some View {
        let name = Wake.name
        use(tr("Anywhere in the sentence", "בכל מקום במשפט"),
            tr("Say “\(name)” and a request, and \(name) does it:", "אומרים „\(name)” ובקשה, ו\(name) מבצע אותה:")) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 3) {
                GridRow {
                    label(tr("At the start", "בהתחלה"))
                    example(tr("**\(name)**, make it polite: send me the file", "**\(name)**, תנסח בנימוס: תשלח לי את הקובץ"))
                }
                GridRow {
                    label(tr("In the middle", "באמצע"))
                    example(tr("Send me, **\(name)** make it polite, the file", "תשלח לי, **\(name)** תנסח בנימוס, את הקובץ"))
                }
                GridRow {
                    label(tr("At the end", "בסוף"))
                    example(tr("Send me the file, **\(name)** make it polite", "תשלח לי את הקובץ, **\(name)** תנסח בנימוס"))
                }
            }
        }
        Divider()
        use(tr("On selected text", "על טקסט מסומן"),
            tr("Select text first, and the request applies to it:", "מסמנים טקסט קודם, והבקשה חלה עליו:")) {
            example(tr("**\(name)**, translate this to French", "**\(name)**, תתרגם לאנגלית"))
        }
        Divider()
        use(tr("While listening to the Mac", "בזמן הקשבה למחשב"),
            tr("Add an instruction for what's playing:", "מוסיפים הוראה למה שמתנגן:")) {
            example(tr("**\(name)**, summarize it", "**\(name)**, תסכם"))
            example(tr("**\(name)**, just the numbers and dates", "**\(name)**, רק את המספרים והתאריכים"))
        }
    }

    /// Layout and symbols. These words are Hebrew and English only; Hebrew's are shown when Hebrew is spoken.
    @ViewBuilder private var spoken: some View {
        let hebrew = languages.contains("he")
        let english: [(String, Gives)] = [("new line", .words(tr("line break", "ירידת שורה"))),
                                          ("new paragraph", .words(tr("empty line", "שורה ריקה")))]
        let symbols: [(String, Gives)] = [("מקף", .symbol("-")), ("קו תחתון", .symbol("_")), ("סלש", .symbol("/"))]
        let hebrewLines: [(String, Gives)] = [("שורה חדשה", .words("ירידת שורה")), ("פסקה חדשה", .words("שורה ריקה"))] + symbols

        Text(tr("Say the word, and get:", "אומרים את המילה, ומקבלים:")).padding(.vertical, 8)
        if Loc.isRTL && hebrew {
            lines(hebrewLines)
        } else {
            lines(english)
            if hebrew {
                Text(tr("In Hebrew, also:", "בעברית גם:")).foregroundStyle(.secondary).padding(.top, 10).padding(.bottom, 2)
                lines(symbols)
            }
        }
        Text(tr("But when the word is part of what you mean, like “add a new line at the end”, it stays as said.",
                "אבל כשהמילה היא חלק מהמשפט, כמו „תוסיף שורה חדשה בסוף”, היא נשארת כמו שנאמרה."))
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }

    // MARK: - pieces

    /// Over the wake word's tab and the spoken commands' tab, when the text model is off in Settings.
    @ViewBuilder private var offNote: some View {
        if !prefs.textModel {
            Label(tr("Off in Settings, under “Dictation”", "כבוי בהגדרות, תחת „הכתבה”"), systemImage: "pause.circle")
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Brand.accentText)
                .compositingGroup()   // without it the symbol draws blank
                .padding(.top, 8).padding(.bottom, 2)
        }
    }

    private enum Gives { case words(String), symbol(String) }

    @ViewBuilder private func lines(_ list: [(String, Gives)]) -> some View {
        ForEach(Array(list.enumerated()), id: \.offset) { i, line in
            if i > 0 { Divider() }
            HStack(spacing: 8) {
                Text(quoted(line.0))
                Image(systemName: "arrow.forward").font(.system(size: 11)).foregroundStyle(.secondary)   // mirrors in RTL
                switch line.1 {
                case .words(let w): Text(w).foregroundStyle(.secondary)
                case .symbol(let s): symbol(s)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        }
    }

    /// Action [keys]            — on one line
    /// what to do, in words    — each line one sentence, its key names bold
    private func row(_ keys: String, _ title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                KeyLine(keys)
            }
            .padding(.bottom, 3)
            ForEach(lines, id: \.self) { line in
                Text(Brand.styled(line)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private func use<E: View>(_ title: String, _ sub: String, @ViewBuilder examples: () -> E) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13.5, weight: .medium))
            Text(sub).font(.system(size: 11.5)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) { examples() }.padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func label(_ s: String) -> some View { Text(s).font(.system(size: 11.5)).foregroundStyle(.secondary) }

    /// A spoken example in quotes, the wake word bold and orange.
    private func example(_ markdown: String) -> some View { Text(Brand.styled(quoted(markdown), accent: true)) }

    /// In Hebrew a right-to-left mark first: a line that starts with „ must still read from the right.
    private func quoted(_ s: String) -> String { (Loc.isRTL ? "\u{200F}" : "") + Loc.quote(s) }

    private func symbol(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold, design: .monospaced))
            .frame(minWidth: 26, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .labelColor).opacity(0.08)))
    }
}

/// The wake word's mark: a lasso with sparkles — you mark text, and it gets better. The sparkles are always orange;
/// the lasso turns orange too when its tab is the one open.
struct PimoIcon: View {
    var full = true
    var body: some View {
        Image(systemName: "lasso.and.sparkles")
            .symbolRenderingMode(.palette)
            .foregroundStyle(Brand.accent, full ? Brand.accent : Color.secondary)   // layer 1 = the sparkles
    }
}

/// Keys in a sentence, from one translatable string: ⌥ ⌘ ⎋ ⌫ become keycaps, the words between them stay words
/// ("Hold right ⌥" / "מחזיקים ⌥ ימני"). The words keep the language's order; each key is drawn as on the keyboard.
struct KeyLine: View {
    let parts: [Part]

    enum Part: Equatable { case words(String), key(Character) }

    init(_ template: String) { parts = KeyLine.parse(template) }

    static func parse(_ template: String) -> [Part] {
        var parts: [Part] = [], words = ""
        func flush() {
            let w = words.trimmingCharacters(in: .whitespaces)
            if !w.isEmpty { parts.append(.words(w)) }
            words = ""
        }
        for c in template {
            if Keycap.of(c) != nil { flush(); parts.append(.key(c)) } else { words.append(c) }
        }
        flush()
        return parts
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case .words(let w): Text(w).font(.system(size: 12)).foregroundStyle(.secondary)
                case .key(let c): Keycap.of(c)
                }
            }
        }
    }
}

/// One key, drawn like a MacBook's: the symbol on top, the key's word under it ("⌥" over "option"). A key right of the
/// space bar has its symbol on the left and its word on the right, as on the keyboard (and the README's demo) —
/// a physical key, so it never mirrors.
struct Keycap: View {
    let symbol: String?
    let word: String
    var width: CGFloat = 46
    var wordOnRight = true

    static let option = Keycap(symbol: "⌥", word: "option")
    static let command = Keycap(symbol: "⌘", word: "command", width: 58)
    static let esc = Keycap(symbol: nil, word: "esc", width: 40, wordOnRight: false)
    static let delete = Keycap(symbol: nil, word: "delete", width: 52)

    /// The key a symbol stands for in a KeyLine.
    static func of(_ c: Character) -> Keycap? {
        switch c {
        case "⌥": option
        case "⌘": command
        case "⎋": esc
        case "⌫": delete
        default: nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let symbol {
                Text(symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.accentText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            Text(word).font(.system(size: 9, weight: .medium))
                .foregroundStyle(symbol == nil ? Brand.accentText : Color.secondary)
                .frame(maxWidth: .infinity, alignment: wordOnRight ? .trailing : .leading)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(width: width, height: 34)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1.5))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel([symbol, word].compactMap { $0 }.joined(separator: " "))
    }
}

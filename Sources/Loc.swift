// The language of everything the user reads. English is the base; Hebrew is the translation.
// Each call site holds both:  tr("Settings", "הגדרות").  Direction, dates and quotes follow from the same choice.

import AppKit
import SwiftUI

enum UILanguage: String, CaseIterable, Identifiable {
    case en, he
    var id: String { rawValue }
    /// Always in its own language, so a user who can't read the current one still finds theirs.
    var nativeName: String { self == .en ? "English" : "עברית" }
}

enum Loc {
    /// The user's choice (wizard's first screen, settings), else Hebrew when this Mac shows any sign of it.
    static var language: UILanguage { forced ?? Prefs.shared.uiLanguage ?? (Languages.macSpeaksHebrew ? .he : .en) }

    /// Checks and snapshots render in a given language without touching the user's choice.
    static var forced: UILanguage?
    static func with<T>(_ language: UILanguage, _ body: () -> T) -> T {
        let was = forced
        forced = language
        defer { forced = was }
        return body()
    }

    /// Saves the choice and tells every open window to redraw in it.
    static func choose(_ language: UILanguage) {
        guard language != self.language || Prefs.shared.uiLanguage == nil else { return }
        Prefs.shared.uiLanguage = language
        NotificationCenter.default.post(name: changed, object: nil)
    }
    static let changed = Notification.Name("kol.uiLanguageChanged")

    static var isRTL: Bool { language == .he }
    static var direction: LayoutDirection { isRTL ? .rightToLeft : .leftToRight }
    static var writingDirection: NSWritingDirection { isRTL ? .rightToLeft : .leftToRight }
    static var locale: Locale { Locale(identifier: isRTL ? "he_IL" : "en_US") }

    /// Quoted speech: „פימו, תסכם” / “Pimo, summarize”.
    static func quote(_ s: String) -> String { isRTL ? "„\(s)”" : "“\(s)”" }

    /// A count in the UI's digits and grouping ("4,000"), kept in order inside Hebrew.
    static func number(_ n: Int) -> String { ltr(n.formatted(.number.locale(locale))) }

    /// A length as m:ss ("7:20"), kept in order inside Hebrew.
    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return ltr(String(format: "%d:%02d", s / 60, s % 60))
    }
}

/// The text in the UI's language. English first: it is the base.
func tr(_ en: String, _ he: String) -> String { Loc.language == .he ? he : en }

/// Latin text, numbers or shortcuts inside a Hebrew sentence keep their order (an LTR isolate). Plain in English.
func ltr(_ s: String) -> String { Loc.isRTL ? "\u{2066}\(s)\u{2069}" : s }

/// Kol's keys, named in words: a symbol alone (⌥) is unclear to many users.
enum KeyName {
    /// In sentences: "Hold the right Option key".
    static var rightOption: String { tr("the right Option key", "ה־\(ltr("Option")) הימני") }
    static var rightCommand: String { tr("the right Command key", "ה־\(ltr("Command")) הימני") }
    /// In the pill, where every character counts.
    static var rightOptionShort: String { tr("right Option", "\(ltr("Option")) ימני") }
}

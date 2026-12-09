import Foundation

/// The wake word: a made-up name that asks for the second stage, the AI. Said anywhere in a dictation:
///   "Pimo, translate to English" with text selected   → the selection is translated in place
///   "send me the file, Pimo make it polite"          → a polite message is pasted
/// The whole dictation goes to the model, which separates the request from the words it is about.
/// Made up on purpose: a real word would turn ordinary sentences into instructions. Only the name as a word of its
/// own counts: "לפימו" / "פימות" are other words (without a pause after the name the transcriber can merge it with
/// the next word; that dictation then stays a dictation, by design).
enum Wake {
    /// How the UI writes it: "פימו" in Hebrew, "Pimo" (say "PEE-mo") in English.
    static var name: String { tr("Pimo", "פימו") }

    /// How the prompts name it: both spellings, so the model knows it whatever the script.
    static let promptName = "Pimo (פימו)"

    /// Sent to the transcriber, so it spells the name the same way every time: in Hebrew letters when Hebrew is
    /// spoken (checked on synthetic speech: "פימו," every time, with a short pause after it), else in Latin ones.
    static func keywords(for languages: [String]) -> [String] { languages.contains("he") ? ["פימו"] : ["Pimo"] }

    /// The name as a single word. Words in the alphabetic scripts that write their vowels (Latin, Cyrillic, Greek)
    /// are folded to Latin ("Пимо", "Πίμο" → "pimo") and matched against a closed list; any other script is matched
    /// only as written, because transliterating it can land on "pimo" by chance (Korean 피모, Japanese ピモ).
    /// Never add a real word ("primo", "мимо", "pimu"): it would make ordinary speech an instruction.
    static func isName(_ word: String, languages: [String]) -> Bool {
        let w = word.applyingTransform(.stripDiacritics, reverse: false) ?? word   // drops niqqud and accents
        if written.contains(w) { return true }
        guard word.unicodeScalars.allSatisfy(foldable) else { return false }
        let latin = (w.applyingTransform(.toLatin, reverse: false) ?? w)
            .applyingTransform(.stripDiacritics, reverse: false)?.lowercased() ?? w.lowercased()
        return latinSpellings.contains(latin) || (latin == "fimo" && languages.contains("he"))   // פ is also "f"
    }

    /// Spellings in scripts that aren't folded (Hebrew and Arabic don't write the vowels).
    private static let written: Set<String> = ["פימו", "פים׳ו", "פים'ו", "بيمو", "پیمو", "پيمو"]
    private static let latinSpellings: Set<String> = ["pimo", "pymo", "peemo"]

    /// A letter of Latin, Greek or Cyrillic, or a combining accent.
    private static func foldable(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF: true   // Latin
        case 0x300...0x36F: true                                             // combining accents
        case 0x370...0x3FF, 0x1F00...0x1FFF: true                            // Greek
        case 0x400...0x52F: true                                             // Cyrillic
        default: false
        }
    }

    /// The name is said somewhere in it, as a word of its own.
    static func mentioned(in raw: String, languages: [String] = Prefs.shared.languages) -> Bool {
        Words.split(raw).contains { isName($0, languages: languages) }
    }

    /// The name and nothing else ("Pimo.") — there is no request.
    static func alone(in raw: String, languages: [String] = Prefs.shared.languages) -> Bool {
        let w = Words.split(raw)
        return !w.isEmpty && w.allSatisfy { isName($0, languages: languages) }
    }
}

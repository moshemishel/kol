import Foundation

/// The small typography of a paste: a space in front when the text would stick to the word before the caret, and no
/// final period in chat apps.
enum Spacing {
    /// Sentence-ending periods across scripts: Latin ".", CJK "。" / "｡", Devanagari "।", Urdu "۔", Armenian "։".
    private static let periods: Set<Character> = [".", "。", "｡", "।", "۔", "։"]

    /// Chat messages don't end with a period: "נדבר מחר." → "נדבר מחר", "好的。" → "好的". "…", "..", "?" and "!" stay.
    static func withoutFinalPeriod(_ text: String) -> String {
        var t = text
        while let c = t.last, c.isWhitespace { t.removeLast() }
        guard let last = t.last, periods.contains(last) else { return text }
        t.removeLast()
        if let before = t.last, periods.contains(before) { return text }   // an ellipsis written as dots
        return t
    }

    /// " " when the text would otherwise stick to what is before the caret ("שלום" + "מה" → "שלום מה").
    /// Never in scripts written without spaces (Chinese, Japanese, Thai).
    static func lead(before: Character?, text: String) -> String {
        guard let b = before, let f = text.first, !b.isWhitespace, !f.isWhitespace else { return "" }
        guard !unspaced(b), !unspaced(f) else { return "" }
        let afterWord = b.isLetter || b.isNumber || ".,;:!?)]}…،؛؟»".contains(b)
        let startsWord = f.isLetter || f.isNumber || f == "(" || f == "«"
        return afterWord && startsWord ? " " : ""
    }

    /// Han, kana, Thai, Lao, Khmer, Myanmar, and CJK punctuation: words there are not separated by spaces.
    private static func unspaced(_ c: Character) -> Bool {
        c.unicodeScalars.contains { s in
            switch s.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF,              // Thai, Lao, Myanmar, Khmer
                 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,              // CJK punctuation, kana, Han
                 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x2FA1F: true       // compatibility, full width
            default: false
            }
        }
    }
}

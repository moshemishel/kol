import Foundation

/// The one way Kol splits spoken text into words: snippets, spoken commands, the wake word, the word counter.
/// Word boundaries come from the system's word breaker, so Chinese, Japanese and Thai — written without spaces —
/// are words too, and "don't" / "ג׳ון" stay one word. Punctuation and symbols are never words.
enum Words {
    /// "החתימה שלי." / "  My Address! " → ["החתימה", "שלי"] / ["my", "address"]: lowercased.
    static func split(_ s: String) -> [String] {
        var out: [String] = []
        s.enumerateSubstrings(in: s.startIndex..., options: [.byWords, .localized]) { w, _, _, _ in
            if let w { out.append(w.lowercased()) }
        }
        return out
    }

    /// How many words were said, for the counter and the card's reading time.
    static func count(_ s: String) -> Int {
        var n = 0
        s.enumerateSubstrings(in: s.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
        return n
    }

    /// The words joined back with single spaces: "  My   Address! " → "my address".
    static func normalize(_ s: String) -> String { split(s).joined(separator: " ") }
}

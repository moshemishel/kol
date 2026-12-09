import Foundation

/// Voice snippets: say a saved phrase — alone — and its saved text goes in instead ("my signature" → the signature).
/// Only the whole dictation counts, so the phrase inside a sentence stays a normal sentence.
/// The saved text stays on this Mac (`Prefs.snippets`); only the spoken phrase goes to OpenAI, as audio.
enum Snippets {
    struct Item: Codable, Identifiable, Equatable {
        var id = UUID()
        var phrase: String
        var text: String
    }

    /// Case, punctuation and spacing don't count: "My Address!" matches "my address".
    static func match(_ raw: String, in items: [Item] = Prefs.shared.snippets) -> Item? {
        let said = Words.normalize(raw)
        guard !said.isEmpty else { return nil }
        return items.first { !$0.text.isEmpty && Words.normalize($0.phrase) == said }
    }
}

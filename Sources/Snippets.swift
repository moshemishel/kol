import Foundation

/// Voice snippets: say a saved phrase — alone — and its saved text goes in instead ("החתימה שלי" → the signature).
/// Only the whole dictation counts, so the phrase inside a sentence stays a normal sentence.
/// The saved text stays on this Mac (UserDefaults); only the spoken phrase goes to OpenAI, as audio.
enum Snippets {
    struct Item: Codable, Identifiable, Equatable {
        var id = UUID()
        var phrase: String
        var text: String
    }

    private static let key = "snippets"

    static var all: [Item] {
        get {
            guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([Item].self, from: d)) ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static func match(_ raw: String, in items: [Item] = all) -> Item? {
        let said = normalize(raw)
        guard !said.isEmpty else { return nil }
        return items.first { !$0.text.isEmpty && normalize($0.phrase) == said }
    }

    /// "החתימה שלי." / "  My Address! " → "החתימה שלי" / "my address": case, punctuation and spacing don't count.
    static func normalize(_ s: String) -> String { splitWords(s).joined(separator: " ") }
}

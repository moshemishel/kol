import Foundation

/// "פימו": a made-up name that asks for the second stage, the AI. Hold Right ⌥ and say it anywhere in the dictation:
///   "פימו, תתרגם לאנגלית" with text selected      → the selection is translated in place
///   "תשלח לי את הקובץ, פימו תנסח בנימוס"          → a polite message is pasted
/// The whole dictation goes to the model, which separates the request from the words it is about.
/// Only the name as a word of its own: "לפימו" / "פימות" are other words. Made up on purpose — a real word would turn
/// ordinary sentences into instructions.
enum Wake {
    static let name = "פימו"
    /// How the transcriber may write it (checked on synthetic speech, 2026-11-24: "פימו," every time
    /// with a short pause after the name; without the pause it can merge with the next word).
    static let spellings: Set<String> = ["פימו", "pimo", "peemo", "fimo"]

    /// The name is said somewhere in it, as a word of its own.
    static func mentioned(in raw: String) -> Bool {
        splitWords(raw).contains(where: spellings.contains)
    }

    /// The name and nothing else: "פימו." — there is no request.
    static func alone(in raw: String) -> Bool {
        let w = splitWords(raw)
        return !w.isEmpty && w.allSatisfy(spellings.contains)
    }
}

import Foundation

/// Layout and symbols said inside a dictation: "new line" → a line break, "מקף" → "-".
/// Hebrew and English only: these are the commands the owner uses and the prompts describe. Other languages get the
/// English ones. The transcriber punctuates by itself, so the text model runs ONLY when one of these is said.
enum SpokenCommands {
    static let english = ["new line", "newline", "new paragraph"]
    // Not "נקודה" / "נקודתיים": everyday words ("נקודה טובה", "תיקונים נקודתיים"), and the transcriber writes . and :
    // by itself. Every trigger costs ~1s of text model on each dictation that has it.
    static let hebrew = ["שורה חדשה", "פסקה חדשה", "מקף", "קו תחתון", "סלש", "סלאש"]

    /// The phrases that count for these languages.
    static func triggers(for languages: [String]) -> [String] {
        languages.contains("he") ? english + hebrew : english
    }

    /// One of them, as whole words ("online" is not "new line"; "שורות חדשות" is not "שורה חדשה").
    /// In Hebrew a leading ו ("and") still counts: "ושורה חדשה". "בסלש" / "המקף" are content, not commands.
    static func said(in raw: String, languages: [String] = Prefs.shared.languages) -> Bool {
        let s = " " + Words.split(raw).joined(separator: " ") + " "
        let hebrew = languages.contains("he")
        return triggers(for: languages).contains { t in
            let w = Words.normalize(t)
            return s.contains(" \(w) ") || (hebrew && s.contains(" ו\(w) "))
        }
    }
}

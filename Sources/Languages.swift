// The languages Kol transcribes, and the signals this Mac gives about its user's languages.
// The list is a hint to the transcriber, never one forced language: a sentence may mix them.

import Carbon
import Foundation

// The user's own list is a setting: `Prefs.shared.languages`.
enum Languages {
    /// From this Mac (read once): on a Hebrew Mac with an ABC keyboard, ["he", "en"].
    static let detected: [String] = detect(preferred: Locale.preferredLanguages, keyboards: keyboards(),
                                            region: Locale.current.region?.identifier)

    /// True when anything on this Mac points at Hebrew; the UI's default language follows it (Loc).
    static var macSpeaksHebrew: Bool { detected.contains("he") }

    /// In this order: the preferred languages, each enabled keyboard's main language, Hebrew when the region is
    /// Israel, and English always (it is in every sentence: names, apps, code).
    static func detect(preferred: [String], keyboards: [String], region: String?) -> [String] {
        normalize(preferred + keyboards + (region == "IL" ? ["he"] : []) + ["en"])
    }

    /// Base codes, supported ones only, each once, first mention first.
    static func normalize(_ codes: [String]) -> [String] {
        var seen = Set<String>()
        return codes.compactMap(base).filter { supported.contains($0) && seen.insert($0).inserted }
    }

    /// "he-IL" → "he"; macOS and ISO spellings that differ from the transcriber's.
    static func base(_ code: String) -> String? {
        guard let first = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first else { return nil }
        let c = first.lowercased()
        return ["iw": "he", "nb": "no", "nn": "no", "fil": "tl", "in": "id"][c] ?? c
    }

    /// The language's name, written in the UI's language ("Hebrew" / "עברית").
    static func name(_ code: String) -> String { name(code, in: Loc.locale) }

    /// The language's name in English, for the prompts.
    static func englishName(_ code: String) -> String { name(code, in: Locale(identifier: "en_US")) }

    private static func name(_ code: String, in locale: Locale) -> String {
        locale.localizedString(forLanguageCode: code).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? code
    }

    /// Languages the transcriber handles well (OpenAI's list), as ISO 639-1 codes.
    static let supported: Set<String> = [
        "af", "ar", "hy", "az", "be", "bs", "bg", "ca", "zh", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "gl",
        "de", "el", "he", "hi", "hu", "is", "id", "it", "ja", "kn", "kk", "ko", "lv", "lt", "mk", "ms", "mr", "mi",
        "ne", "no", "fa", "pl", "pt", "ro", "ru", "sr", "sk", "sl", "es", "sw", "sv", "tl", "ta", "th", "tr", "uk",
        "ur", "vi", "cy",
    ]

    /// The main language of each enabled keyboard (the first one: ABC also lists Afrikaans and others).
    private static func keyboards() -> [String] {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String] as CFDictionary
        let sources = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
        return sources.compactMap { source in
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
            return (Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? [String])?.first
        }
    }
}

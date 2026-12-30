import Foundation

/// Where settings live: UserDefaults for the app, `Prefs.Memory` for the checks and the snapshots.
protocol SettingsStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}
extension UserDefaults: SettingsStore {}

/// Every setting Kol keeps, in one place: its key, its default, and the migrations of old keys.
/// One rule: everything — the pipeline and the views — reads `Prefs.shared`. A view holds it as an `@ObservedObject`
/// to redraw when a setting changes, and binds a switch with `$prefs.textModel`.
/// Written from the main thread (the UI); read from anywhere (`tr()` reads the UI language off the main thread too).
/// Not `@MainActor` for that reason; UserDefaults is thread-safe.
final class Prefs: ObservableObject {
    private(set) static var shared = Prefs(UserDefaults.standard)

    /// `--selftest unit` and the renders: a store in memory, so a check never reads or writes the owner's settings
    /// and leaves no file in ~/Library/Preferences.
    static func useScratch() { shared = Prefs(Memory()) }

    final class Memory: SettingsStore {
        private var values: [String: Any] = [:]
        func object(forKey key: String) -> Any? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func removeObject(forKey key: String) { values[key] = nil }
    }

    private let d: SettingsStore
    init(_ store: SettingsStore) { d = store }

    /// Settings in memory (the checks prove they run on these).
    var inMemory: Bool { d is Memory }

    // MARK: - dictation

    /// The second layer, OpenAI's text model: the wake word's requests and the spoken layout ("new line", "מקף"…).
    /// Off: Kol only transcribes. Nothing goes to the text model, the wake word is plain words, and listening to the
    /// Mac leaves the mic closed (it was open only to hear an instruction).
    var textModel: Bool { get { bool("textModel", true) } set { set(newValue, "textModel") } }
    /// No final period in chat apps.
    var chatNoPeriod: Bool { get { bool("noChatPeriod", true) } set { set(newValue, "noChatPeriod") } }
    /// A short sound the moment the mic really records.
    var readySound: Bool { get { bool("readySound", true) } set { set(newValue, "readySound") } }
    /// The Mac's sound (music, videos) goes down while dictating.
    var lowerVolume: Bool { get { bool("duck", true) } set { set(newValue, "duck") } }
    /// Dictations and what the Mac played are kept for a week (History.swift).
    var keepHistory: Bool { get { bool("history", true) } set { set(newValue, "history") } }

    /// The personal dictionary: words the transcriber should spell as written. Empty on a new Mac.
    var dictionary: [String] {
        get { d.object(forKey: "keywords") as? [String] ?? [] }
        set {
            var seen = Set<String>()
            let clean = newValue.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            set(clean, "keywords")
        }
    }

    /// Voice snippets: a saved phrase said alone pastes its text.
    var snippets: [Snippets.Item] {
        get { (d.object(forKey: "snippets") as? Data).flatMap { try? JSONDecoder().decode([Snippets.Item].self, from: $0) } ?? [] }
        set { set(try? JSONEncoder().encode(newValue), "snippets") }
    }

    // MARK: - languages

    /// The languages the user speaks: their own list once they confirmed or edited it, else what this Mac shows.
    var languages: [String] {
        get { savedLanguages ?? Languages.detected }
        set { set(Languages.normalize(newValue), "languages") }
    }
    /// The user's own list, if they ever confirmed or edited it.
    var savedLanguages: [String]? {
        (d.object(forKey: "languages") as? [String]).map(Languages.normalize).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The UI language the user picked (read it as `Loc.language`).
    var uiLanguage: UILanguage? {
        get { (d.object(forKey: "uiLanguage") as? String).flatMap(UILanguage.init) }
        set { set(newValue?.rawValue, "uiLanguage") }
    }

    // MARK: - voice messages

    /// A new audio file in Downloads: left alone / transcribed / transcribed, then moved to the Trash.
    enum Downloads: String, CaseIterable { case off, transcribe, trash }
    var downloads: Downloads {
        get { (d.object(forKey: "downloads") as? String).flatMap(Downloads.init) ?? .transcribe }
        set { set(newValue.rawValue, "downloads") }
    }
    /// The user answered (the wizard's step, or the setting): until then, Downloads is not watched.
    var downloadsAnswered: Bool { d.object(forKey: "downloads") != nil }

    // MARK: - the app's own state

    /// The wizard was finished (Setup*.swift): launch no longer opens it.
    var setupDone: Bool { get { bool("setupDone", false) } set { set(newValue, "setupDone") } }
    /// The window's page seen last.
    var windowPage: String? { get { d.object(forKey: "windowPage") as? String } set { set(newValue, "windowPage") } }
    /// The history page's summary shows the time transcribed and its cost, instead of the words.
    var historyShowsCost: Bool { get { bool("historyCost", false) } set { set(newValue, "historyCost") } }

    /// Where the user dragged the pill: x = its centre as a fraction of the screen's width; y = the distance from the
    /// top of the screen (top) or from above the Dock. nil = the usual spot.
    struct PillSpot { var x: Double; var y: Double; var top: Bool }
    var pillSpot: PillSpot? {
        get {
            guard let x = d.object(forKey: "pillX") as? Double else { return nil }
            return PillSpot(x: x, y: d.object(forKey: "pillY") as? Double ?? 28, top: bool("pillTop", false))
        }
        set {
            objectWillChange.send()
            if let s = newValue {
                d.set(s.x, forKey: "pillX"); d.set(s.y, forKey: "pillY"); d.set(s.top, forKey: "pillTop")
            } else {
                ["pillX", "pillY", "pillTop"].forEach(d.removeObject)
            }
        }
    }

    /// While the Mac's sound is lowered: which device, from and to what. Left behind by a quit or a crash, it lets the
    /// next launch put the volume back (Ducker.swift).
    struct DuckNote { var device: String; var from: Double; var to: Double }
    var duckNote: DuckNote? {
        get {
            guard let n = d.object(forKey: "duckNote") as? [String: Any], let u = n["uid"] as? String,
                  let f = n["from"] as? Double, let t = n["to"] as? Double else { return nil }
            return DuckNote(device: u, from: f, to: t)
        }
        set { d.set(newValue.map { ["uid": $0.device, "from": $0.from, "to": $0.to] }, forKey: "duckNote") }   // not a setting: no redraw
    }

    /// The word counter, per day: ["2026-11-24": [words, seconds spoken, dictations]] (Usage.swift).
    var usageDays: [String: [Double]] {
        get { (d.object(forKey: "usage") as? [String: [Double]])?.filter { $0.value.count == 3 } ?? [:] }
        set { set(newValue, "usage") }
    }
    /// Seconds of audio billed for transcription, per day: every recording, file and listening (Usage.swift).
    var transcribedDays: [String: Double] {
        get { d.object(forKey: "transcribed") as? [String: Double] ?? [:] }
        set { set(newValue, "transcribed") }
    }

    // MARK: - migrations

    /// Keys of removed features go; a new counter starts from what is known.
    func migrate() {
        // the open-mic option (2026-12-06); the first duck note; the layout switch, now part of `textModel` (2026-12-09)
        ["warmMicUntil", "duckedFrom", "cleanup"].forEach(d.removeObject)
        // the transcription counter (2026-12-09) starts from the dictations' own seconds: files and listening before
        // it were never counted
        if d.object(forKey: "transcribed") == nil { transcribedDays = usageDays.mapValues { $0[1] } }
    }

    // MARK: - storage

    private func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }

    private func set(_ value: Any?, _ key: String) {
        objectWillChange.send()
        if let value { d.set(value, forKey: key) } else { d.removeObject(forKey: key) }
    }
}

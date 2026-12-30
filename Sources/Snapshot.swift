import PDFKit
import SwiftUI

/// Draws Kol's windows, the pill and the card to a PNG without showing anything on screen, in either UI language.
/// Made-up examples only: the settings come from a throwaway store, never the user's history, key or words.
///   Kol --selftest snapshot <png> [saved|missing|error|full|keys|history|history-cost|history-empty|history-playing|history-cancelled|bilingual|pill] [en|he]
///   Kol --selftest keys <png> [0|1|2] [dark] [off] [en|he]   (off: the text model switched off in Settings)
///   Kol --selftest setup <png> [list|mic-denied|ax|langs|dl|key|key-error|try|tried|done|hello] [en|he]
///   (snapshot … pill: every kind of pill, and the card. bilingual: the settings of someone who speaks English and
///   Hebrew.) Without en / he: the UI's language.
@MainActor enum Snapshot {
    static let windowStates = ["saved", "missing", "error", "full", "keys", "history", "history-cost", "history-empty", "history-playing", "history-cancelled", "bilingual"]
    static let setupStates = ["list", "mic-denied", "ax", "langs", "dl", "key", "key-error", "try", "tried", "done", "hello"]

    struct Scene {
        enum Content { case swiftUI(AnyView, size: CGSize?), appKit(NSView) }
        var content: Content
        var dark = false
    }

    /// `--selftest <command> <png> [options] [en|he]`: true when the PNG was written.
    static func run(_ command: String, _ args: [String]) -> Bool {
        guard let path = args.first else { return false }
        let options = Array(args.dropFirst())
        let language = options.compactMap(UILanguage.init).last ?? Loc.language
        return Loc.with(language) {
            guard let scene = scene(command, options.filter { UILanguage(rawValue: $0) == nil }) else { return false }
            guard let png = image(scene)?.representation(using: .png, properties: [:]) else { return false }
            return (try? png.write(to: URL(fileURLWithPath: path))) != nil
        }
    }

    /// Every scene the commands can draw, by name, for the checks.
    static var all: [(name: String, make: () -> Scene?)] {
        typealias Entry = (name: String, make: () -> Scene?)
        var list: [Entry] = windowStates.map { s in ("window \(s)", { scene("snapshot", [s]) }) }
        list += (0..<3).map { n -> Entry in ("keys \(n)", { scene("keys", [String(n)]) }) }
        list.append(("keys 1 off", { scene("keys", ["1", "off"]) }))
        list += setupStates.map { s -> Entry in ("setup \(s)", { scene("setup", [s]) }) }
        list.append(("pill", { scene("snapshot", ["pill"]) }))
        return list
    }

    // MARK: - drawing

    static func image(_ scene: Scene, settle: TimeInterval = 0.4) -> NSBitmapImageRep? {
        let (window, view) = place(scene, settle: settle)
        defer { window.close() }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// The text the scene draws (as a PDF reads it back): what the user would see, in its script.
    static func drawnText(_ scene: Scene) -> String {
        let (window, view) = place(scene, settle: 0.02)
        defer { window.close() }
        return quietly {   // CoreText's notes about system fonts in a PDF: noise
            PDFDocument(data: view.dataWithPDF(inside: view.bounds))?.string ?? ""
        }
    }

    private static func place(_ scene: Scene, settle: TimeInterval) -> (NSWindow, NSView) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)   // no Dock icon, and not counted as a running Kol
        let view: NSView
        switch scene.content {
        case .swiftUI(let root, let size):
            let host = NSHostingView(rootView: root)
            host.frame.size = size ?? host.fittingSize
            view = host
        case .appKit(let v):
            view = v
        }
        let w = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: scene.dark ? .darkAqua : .aqua)
        w.contentView = view
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(settle))
        return (w, view)
    }

    private static func quietly<T>(_ body: () -> T) -> T {
        let saved = dup(STDERR_FILENO), null = open("/dev/null", O_WRONLY)
        dup2(null, STDERR_FILENO)
        defer { dup2(saved, STDERR_FILENO); close(saved); close(null) }
        return body()
    }

    // MARK: - the scenes

    static func scene(_ command: String, _ options: [String]) -> Scene? {
        let state = options.first ?? ""
        switch command {
        case "snapshot": return state == "pill" ? pills() : window(state.isEmpty ? "missing" : state)
        case "keys":
            samplePrefs().textModel = !options.contains("off")
            return Scene(content: .swiftUI(AnyView(KeysPage(tab: Int(state) ?? 0, languages: languages).kolWindow()), size: nil),
                         dark: options.contains("dark"))
        case "setup": return setup(state.isEmpty ? "list" : state)
        default: return nil
        }
    }

    private static func window(_ state: String) -> Scene? {
        guard windowStates.contains(state) else { return nil }
        let prefs = samplePrefs()
        prefs.windowPage = state == "keys" ? "keys" : state.hasPrefix("history") ? "history" : "settings"
        if state == "full" { prefs.snippets = [example.snippet, Snippets.Item(phrase: "", text: "")] }
        if state == "bilingual" { prefs.languages = ["en", "he"] }
        let missing = state == "missing" || state == "error"
        let model = WindowModel(controls: nil, key: KeyEntry(saved: !missing))
        if state == "error" {
            model.key.draft = "sk-not-a-real-key"
            model.key.note = .rejected(.badKey)
            var w = Warning.unsent {}
            w.dismiss = {}
            model.warning = w
        }
        if state == "history" || state == "history-cost" {
            prefs.historyShowsCost = state == "history-cost"
            let now = Date()
            model.history = example.history.map { History.Entry(at: now.addingTimeInterval(-$0.hoursAgo * 3600), text: $0.text) }
            model.history[1].fromMac = true
            // made-up counts: [words, seconds spoken, dictations] per day — this week, this month, months ago
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            let ago = { (days: Double) in day.string(from: now.addingTimeInterval(-days * 86_400)) }
            prefs.usageDays = [ago(0): [1_240, 520, 31], ago(1): [2_310, 980, 54], ago(2): [1_870, 760, 47],
                               ago(6): [2_900, 1_200, 70], ago(70): [9_800, 4_100, 260]]
            // seconds billed: the dictations, and some voice messages and listening on top
            prefs.transcribedDays = [ago(0): 610, ago(1): 1_340, ago(2): 760, ago(6): 1_900, ago(70): 5_200]
        }
        // the last recording: above the texts, and alone (no texts) while it plays
        if state == "history" { model.lastRecording = LastRecording.Info(at: Date().addingTimeInterval(-0.3 * 3600), seconds: 12) }
        if state == "history-cancelled" { model.lastRecording = LastRecording.Info(at: Date(), seconds: 128, waits: true) }
        if state == "history-playing" {
            model.lastRecording = LastRecording.Info(at: Date(), seconds: 754, playingSince: Date().addingTimeInterval(-300))
        }
        let height = state == "full" ? 2400 : MainView.pageHeight
        return Scene(content: .swiftUI(AnyView(MainView(model: model, height: height)), size: nil))
    }

    private static func setup(_ state: String) -> Scene? {
        guard setupStates.contains(state) else { return nil }
        if state == "hello" {
            return Scene(content: .swiftUI(AnyView(HelloView(style: SetupWindow.hello, fixed: 60)), size: CGSize(width: 1280, height: 800)))
        }
        _ = samplePrefs()
        let m = SetupModel(controls: nil, key: KeyEntry(saved: false))
        m.languages = languages
        m.languagesConfirmed = false
        m.voiceMessagesAnswered = false
        let order = ["list", "ax", "langs", "dl", "key"]   // each state: the steps before it are done
        if let i = order.firstIndex(of: state == "key-error" ? "key" : state), i > 0 {
            let steps = SetupModel.Step.allCases
            m.mic = i > 0
            m.accessibility = i > 1
            m.languagesConfirmed = i > 2
            m.voiceMessagesAnswered = i > 3
            m.open = steps[i]
        }
        switch state {
        case "mic-denied": m.micDenied = true
        case "ax": m.waitingForAccessibility = true
        case "key-error": m.key.draft = "sk-not-a-real-key"; m.key.note = .rejected(.badKey)
        case "try": m.phase = .trying
        case "tried": m.phase = .trying; m.tried = example.firstTry
        case "done": m.phase = .done
        default: break
        }
        return Scene(content: .swiftUI(AnyView(SetupView(model: m)), size: nil))
    }

    /// Each kind of pill with its real words, and a card, on a dark desk.
    private static func pills() -> Scene {
        let shown: [Progress] = [.opening, .recording, .handsFree, .listening, .transcribing, .transcribingFile, .timeLimit]
        var views: [NSView] = shown.map { Pill.preview($0.kind, text: $0.text) }
        views.append(Pill.preview(.info, text: Notice.noTextField.text))
        views.append(Pill.preview(.error, text: Failure.api(.offline, resend: true).text))
        for (title, copied) in [(CardTitle.file(seconds: 26), false), (.notPasted, true), (.maybePasted, true)] {
            views.append(Card().makeView(example.card, title: title, copied: copied, width: Card.width, maxTextHeight: 300))
        }
        let width = views.map(\.frame.width).max() ?? 0
        let desk = NSView(frame: NSRect(x: 0, y: 0, width: width + 40, height: views.reduce(20) { $0 + $1.frame.height + 4 }))
        desk.wantsLayer = true
        desk.layer?.backgroundColor = NSColor(white: 0.35, alpha: 1).cgColor
        var y = desk.frame.height - 10
        for v in views {
            y -= v.frame.height + 4
            v.frame.origin = NSPoint(x: ((desk.frame.width - v.frame.width) / 2).rounded(), y: y)
            desk.addSubview(v)
        }
        return Scene(content: .appKit(desk))
    }

    // MARK: - made-up examples

    /// Fresh settings in memory for each scene: a snapshot never reads or writes the user's own, and leaves no file.
    private static func samplePrefs() -> Prefs {
        Prefs.useScratch()
        let p = Prefs.shared
        p.languages = languages
        p.dictionary = ["Kol", "SwiftUI", "Figma"]
        return p
    }

    private static var languages: [String] { Loc.isRTL ? ["he", "en"] : ["en", "fr"] }

    private struct Examples {
        let snippet: Snippets.Item
        let history: [(text: String, hoursAgo: Double)]
        let firstTry: String
        let card: String
    }

    private static var example: Examples {
        Loc.isRTL
            ? Examples(snippet: Snippets.Item(phrase: "החתימה שלי", text: "בברכה,\nישראל ישראלי"),
                       history: [("אני מגיע בעוד רבע שעה, תתחילו בלעדיי", 0.3), ("תשלח לי את הדוח של אתמול כשתוכל, תודה", 1.1),
                                 ("בוא נקבע לשבוע הבא, יום שלישי בעשר, ואם זה לא מסתדר לך תגיד ונמצא זמן אחר", 2.5),
                                 ("Send me the deck, thanks!", 26), ("src/main/Dictation.swift", 50)],
                       firstTry: "שלום, זה ניסיון ראשון.",
                       card: "היי, רק רציתי לעדכן שהפגישה של מחר זזה לעשר וחצי. תביא בבקשה את המצגת, ואם יש שאלות תתקשר.")
            : Examples(snippet: Snippets.Item(phrase: "my signature", text: "Best,\nDana Levi"),
                       history: [("I'll be there in fifteen minutes, start without me", 0.3),
                                 ("Send me yesterday's report when you can, thanks", 1.1),
                                 ("Let's set it for next week, Tuesday at ten, and if that doesn't work just tell me and we'll find another time", 2.5),
                                 ("Moved the launch to Thursday", 26), ("src/main/Dictation.swift", 50)],
                       firstTry: "Hello, this is my first try.",
                       card: "Hi, just a quick update: tomorrow's meeting moved to half past ten. Please bring the deck, and call me if anything comes up.")
    }
}

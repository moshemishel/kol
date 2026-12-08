import SwiftUI


/// Kol's window (a click on the menu bar icon): three pages under a bar of tiles — הגדרות (every setting, in a
/// System-Settings-style form, right to left), מקשים והוראות (KeysView), היסטוריה (HistoryView).
/// There is no menu: a warning (permission, key, unsent recording, error) is a bar at the top of every page.
/// The OpenAI key is checked with OpenAI before it is saved, saved only in the Keychain, and never shown again.
final class SettingsModel: ObservableObject {
    enum KeyState { case saved, missing }
    /// What the menu's first line used to say: the one thing to fix now, and its button.
    struct Attention {
        let text: String, button: String
        var detail: String? = nil
        var dismiss: (() -> Void)? = nil
        let act: () -> Void
    }
    struct Note { let text: String; let ok: Bool }

    weak var controller: Controller?
    @Published var keyState: KeyState
    @Published var editing: Bool
    @Published var draft = ""
    @Published var checking = false
    @Published var note: Note?
    @Published var snippets: [Snippets.Item] = [] { didSet { if persist { Snippets.all = snippets } } }
    var persist = true   // the snapshot shows examples without saving them
    @Published var page: SettingsPage = .settings {
        didSet {
            onPage?(page)
            if persist { SettingsPage.last = page }
            if page == .history, let h = controller?.history { h.prune(); history = h.entries }   // what was said since it opened
        }
    }
    @Published var history: [History.Entry] = []
    @Published var attention: Attention?
    var onPage: ((SettingsPage) -> Void)?
    var onKeySaved: (() -> Void)?

    init(controller: Controller? = nil, keyState: KeyState? = nil) {
        self.controller = controller
        let s = keyState ?? (Keychain.apiKey() != nil ? .saved : .missing)
        self.keyState = s
        editing = s == .missing
        snippets = Snippets.all
    }

    func refresh() {
        keyState = Keychain.apiKey() != nil ? .saved : .missing
        if keyState == .missing { editing = true }
        snippets = Snippets.all
        if let h = controller?.history { h.prune(); history = h.entries }
        refreshAttention()
        objectWillChange.send()
    }

    /// Only the warning bar and the history: safe while a snippet is being typed.
    func refreshAttention() {
        attention = controller?.attention()
        if page == .history, let h = controller?.history { history = h.entries }
    }

    func clearHistory() {
        guard let c = controller else { return }
        c.history.clear()
        history = []
        c.showInfo("ההיסטוריה נמחקה", owner: nil, secs: 2)
    }

    func addSnippet() { snippets.append(Snippets.Item(phrase: "", text: "")) }
    func removeSnippet(_ id: UUID) { snippets.removeAll { $0.id == id } }

    /// The window closed: rows left completely empty go.
    func dropEmptySnippets() {
        let blank = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if snippets.contains(where: { blank($0.phrase) && blank($0.text) }) {
            snippets.removeAll { blank($0.phrase) && blank($0.text) }
        }
    }

    /// A switch bound straight to a setting; the form redraws after each change.
    func binding(_ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: get, set: { [weak self] v in set(v); self?.objectWillChange.send() })
    }

    // MARK: - the key

    func startEditing() { editing = true; note = nil }
    func cancelEditing() { editing = false; draft = ""; note = nil }
    func closeEditing() { if keyState == .saved { cancelEditing() } else { draft = "" } }

    func saveKey() {
        let k = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Keychain.isWellFormed(k) else {
            note = Note(text: "זה לא נראה כמו מפתח של OpenAI. מפתח מתחיל ב־\u{2066}sk-\u{2069}", ok: false)
            return
        }
        checking = true
        note = nil
        OpenAI.checkKey(k) { [weak self] err in
            guard let self else { return }
            self.checking = false
            if let err {
                klog("api key check failed: \(err.detail.prefix { $0 != ":" })")   // status only, never the key
                self.note = Note(text: err.short, ok: false)
                return
            }
            guard Keychain.save(k) else {
                klog("api key: saving to the Keychain failed")
                self.note = Note(text: "לא הצלחתי לשמור ב־Keychain", ok: false)
                return
            }
            klog("api key saved")
            self.draft = ""
            self.editing = false
            self.keyState = .saved
            self.note = Note(text: "המפתח נבדק ונשמר", ok: true)
            self.onKeySaved?()
        }
    }
}

/// The window's three pages. "פתיחת Kol…" opens the one you looked at last.
enum SettingsPage: String, CaseIterable {
    case settings, keys, history
    var title: String {
        switch self { case .settings: "הגדרות"; case .keys: "מקשים והוראות"; case .history: "היסטוריה" }
    }
    var icon: String {
        switch self { case .settings: "gearshape"; case .keys: "keyboard"; case .history: "clock" }
    }
    static var last: SettingsPage {
        get { UserDefaults.standard.string(forKey: "windowPage").flatMap(SettingsPage.init) ?? .settings }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "windowPage") }
    }
}

/// The window: a bar of tiles, one per page (like System Settings' toolbar), and the page under it.
struct SettingsRoot: View {
    @ObservedObject var model: SettingsModel
    var height: CGFloat = 640

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SettingsPage.allCases, id: \.self) { pageButton($0) }
            }
            .padding(.vertical, 6)
            Divider()
            if let a = model.attention { AttentionBar(a: a) }
            switch model.page {
            case .settings: SettingsView(model: model, height: height)
            case .keys: KeysView()
            case .history: HistoryView(model: model, height: height)
            }
        }
        .frame(width: 480)
        .tint(Brand.accent)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private struct AttentionBar: View {
        let a: SettingsModel.Attention
        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(a.text).lineLimit(2).help(a.detail ?? "")
                Spacer()
                Button(a.button, action: a.act).controlSize(.small)
                if let d = a.dismiss {
                    Button(action: d) { Image(systemName: "xmark") }.buttonStyle(.borderless).help("הסתרה")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func pageButton(_ p: SettingsPage) -> some View {
        let on = model.page == p
        return Button { model.page = p } label: {
            VStack(spacing: 2) {
                Image(systemName: p.icon).font(.system(size: 17)).foregroundStyle(on ? Brand.accent : .secondary)
                Text(p.title).font(.system(size: 11))
            }
            .foregroundStyle(on ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor))
            .frame(minWidth: 84, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color(nsColor: .labelColor).opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var height: CGFloat = 640   // the snapshot renders the whole form

    var body: some View {
        Form {
            keySection

            Section("הכתבה") {
                setting("שורה חדשה וסימנים בפקודה קולית", "„שורה חדשה” יורד שורה · „מקף” \u{2066}-\u{2069} · „קו תחתון” \u{2066}_\u{2069} · „סלש” \u{2066}/\u{2069}",
                        model.binding({ Config.cleanupEnabled }, { Config.cleanupEnabled = $0 }))
                setting("בלי נקודה בסוף הודעות צ׳אט", "ב־WhatsApp, Telegram, Messages, Slack ודומיהן",
                        model.binding({ Config.noChatPeriod }, { Config.noChatPeriod = $0 }))
                setting("צליל כשאפשר לדבר", "צליל קצר ברגע שהמיקרופון באמת מקליט",
                        model.binding({ Config.readySound }, { Config.readySound = $0 }))
            }

            snippetSection

            Section {
                Picker("הודעה קולית שנשמרת בהורדות", selection: Binding(
                    get: { Config.downloads },
                    set: { [weak model] v in
                        Config.downloads = v
                        model?.controller?.applyDownloads()
                        model?.objectWillChange.send()
                    })) {
                    Text("לא לתמלל").tag(Config.Downloads.off)
                    Text("לתמלל").tag(Config.Downloads.transcribe)
                    Text("לתמלל ולהעביר לפח").tag(Config.Downloads.trash)
                }
            } header: {
                Text("הודעות קוליות")
            } footer: {
                Text("הודעה קולית ששומרים מאפליקציית צ׳אט לתיקיית ההורדות מתומללת לבד, אם היא עד 5 דקות. כל קובץ שמע אחר שמגיע לשם: לחיצה קצרה על ⌥ ימני מתמללת אותו. הטקסט לא נכנס להיסטוריה.")
                    .foregroundStyle(.secondary)
            }

            Section("מיקרופון ושמע") {
                setting("הנמכת שמע בזמן הכתבה", "מוזיקה וסרטונים יורדים ל־30% וחוזרים בסיום",
                        model.binding({ Config.duckEnabled }, { Config.duckEnabled = $0 }))
            }

            Section("כללי") {
                setting("שמירת היסטוריה לשבוע", "עד 100 הכתבות אחרונות, רק במחשב הזה",
                        model.binding({ History.enabled }, { History.enabled = $0 }))
                setting("הפעלה עם הדלקת המחשב", nil,
                        model.binding({ model.controller?.launchAtLogin ?? false }, { [weak c = model.controller] on in
                            if let c, on != c.launchAtLogin { c.toggleLaunchAtLogin() }
                        }))
                HStack {
                    Text("מיקום הכדור")
                    Spacer()
                    if model.controller?.pill.hasCustomPosition == true {
                        Button("החזרה למקום הרגיל") {
                            model.controller?.pill.resetPosition()
                            model.objectWillChange.send()
                        }
                    }
                    Button("הזזה…") { model.controller?.pill.beginPlacement() }
                }
                HStack {
                    Text("יציאה מ־\u{2066}Kol\u{2069}")
                    Spacer()
                    Button("יציאה") { NSApp.terminate(nil) }
                }
            }

            diagnostics
        }
        .formStyle(.grouped)
        .frame(width: 480, height: height)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func setting(_ title: String, _ caption: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    /// Moved here from the menu (2026-12-08): how long the last dictation took, how long the mic took to open, the log.
    @ViewBuilder private var diagnostics: some View {
        let s = model.controller?.stats
        Section {
            LabeledContent("עיבוד אחרון", value: s?.latency.map { "\u{2066}\(String(format: "%.1f", $0))\u{2069} שניות" } ?? "עוד לא היו הכתבות")
            if let ms = s?.mic?.readyMs {
                LabeledContent("פתיחת המיקרופון", value: "\u{2066}\(String(format: "%.2f", Double(ms) / 1000))\u{2069} שניות")
            }
            HStack {
                Text("הלוג")
                Spacer()
                Button("פתיחה") { NSWorkspace.shared.open(Log.url) }
            }
        } header: {
            Text("אבחון")
        } footer: {
            Text("בלוג יש זמנים ושגיאות, אף פעם לא מה שאמרת.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var snippetSection: some View {
        Section {
            ForEach($model.snippets) { $item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("כשאומרים", text: $item.phrase, prompt: Text("למשל: החתימה שלי"))
                        Button { model.removeSnippet(item.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("מחיקת הקיצור")
                    }
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $item.text)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .scrollIndicators(.never)
                            .frame(height: 52)
                        if item.text.isEmpty {
                            Text("הטקסט שיודבק").foregroundStyle(.tertiary).padding(.horizontal, 5).allowsHitTesting(false)
                        }
                    }
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }
                .padding(.vertical, 2)
            }
            Button("הוספת קיצור") { model.addSnippet() }
        } header: {
            Text("קיצורים קוליים")
        } footer: {
            Text("אומרים רק את הביטוי, בלי מילים נוספות, ומודבק הטקסט ששמרת כאן. הטקסט נשמר רק במחשב הזה ולא נשלח ל־OpenAI.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var keySection: some View {
        Section {
            if model.editing {
                SecureField("מפתח חדש", text: $model.draft, prompt: Text("\u{2066}sk-…\u{2069}"))
                    .onSubmit { model.saveKey() }
                    .disabled(model.checking)
                HStack(spacing: 10) {
                    Button("בדיקה ושמירה") { model.saveKey() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.draft.isEmpty || model.checking)
                    if model.keyState == .saved {
                        Button("ביטול") { model.cancelEditing() }
                            .keyboardShortcut(.cancelAction)
                    }
                    if model.checking { ProgressView().controlSize(.small) }
                    Spacer()
                    Link("איפה משיגים מפתח?", destination: URL(string: "https://platform.openai.com/api-keys")!)
                }
            } else {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("מפתח שמור")
                    Spacer()
                    Button("החלפה") { model.startEditing() }
                }
            }
            if let n = model.note {
                Text(n.text)
                    .font(.callout)
                    .foregroundStyle(n.ok ? Color.green : Color.orange)
            }
        } header: {
            Text("מפתח OpenAI")
        } footer: {
            Text("נשמר ב־Keychain של המחשב ונשלח רק ל־OpenAI. התמלול מחויב בחשבון OpenAI שלך.")
                .foregroundStyle(.secondary)
        }
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private var window: NSWindow?

    init(controller: Controller) {
        model = SettingsModel(controller: controller)
        super.init()
        model.onPage = { [weak self] p in self?.window?.title = p.title }
    }

    /// page nil: the page you looked at last.
    func show(page: SettingsPage? = nil) {
        let page = page ?? SettingsPage.last
        model.refresh()
        model.page = page
        model.refreshAttention()
        if window == nil {
            let host = NSHostingController(rootView: SettingsRoot(model: model))
            host.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: host)
            w.title = page.title
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)               // a menu bar app must come forward first
        window?.makeKeyAndOrderFront(nil)
    }

    var isFront: Bool { window?.isVisible == true && NSApp.isActive && window?.isKeyWindow == true }
    var isOpen: Bool { window?.isVisible == true }
    func close() { window?.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        model.closeEditing()
        model.dropEmptySnippets()
        DispatchQueue.main.async { NSApp.hide(nil) }           // give the focus back to the app you were in
    }

    /// Developer check: renders the form to a PNG without showing anything on screen.
    ///   Kol --selftest snapshot <out.png> [saved|missing|error|full|keys|history]
    static func snapshot(to path: String, state: String) -> Bool {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let m = SettingsModel(keyState: state == "missing" || state == "error" ? .missing : .saved)
        m.persist = false
        if state == "full" {   // the whole form, with two example snippets
            m.snippets = [Snippets.Item(phrase: "החתימה שלי", text: "בברכה,\nישראל ישראלי"),
                          Snippets.Item(phrase: "", text: "")]
        }
        if state == "error" {
            m.draft = "sk-not-a-real-key"
            m.note = SettingsModel.Note(text: "מפתח ה-API לא תקין", ok: false)
            m.attention = .init(text: "ההקלטה האחרונה לא נשלחה", button: "שליחה חוזרת", dismiss: {}) {}
        }
        if state == "keys" { m.page = .keys }
        if state == "history" {   // made-up examples, never the real history
            m.page = .history
            let now = Date()
            m.history = [("אני מגיע בעוד רבע שעה, תתחילו בלעדיי", 0.3), ("תשלח לי את הדוח של אתמול כשתוכל, תודה", 1.1),
                         ("בוא נקבע לשבוע הבא, יום שלישי בעשר, ואם זה לא מסתדר לך תגיד ונמצא זמן אחר", 2.5),
                         ("Send me the deck, thanks!", 26), ("src/main/Dictation.swift", 50)]
                .map { History.Entry(at: now.addingTimeInterval(-$0.1 * 3600), text: $0.0) }
        }
        let host = NSHostingView(rootView: SettingsRoot(model: m, height: state == "full" ? 1500 : 640))
        host.frame.size = host.fittingSize
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .aqua)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}

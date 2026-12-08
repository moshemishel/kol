import SwiftUI
import AVFoundation

/// First run: four things to set up, in a list (microphone, Accessibility, voice messages, the OpenAI key),
/// then the "hello" screen (Vendor/HelloShalom, from its own project), a first dictation into this window, and a done screen.
/// Shown at launch until the four are done; `Kol --setup` shows it again.
final class SetupModel: ObservableObject {
    enum Phase { case list, trying, done }
    enum Item: CaseIterable { case mic, ax, dl, key }

    weak var controller: Controller?
    let key: SettingsModel               // the key field and its check, shared with the settings window
    @Published var phase = Phase.list
    @Published var open: Item? = .mic
    @Published var mic = false
    @Published var ax = false
    @Published var dl = false
    @Published var keyOK = false
    @Published var micDenied = false
    @Published var waitingForAx = false
    @Published var tried = ""            // what the first dictation wrote
    @Published var login = true
    var live = true                      // false in the snapshot: nothing is read from the system
    var onAllDone: (() -> Void)?
    private var allDone = false
    private var poll: Timer?

    init(controller: Controller?, keyState: SettingsModel.KeyState? = nil) {
        self.controller = controller
        key = SettingsModel(controller: controller, keyState: keyState)
        key.persist = false
        key.onKeySaved = { [weak self] in self?.controller?.clearError(); self?.refresh() }
    }

    func ok(_ i: Item) -> Bool {
        switch i { case .mic: mic; case .ax: ax; case .dl: dl; case .key: keyOK }
    }
    var count: Int { Item.allCases.filter(ok).count }

    /// The window opened: read where things stand, and keep checking (the switches are flipped in System Settings).
    func start() {
        allDone = false
        refresh()
        open = Item.allCases.first { !ok($0) }
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stop() { poll?.invalidate(); poll = nil }

    func refresh() {
        guard live, phase == .list else { return }
        let was = Item.allCases.filter(ok)
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        ax = AXIsProcessTrusted()
        dl = Config.downloadsChosen
        keyOK = key.keyState == .saved
        if mic { controller?.micReady() }
        if ax { controller?.accessibilityReady() }
        if Item.allCases.filter(ok) != was { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.next() } }
    }

    /// After a step is done: the next open one, or (all four) the hello screen.
    private func next() {
        if let o = open, !ok(o) { return }
        open = Item.allCases.first { !ok($0) }
        guard open == nil, !allDone, phase == .list else { return }
        allDone = true
        stop()
        onAllDone?()
    }

    // MARK: - the steps

    func askMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    klog("setup: microphone \(ok ? "allowed" : "denied")")
                    self.micDenied = !ok
                    self.refresh()
                }
            }
        } else {
            micDenied = true
            MenuBar.openPrivacy("Privacy_Microphone")
        }
    }

    func openAx() {
        // asking once puts Kol in the list in System Settings, switched off; the user switches it on
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        MenuBar.openPrivacy("Privacy_Accessibility")
        waitingForAx = true
        klog("setup: waiting for the Accessibility switch")
    }

    func downloads(_ on: Bool) {
        Config.downloads = on ? .transcribe : .off
        klog("setup: voice messages \(on ? "on" : "off")")
        controller?.applyDownloads()   // on: macOS asks about the Downloads folder now
        refresh()
    }

    // MARK: - after the list

    func beginTrying() {
        phase = .trying
        tried = ""
        controller?.tryCatcher = { [weak self] text in
            guard let self else { return }
            self.tried = self.tried.isEmpty ? text : self.tried + " " + text
            klog("setup: the first dictation worked")
        }
    }

    func toDone() {
        controller?.tryCatcher = nil
        phase = .done
        login = true
    }

    func finish() {
        if let c = controller, login != c.launchAtLogin { c.toggleLaunchAtLogin() }
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.phase {
            case .list: list
            case .trying: trying
            case .done: done
            }
        }
        .padding(24)
        .frame(width: 470, alignment: .topLeading)
        .frame(minHeight: 560, alignment: .top)
        .tint(Brand.accent)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: - the list

    @ViewBuilder private var list: some View {
        icon(Image(systemName: "mic.fill"))
        Text("ברוכים הבאים ל־Kol").font(.title2.bold())
        Text("מחזיקים את ") + Text("⌥ הימני").bold() + Text(", מדברים ומשחררים, והטקסט מודבק איפה שהסמן. עברית ואנגלית, אפילו באותו משפט.")
        Text("ארבעה דברים להגדיר, בערך 3 דקות. הקול נשלח לתמלול רק ל־OpenAI, עם המפתח שלך.")
            .font(.callout).foregroundStyle(.secondary)
        VStack(spacing: 8) {
            row(.mic, 1, "מיקרופון", "מקליט רק כשמחזיקים את ⌥ הימני")
            row(.ax, 2, "הדבקה באפליקציות", "הרשאה אחת בהגדרות המערכת")
            row(.dl, 3, "הודעות קוליות", model.dl && Config.downloads == .off ? "כבוי. אפשר להפעיל בהגדרות" : "אפשר לדלג")
            row(.key, 4, "מפתח OpenAI", "משלמים רק על מה שמשתמשים")
        }
        .padding(.top, 4)
        Spacer(minLength: 0)
        Text("\(model.count) מתוך 4").font(.callout).foregroundStyle(.secondary)
    }

    private func row(_ i: SetupModel.Item, _ n: Int, _ title: String, _ sub: String) -> some View {
        let done = model.ok(i), isOpen = model.open == i && !done
        return VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.easeOut(duration: 0.2)) { model.open = isOpen ? nil : i } } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(done ? Color.green : Color.secondary.opacity(0.15))
                        if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                        else { Text("\(n)").font(.callout.weight(.semibold)) }
                    }
                    .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).fontWeight(.semibold)
                        Text(sub).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !done { Image(systemName: isOpen ? "chevron.down" : "chevron.left").foregroundStyle(.tertiary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(done)
            if isOpen { step(i).padding(.leading, 38) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.15)))
    }

    @ViewBuilder private func step(_ i: SetupModel.Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch i {
            case .mic:
                Text("\u{2066}Kol\u{2069} מקליט רק בזמן שמחזיקים את ") + Text("⌥ הימני").bold() + Text(". בין הכתבות המיקרופון סגור.")
                if model.micDenied {
                    Text("הגישה נחסמה. בהגדרות המערכת מדליקים את Kol ברשימה, והרשימה כאן ממשיכה לבד.")
                        .font(.callout).foregroundStyle(.orange)
                }
                Button(model.micDenied ? "פתיחת הגדרות המערכת" : "אישור גישה למיקרופון") { model.askMic() }
                    .buttonStyle(.borderedProminent)
            case .ax:
                Text("כדי להדביק את הטקסט באפליקציה שבה אתה כותב, Kol צריך הרשאה שנקראת „נגישות”.")
                Text("\u{2066}macOS\u{2069} לא שואל עליה בחלון. מדליקים מתג אחד בהגדרות המערכת, והרשימה ממשיכה לבד.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("פתיחת הגדרות המערכת") { model.openAx() }.buttonStyle(.borderedProminent)
                    if model.waitingForAx {
                        ProgressView().controlSize(.small)
                        Text("מחכה למתג של Kol").font(.callout).foregroundStyle(.secondary)
                    }
                }
            case .dl:
                Text("הודעה קולית ששומרים מוואטסאפ או מטלגרם לתיקיית ההורדות מתומללת לבד, והטקסט מופיע בכרטיס.")
                Text("\u{2066}Kol\u{2069} פותח בתיקייה רק קובצי שמע חדשים.").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("הפעלה") { model.downloads(true) }.buttonStyle(.borderedProminent)
                    Button("לא עכשיו") { model.downloads(false) }
                }
            case .key:
                KeyStep(model: model.key)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - after the list

    @ViewBuilder private var trying: some View {
        icon(Image(systemName: "checkmark"))
        Text("ניסיון ראשון").font(.title2.bold())
        Text("להחזיק את ") + Text("⌥ הימני").bold() + Text(", לומר „שלום, זה ניסיון ראשון”, ולשחרר.")
        Text(model.tried.isEmpty ? "הטקסט יופיע כאן" : model.tried)
            .foregroundStyle(model.tried.isEmpty ? .tertiary : .primary)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            .textSelection(.enabled)
        if !model.tried.isEmpty {
            Label("עובד.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
        Spacer(minLength: 0)
        HStack {
            Spacer()
            if model.tried.isEmpty { Button("דילוג") { model.toDone() }.buttonStyle(.link) }
            Button("המשך") { model.toDone() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.tried.isEmpty)
        }
    }

    @ViewBuilder private var done: some View {
        icon(Image(systemName: "checkmark"))
        Text("\u{2066}Kol\u{2069} מוכן").font(.title2.bold())
        Text("\u{2066}Kol\u{2069} יושב בשורת התפריטים למעלה, ליד השעון. שם ההיסטוריה וההגדרות.")
        VStack(alignment: .leading, spacing: 8) {
            tip(1, Text("מחזיקים את ") + Text("⌥ הימני").bold() + Text(" ומדברים."))
            tip(2, Text("„\(Wake.name), …” בתחילת המשפט: הוראה, למשל „\(Wake.name), תתרגם לאנגלית”."))
            tip(3, Text("לחיצה כפולה על ") + Text("⌥ הימני").bold() + Text(": מדברים בלי להחזיק, ולחיצה נוספת מסיימת."))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        Toggle("פתיחה עם הדלקת המחשב", isOn: $model.login).toggleStyle(.checkbox)
        Spacer(minLength: 0)
        HStack {
            Spacer()
            Button("סיום") { model.finish(); close() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func tip(_ n: Int, _ t: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").foregroundStyle(.secondary)
            t.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ i: Image) -> some View {
        i.font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.black.opacity(0.85))
            .frame(width: 48, height: 48)
            .background(RoundedRectangle(cornerRadius: 12).fill(Brand.tile))
    }
}

/// The key, step 4: where to get one, and the field. The check and the saving are SettingsModel's.
private struct KeyStep: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Text("התמלול רץ על החשבון שלך ב־OpenAI. לפי המחירון שלהם, שעת תמלול עולה 27 סנט. משלמים רק על מה שמשתמשים.")
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("1. להיכנס לדף המפתחות של OpenAI.")
                Link("פתיחת הדף", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
            HStack(spacing: 6) {
                Text("2. להוסיף אשראי בחשבון.")
                Link("פתיחת דף החיוב", destination: URL(string: "https://platform.openai.com/settings/organization/billing/overview")!)
            }
            Text("בלי זה המפתח לא עובד.").font(.caption).foregroundStyle(.secondary).padding(.leading, 14)
            Text("3. ליצור מפתח חדש ולהדביק אותו כאן:")
        }
        HStack(spacing: 8) {
            SecureField("מפתח", text: $model.draft, prompt: Text("\u{2066}sk-…\u{2069}"))
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.saveKey() }
                .disabled(model.checking)
            Button(model.checking ? "בודק…" : "בדיקה ושמירה") { model.saveKey() }
                .buttonStyle(.borderedProminent)
                .disabled(model.draft.isEmpty || model.checking)
        }
        if let n = model.note, !n.ok {
            Text(n.text).font(.callout).foregroundStyle(.orange)
        }
    }
}

final class SetupWindow: NSObject, NSWindowDelegate {
    let model: SetupModel
    private var window: NSWindow?

    init(controller: Controller) {
        model = SetupModel(controller: controller)
        super.init()
        model.onAllDone = { [weak self] in self?.allDone() }
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SetupView(model: model, close: { [weak self] in self?.window?.close() }))
            host.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: host)
            w.title = "הגדרת Kol"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        if model.phase == .list { model.start() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        klog("setup: shown")
    }

    /// The four are done: Kol is set up. The hello screen, then the first dictation in this window.
    private func allDone() {
        UserDefaults.standard.set(true, forKey: Controller.setupDoneKey)
        klog("setup: done")
        window?.orderOut(nil)
        klog("setup: hello")
        HelloWindow.play(Self.hello) { [weak self] in
            guard let self else { return }
            self.model.beginTrying()
            NSApp.activate(ignoringOtherApps: true)
            self.window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        model.controller?.tryCatcher = nil
        model.key.closeEditing()
        if model.phase != .list {   // finished, or closed after the list: the normal first message
            model.phase = .list
            model.controller?.showInfo("מוכן · ⌥ ימני להכתבה", owner: nil, secs: 2.5)
        }
        DispatchQueue.main.async { NSApp.hide(nil) }
    }

    static let hello = HelloStyle(caption: "\u{2066}Kol\u{2069} מוכן. בוא ננסה הכתבה אחת.", button: "לניסיון")

    /// Developer check: one screen of the wizard as a PNG.
    ///   Kol --selftest setup <out.png> [list|mic-denied|ax|dl|key|key-error|try|tried|done|hello]
    static func snapshot(to path: String, state: String) -> Bool {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let view: AnyView
        var size = CGSize(width: 470, height: 560)
        if state == "hello" {
            view = AnyView(HelloView(style: hello, fixed: 60))
            size = CGSize(width: 1280, height: 800)
        } else {
            let m = SetupModel(controller: nil, keyState: .missing)
            m.live = false
            switch state {
            case "mic-denied": m.micDenied = true
            case "ax": m.mic = true; m.open = .ax; m.waitingForAx = true
            case "dl": m.mic = true; m.ax = true; m.open = .dl
            case "key", "key-error":
                m.mic = true; m.ax = true; m.dl = true; m.open = .key
                if state == "key-error" {
                    m.key.draft = "sk-not-a-real-key"
                    m.key.note = SettingsModel.Note(text: "מפתח ה-API לא תקין", ok: false)
                }
            case "try": m.phase = .trying
            case "tried": m.phase = .trying; m.tried = "שלום, זה ניסיון ראשון."
            case "done": m.phase = .done
            default: break
            }
            view = AnyView(SetupView(model: m))
        }
        let host = NSHostingView(rootView: view.frame(width: size.width).frame(minHeight: size.height))
        host.frame.size = state == "hello" ? size : host.fittingSize
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .aqua)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}

extension Controller {
    static let setupDoneKey = "setupDone"

    /// The wizard is needed until its four steps are done. A Mac that was set up before the wizard existed
    /// (the owner's: a key, the mic and Accessibility already there) is marked done once, and keeps its words.
    static func needsSetup(forced: Bool) -> Bool {
        let d = UserDefaults.standard
        if d.object(forKey: setupDoneKey) == nil, Keychain.apiKey() != nil, AXIsProcessTrusted(),
           AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            d.set(true, forKey: setupDoneKey)
            if d.object(forKey: Config.keywordsKey) == nil { d.set(Config.wordsBeforeSetup, forKey: Config.keywordsKey) }
            klog("setup: this Mac was set up before the wizard")
        }
        return forced || !d.bool(forKey: setupDoneKey)
    }

    /// The key is missing: the wizard if Kol was never set up, else the settings.
    func openKeyPlace() {
        if UserDefaults.standard.bool(forKey: Self.setupDoneKey) { openSettings() } else { setup.show() }
    }

    func micReady() { if recorder == nil { recorder = Recorder() } }

    func accessibilityReady() { if !tapOn { startTap(quiet: true) } }
}

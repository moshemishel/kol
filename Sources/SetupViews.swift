import SwiftUI

/// The wizard's screens: the list of steps (with the UI language switch on top), the first try, and done.
struct SetupView: View {
    static let size = CGSize(width: 470, height: 600)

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
        .frame(width: SetupView.size.width, alignment: .topLeading)
        .frame(minHeight: SetupView.size.height, alignment: .top)
        .kolWindow()
    }

    // MARK: - the list

    @ViewBuilder private var list: some View {
        HStack(alignment: .top) {
            icon("mic.fill")
            Spacer()
            UILanguageSwitch().labelsHidden()
        }
        Text(tr("Welcome to Kol", "ברוכים הבאים ל־\(ltr("Kol"))")).font(.title2.bold())
        Text(Brand.styled(tr("Hold **\(KeyName.rightOption)**, speak and release, and the text is pasted where the cursor is. In your languages, even several in one sentence.",
                             "מחזיקים את **\(KeyName.rightOption)**, מדברים ומשחררים, והטקסט מודבק איפה שהסמן. בשפות שנבחרו, גם כמה באותו משפט.")))
        Text(tr("Five things to set up, about 3 minutes. Your voice goes only to OpenAI for transcription, with your own key.",
                "חמישה דברים להגדיר, בערך 3 דקות. הקול נשלח לתמלול רק ל־OpenAI, עם מפתח אישי."))
            .font(.callout).foregroundStyle(.secondary)
        VStack(spacing: 8) {
            ForEach(Array(SetupModel.Step.allCases.enumerated()), id: \.offset) { i, step in row(step, i + 1) }
        }
        .padding(.top, 4)
        Spacer(minLength: 0)
        Text(tr("\(Loc.number(model.doneCount)) of \(Loc.number(SetupModel.Step.allCases.count))",
                "\(Loc.number(model.doneCount)) מתוך \(Loc.number(SetupModel.Step.allCases.count))"))
            .font(.callout).foregroundStyle(.secondary)
    }

    private func title(_ s: SetupModel.Step) -> String {
        switch s {
        case .mic: tr("Microphone", "מיקרופון")
        case .accessibility: tr("Paste into apps", "הדבקה באפליקציות")
        case .languages: tr("Your languages", "שפות הדיבור")
        case .voiceMessages: tr("Voice messages", "הודעות קוליות")
        case .key: tr("OpenAI key", "מפתח \(ltr("OpenAI"))")
        }
    }

    private func subtitle(_ s: SetupModel.Step) -> String {
        switch s {
        case .mic: tr("Records only while you hold \(KeyName.rightOption)", "מקליט רק כשמחזיקים את \(KeyName.rightOption)")
        case .accessibility: tr("One permission in System Settings", "הרשאה אחת בהגדרות המערכת")
        case .languages: model.languages.map(Languages.name).formatted(.list(type: .and).locale(Loc.locale))
        case .voiceMessages:
            switch model.voiceMessagesChoice {
            case nil: tr("Optional", "אפשר לדלג")
            case .off: tr("Off. You can turn it on in Settings", "כבוי. אפשר להפעיל בהגדרות")
            default: tr("On", "פועל")
            }
        case .key: tr("You pay only for what you use", "משלמים רק על מה שמשתמשים")
        }
    }

    private func row(_ step: SetupModel.Step, _ n: Int) -> some View {
        let done = model.isDone(step), isOpen = model.open == step && !done
        return VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.easeOut(duration: 0.2)) { model.open = isOpen ? nil : step } } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(done ? Color.green : Color.secondary.opacity(0.15))
                        if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                        else { Text(Loc.number(n)).font(.callout.weight(.semibold)) }
                    }
                    .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(step)).fontWeight(.semibold)
                        Text(subtitle(step)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if !done { Image(systemName: isOpen ? "chevron.down" : "chevron.forward").foregroundStyle(.tertiary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(done)
            if isOpen { content(of: step).padding(.leading, 38) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.15)))
    }

    @ViewBuilder private func content(of step: SetupModel.Step) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch step {
            case .mic:
                Text(Brand.styled(tr("Kol records only while you hold **\(KeyName.rightOption)**. Between dictations the mic is off.",
                                     "\(ltr("Kol")) מקליט רק בזמן שמחזיקים את **\(KeyName.rightOption)**. בין הכתבות המיקרופון סגור.")))
                if model.micDenied {
                    Text(tr("Access was blocked. Turn Kol on in System Settings; the next step opens once it's on.",
                            "הגישה נחסמה. בהגדרות המערכת מדליקים את \(ltr("Kol")) ברשימה, והשלב הבא נפתח מעצמו."))
                        .font(.callout).foregroundStyle(Brand.warningText)
                }
                Button(model.micDenied ? tr("Open System Settings", "פתיחת הגדרות המערכת")
                                       : tr("Allow the microphone", "אישור גישה למיקרופון")) { model.askMic() }
                    .buttonStyle(.borderedProminent)
            case .accessibility:
                Text(tr("To paste the text into the app you're writing in, Kol needs a permission called “Accessibility”.",
                        "כדי להדביק את הטקסט באפליקציה שבה כותבים, \(ltr("Kol")) צריך הרשאה שנקראת „נגישות”."))
                Text(tr("macOS doesn't ask about it in a window. Turn on one switch in System Settings; the next step opens once it's on.",
                        "\(ltr("macOS")) לא שואל עליה בחלון. מדליקים מתג אחד בהגדרות המערכת, והשלב הבא נפתח מעצמו."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(tr("Open System Settings", "פתיחת הגדרות המערכת")) { model.openAccessibility() }
                        .buttonStyle(.borderedProminent)
                    if model.waitingForAccessibility {
                        ProgressView().controlSize(.small)
                        Text(tr("Waiting for Kol's switch", "מחכה למתג של \(ltr("Kol"))")).font(.callout).foregroundStyle(.secondary)
                    }
                }
            case .languages:
                Text(tr("Transcription expects the languages you speak. Mixing them in one sentence is fine. Usually this list is already right.",
                        "התמלול מצפה לשפות שמדברים. אפשר לערבב אותן באותו משפט. בדרך כלל הרשימה כבר נכונה."))
                LanguagesEditor(languages: $model.languages)
                Button(tr("Continue", "המשך")) { model.confirmLanguages() }
                    .buttonStyle(.borderedProminent)
            case .voiceMessages:
                Text(tr("A voice message saved from WhatsApp or Telegram to the Downloads folder is transcribed automatically, and the text shows in a card.",
                        "הודעה קולית ששומרים מוואטסאפ או מטלגרם לתיקיית ההורדות מתומללת אוטומטית, והטקסט מופיע בכרטיס."))
                Text(tr("Kol opens only new audio files in that folder.", "\(ltr("Kol")) פותח בתיקייה רק קובצי שמע חדשים."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(tr("Turn on", "הפעלה")) { model.voiceMessages(true) }.buttonStyle(.borderedProminent)
                    Button(tr("Not now", "לא עכשיו")) { model.voiceMessages(false) }
                }
            case .key:
                KeyStep(key: model.key)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - after the list

    @ViewBuilder private var trying: some View {
        icon("checkmark")
        Text(tr("First try", "ניסיון ראשון")).font(.title2.bold())
        Text(Brand.styled(tr("Hold **\(KeyName.rightOption)**, say “Hello, this is my first try”, and release.",
                             "מחזיקים את **\(KeyName.rightOption)**, אומרים „שלום, זה ניסיון ראשון”, ומשחררים.")))
        Text(model.tried.isEmpty ? tr("The text will show here", "הטקסט יופיע כאן") : model.tried)
            .foregroundStyle(model.tried.isEmpty ? .tertiary : .primary)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            .textSelection(.enabled)
        if !model.tried.isEmpty {
            Label(tr("It works.", "עובד."), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
        Spacer(minLength: 0)
        HStack {
            Spacer()
            if model.tried.isEmpty { Button(tr("Skip", "דילוג")) { model.toDone() }.buttonStyle(.link) }
            Button(tr("Continue", "המשך")) { model.toDone() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.tried.isEmpty)
        }
    }

    @ViewBuilder private var done: some View {
        let name = Wake.name
        icon("checkmark")
        Text(tr("Kol is ready", "\(ltr("Kol")) מוכן")).font(.title2.bold())
        Text(tr("Kol lives in the menu bar, next to the clock. A click on its icon opens Kol's window: the settings, the keys and instructions, and the history.",
                "\(ltr("Kol")) נמצא בשורת התפריטים, ליד השעון. לחיצה על הסמל שלו פותחת את החלון של \(ltr("Kol")): ההגדרות, המקשים וההוראות, וההיסטוריה."))
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 0) {
            tip(tr("Dictate", "הכתבה"), keys: tr("Hold the right Option key", "מחזיקים את ה־Option הימני"),
                tr("Speak, release, and the text is pasted where the cursor is.", "מדברים, משחררים, והטקסט מודבק איפה שהסמן."))
            Divider()
            tip(tr("Hands-free", "בלי ידיים"), keys: tr("Press the right Option key twice", "לוחצים פעמיים על ה־Option הימני"),
                tr("Talk without holding the key. One more press finishes.", "מדברים בלי להחזיק את המקש. לחיצה נוספת מסיימת."))
            Divider()
            tip(name, keys: nil,
                tr("Say “**\(name)**” anywhere in a sentence to ask for something, like “\(name), make it polite”.",
                   "אומרים „**\(name)**” בכל מקום במשפט, ואחריו בקשה, למשל „\(name), תתרגם לאנגלית”."))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.15)))
        Text(tr("All the keys and instructions are in Kol's window, under Keys & Instructions.",
                "כל המקשים וההוראות נמצאים בחלון של \(ltr("Kol")), תחת מקשים והוראות."))
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Toggle(tr("Open at login", "פתיחה עם הדלקת המחשב"), isOn: $model.openAtLogin).toggleStyle(.checkbox)
        Spacer(minLength: 0)
        HStack {
            Spacer()
            Button(tr("Done", "סיום")) { model.finish(); close() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    /// One thing to know: its name and keys on one line, what it does under them (the Keys page's reading order).
    private func tip(_ title: String, keys: String?, _ markdown: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).fontWeight(.semibold)
                if let keys { KeyLine(keys) }
            }
            Text(Brand.styled(markdown)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)   // the whole width: a long tip wraps at the edge
        }
        .padding(.vertical, 10)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.black.opacity(0.85))
            .frame(width: 48, height: 48)
            .background(RoundedRectangle(cornerRadius: 12).fill(Brand.tile))
    }
}

/// The key step: where to get one, then the field (KeyField, the same as in the settings).
private struct KeyStep: View {
    @ObservedObject var key: KeyEntry

    var body: some View {
        let cents = Loc.number(Int((Tuning.sttDollarsPerMinute * 60 * 100).rounded()))
        Text(tr("Transcription runs on your own OpenAI account. At OpenAI's current prices, an hour of transcription costs \(cents) cents. You pay only for what you use.",
                "התמלול רץ על חשבון \(ltr("OpenAI")) אישי. לפי המחירון הנוכחי של \(ltr("OpenAI")), שעת תמלול עולה \(cents) סנט. משלמים רק על מה שמשתמשים."))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(tr("1. Open OpenAI's API keys page.", "1. נכנסים לדף המפתחות של \(ltr("OpenAI"))."))
                Link(tr("Open it", "פתיחת הדף"), destination: Links.apiKeys)
            }
            HStack(spacing: 6) {
                Text(tr("2. Add credit to the account.", "2. מוסיפים אשראי בחשבון."))
                Link(tr("Open billing", "פתיחת דף החיוב"), destination: Links.billing)
            }
            Text(tr("Without it the key doesn't work.", "בלי זה המפתח לא עובד.")).font(.caption).foregroundStyle(.secondary).padding(.leading, 14)
            Text(tr("3. Create a new key and paste it here:", "3. יוצרים מפתח חדש ומדביקים אותו כאן:"))
        }
        KeyField(key: key)
    }
}

/// The wizard's window. When the five steps are done: the hello screen, then the first try in this window.
@MainActor final class SetupWindow: NSObject, NSWindowDelegate {
    let model: SetupModel
    private var window: NSWindow?
    private var languageObserver: NSObjectProtocol?

    init(controls: Controls) {
        model = SetupModel(controls: controls, key: KeyEntry())
        super.init()
        model.onAllDone = { [weak self] in self?.allDone() }
        languageObserver = NotificationCenter.default.addObserver(forName: Loc.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.window?.title = SetupWindow.title }
        }
    }

    static var title: String { tr("Set up Kol", "הגדרת \(ltr("Kol"))") }

    /// The wizard is on screen: permissions granted now start Kol quietly (no "ready" message over it).
    var isShown: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SetupView(model: model, close: { [weak self] in self?.window?.close() }))
            host.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        window?.title = Self.title
        model.key.reload()
        if model.phase == .list { model.start() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        klog("setup: shown")
    }

    /// The five are done: Kol is set up. The hello screen, then the first dictation in this window.
    private func allDone() {
        model.setupFinished()
        window?.orderOut(nil)
        HelloWindow.play(Self.hello) { [weak self] in
            guard let self else { return }
            model.beginTrying()
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.closed()
        DispatchQueue.main.async { NSApp.hide(nil) }
    }

    /// The hello screen's words, in the UI's language (HelloShalom takes the direction from the style).
    static var hello: HelloStyle {
        HelloStyle(caption: tr("Kol is ready. Now one dictation, to try it.", "\(ltr("Kol")) מוכן. עכשיו הכתבה אחת, לניסיון."),
                   button: tr("Try it", "לניסיון"), rightToLeft: Loc.isRTL)
    }
}

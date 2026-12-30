import AppKit

// Everything Kol says to the user — the pill, the card's title, the window's warning bar — as typed cases.
// The rest of the app reports what happened; only this file words it, in the UI's language (English is the base,
// the Hebrew is the wording the owner approved). Words are chosen when shown, so a language switch counts at once.

/// A short message in the pill, gone by itself.
enum Notice: Equatable {
    case ready
    case cancelled
    case noSpeech
    case micWokeUp               // released before the mic was open: nothing was recorded
    case macNotReady             // released before the Mac's sound started arriving
    case tooShort
    case recordingTooLong        // over the upload limit
    case nothingPlayed           // listening: only digital silence came in
    case macTooQuiet
    case noTextField             // the result is on the clipboard, and the card is taken (CardTitle.mayCover)
    case copied                  // from the history page
    case resentCopied            // a resend from Kol's own window: copied, never pasted into Kol
    case lateResultCopied        // the answer came after the pill gave up: copied, never pasted late
    case historyCleared
    case recordingDeleted        // from the history page, when there were no texts
    case onlyAudioFiles
    case fileTooBig
    case needsNewerMacOS
    case offer(seconds: Double?) // a new audio file in Downloads: a tap of the right Option key takes it
    case wakeNoRequest           // the wake word alone
    case wakeSelectionTooLong
    case wakeFailed(onSelection: Bool)
    case wakeOff                 // the wake word, said with the text model switched off: it was only a word

    var text: String {
        let paste = tr("⌘V to paste", "\(ltr("⌘V")) להדבקה")
        let limit = ltr("25 MB")
        switch self {
        case .ready: return tr("Ready · right Option to dictate", "מוכן · \(KeyName.rightOptionShort) להכתבה")
        case .cancelled: return tr("Cancelled", "בוטל")
        case .noSpeech: return tr("No speech heard", "לא נשמע דיבור")
        case .micWokeUp: return tr("The mic wasn't ready yet · try again", "המיקרופון עוד לא היה מוכן · אפשר לנסות שוב")
        case .macNotReady: return tr("Listening hadn't started · try again", "ההקשבה עוד לא התחילה · אפשר לנסות שוב")
        case .tooShort: return tr("Too short · not sent", "קצר מדי · לא נשלח")
        case .recordingTooLong: return tr("Too long to send · \(limit) max", "ארוך מדי לשליחה · עד \(limit)")
        case .nothingPlayed: return tr("Nothing played on the Mac", "שום דבר לא התנגן במחשב")
        case .macTooQuiet: return tr("The Mac's sound was too quiet", "השמע מהמחשב היה שקט מדי")
        case .noTextField: return tr("No text field here · copied, \(paste)", "אין כאן שדה טקסט · הועתק, \(paste)")
        case .copied: return tr("Copied · \(paste)", "הועתק · \(paste)")
        case .resentCopied: return tr("Sent again · copied, \(paste)", "נשלח שוב · הועתק, \(paste)")
        case .lateResultCopied: return tr("The result came in · copied, \(paste)", "התוצאה הגיעה · הועתק, \(paste)")
        case .historyCleared: return tr("History cleared", "ההיסטוריה נמחקה")
        case .recordingDeleted: return tr("Recording deleted", "ההקלטה נמחקה")
        case .onlyAudioFiles: return tr("Only audio files can be transcribed", "אפשר לתמלל רק קובץ שמע")
        case .fileTooBig: return tr("The file is too big · \(limit) max", "הקובץ גדול מדי · עד \(limit)")
        case .needsNewerMacOS: return tr("Needs macOS 14.2 or later", "צריך \(ltr("macOS 14.2")) ומעלה")
        case .offer(let s):
            let length = s.map { " (\(Loc.clock($0)))" } ?? ""
            return tr("New recording\(length) · tap right Option to transcribe", "הקלטה חדשה\(length) · לחיצה על \(KeyName.rightOptionShort) לתמלול")
        case .wakeNoRequest:
            return tr("With \(Loc.quote(Wake.name)), say what to do too", "עם \(Loc.quote(Wake.name)) אומרים גם מה לעשות")
        case .wakeSelectionTooLong:
            let n = Loc.number(Tuning.commandMaxChars)
            return tr("The selected text is too long · \(n) characters max", "הטקסט המסומן ארוך מדי · עד \(n) תווים")
        case .wakeFailed(let onSelection):
            return onSelection
                ? tr("\(Wake.name) couldn't do that · the text is unchanged", "\(Wake.name) לא הצליח · הטקסט לא השתנה")
                : tr("\(Wake.name) couldn't do that · what you said is copied", "\(Wake.name) לא הצליח · מה שנאמר הועתק")
        case .wakeOff: return tr("\(Wake.name) is off in Settings · the text is as said", "\(Wake.name) כבוי בהגדרות · הטקסט כמו שנאמר")
        }
    }

    /// How long it stays.
    var seconds: Double {
        switch self {
        case .cancelled: 1
        case .noSpeech, .tooShort: 1.5
        case .copied, .historyCleared, .recordingDeleted: 2
        case .ready, .micWokeUp, .macNotReady, .onlyAudioFiles: 2.5
        case .recordingTooLong, .nothingPlayed, .macTooQuiet, .noTextField, .fileTooBig, .needsNewerMacOS, .resentCopied: 3
        case .wakeNoRequest, .wakeSelectionTooLong, .wakeFailed, .wakeOff: 3.5
        case .lateResultCopied: 4
        case .offer: Tuning.offerSeconds
        }
    }
}

/// Something went wrong: the pill turns orange for a while, and the window's warning bar keeps it (with its time)
/// until it is dismissed or something works again. The log gets `logName` and the detail.
enum Failure: Equatable {
    case micPermission, accessibility, noKey
    case micUnavailable, micNoResponse
    case recordingNotSaved       // writing the audio failed: the file is not the whole recording
    case keyboard
    case downloadsDenied
    case launchAtLogin
    case cantReadFile
    case cantPlay                // the last recording, on the history page
    case systemAudioDenied(openingSettings: Bool)
    case listenFailed
    case api(APIError.Kind, resend: Bool)
    case noAnswer(resend: Bool)

    var text: String {
        let resend = tr(" · resend from Kol's window", " · שליחה חוזרת בחלון של \(ltr("Kol"))")
        switch self {
        case .micPermission: return tr("No microphone permission", "אין הרשאת מיקרופון")
        case .accessibility: return tr("Accessibility permission missing", "חסרה הרשאת נגישות")
        case .noKey: return tr("OpenAI key missing", "חסר מפתח \(ltr("OpenAI"))")
        case .micUnavailable: return tr("The microphone isn't available", "המיקרופון לא זמין")
        case .micNoResponse: return tr("The microphone didn't respond", "המיקרופון לא הגיב")
        case .recordingNotSaved: return tr("The recording wasn't saved in full · not sent", "ההקלטה לא נשמרה במלואה · לא נשלחה")
        case .keyboard: return tr("Couldn't listen to the keyboard", "ההאזנה למקלדת נכשלה")
        case .downloadsDenied: return tr("No access to the Downloads folder", "אין גישה לתיקיית ההורדות")
        case .launchAtLogin: return tr("Couldn't change Open at login", "שינוי הפתיחה עם הדלקת המחשב נכשל")
        case .cantReadFile: return tr("Couldn't read the file", "לא ניתן לקרוא את הקובץ")
        case .cantPlay: return tr("Couldn't play the recording", "השמעת ההקלטה נכשלה")
        case .systemAudioDenied(let opening):
            return opening ? tr("No permission for the Mac's sound · opening Settings", "אין הרשאה לשמע של המחשב · נפתחות ההגדרות")
                           : tr("No permission for the Mac's sound", "אין הרשאה לשמע של המחשב")
        case .listenFailed: return tr("Couldn't listen to the Mac", "ההקשבה למחשב נכשלה")
        case .api(let kind, let r): return APIError.message(kind) + (r ? resend : "")
        case .noAnswer(let r): return tr("No answer", "לא התקבלה תשובה") + (r ? resend : "")
        }
    }

    /// For the log: an English name, whatever the UI's language (no wording, no `Loc`).
    var logName: String {
        switch self {
        case .systemAudioDenied: "systemAudioDenied"
        case .api(let kind, _): "api \(kind)"
        case .noAnswer: "noAnswer"
        default: "\(self)"
        }
    }
}

extension APIError {
    /// What the user reads (the pill, the key field).
    var message: String { APIError.message(kind) }

    static func message(_ kind: Kind) -> String {
        switch kind {
        case .offline: tr("No internet connection", "אין חיבור לרשת")
        case .timedOut: tr("No answer", "לא התקבלה תשובה")
        case .network: tr("Network error", "שגיאת רשת")
        case .server: tr("OpenAI is having trouble", "תקלה אצל \(ltr("OpenAI"))")
        case .badKey: tr("The API key isn't valid", "מפתח ה־\(ltr("API")) לא תקין")
        case .forbidden: tr("No access to the model", "אין הרשאה למודל")
        case .noModelAccess: tr("This key has no access to the transcription model", "למפתח הזה אין גישה למודל התמלול")
        case .noCredit: tr("No credit left in the OpenAI account", "אין יתרה בחשבון \(ltr("OpenAI"))")
        case .rateLimited: tr("Too many requests", "יותר מדי בקשות")
        case .tooLarge: tr("The recording is too long", "ההקלטה ארוכה מדי")
        case .rejected: tr("The request was rejected (400)", "הבקשה נדחתה \(ltr("(400)"))")
        case .unexpected: tr("Unexpected answer from OpenAI", "תשובה לא צפויה מ־\(ltr("OpenAI"))")
        case .http(let n): tr("OpenAI error (\(n))", "שגיאה מ־\(ltr("OpenAI")) \(ltr("(\(n))"))")
        }
    }
}

/// A recording on its way: the pill's coloured states.
enum Progress: Equatable {
    case opening        // the mic isn't open yet: don't talk
    case recording
    case handsFree
    case listening
    case transcribing
    case transcribingFile
    case wakeWorking
    case micChanged     // the input device changed mid-recording: what was recorded is sent
    case outputChanged  // the same, for the Mac's sound
    case timeLimit      // the take reached Tuning.maxTakeSeconds: what was recorded is sent

    /// What the pill says once a take is in: why it ended, if not by the user's key.
    static func transcribing(after ending: Session.Ending, mac: Bool) -> Progress {
        switch ending {
        case .asked: .transcribing
        case .deviceChanged: mac ? .outputChanged : .micChanged
        case .timeLimit: .timeLimit
        }
    }

    var kind: Pill.Kind {
        switch self {
        case .opening: .warming
        case .recording: .rec
        case .handsFree: .locked
        case .listening: .listen
        case .transcribing, .transcribingFile, .wakeWorking, .micChanged, .outputChanged, .timeLimit: .busy
        }
    }

    var text: String {
        let finish = tr("right Option to finish", "\(KeyName.rightOptionShort) לסיום")
        let transcribing = tr("transcribing…", "מתמלל…")
        switch self {
        case .opening: return tr("One moment…", "רגע…")
        case .recording: return tr("Recording", "מקליט")
        case .handsFree: return tr("Recording · \(finish)", "מקליט · \(finish)")
        case .listening: return tr("Listening to the Mac · \(finish)", "מקשיב למחשב · \(finish)")
        case .transcribing: return tr("Transcribing…", "מתמלל…")
        case .transcribingFile: return tr("Transcribing the audio file…", "מתמלל קובץ שמע…")
        case .wakeWorking: return tr("\(Wake.name) is working…", "\(Wake.name) עובד…")
        case .micChanged: return tr("The mic changed · \(transcribing)", "המיקרופון התחלף · \(transcribing)")
        case .outputChanged: return tr("The sound output changed · \(transcribing)", "יציאת השמע התחלפה · \(transcribing)")
        case .timeLimit:
            let n = Loc.number(Int(Tuning.maxTakeSeconds / 60))
            return tr("\(n) minutes, the limit · \(transcribing)", "\(n) דקות, הזמן המרבי · \(transcribing)")
        }
    }
}

/// What the card shows, and its title line: where the text came from, its length, and what was done to it.
enum CardTitle: Equatable {
    enum Note: Equatable { case asInstructed, instructionFailed }
    case file(seconds: Double)
    case mac(seconds: Double, note: Note?)
    case notPasted     // a dictation that went nowhere (no length: it may be several, joined)
    case maybePasted   // a dictation into an unclear target: it may have gone in

    var text: String {
        switch self {
        case .file(let seconds): return "\(tr("Audio file", "קובץ שמע")) · \(Loc.clock(seconds))"
        case .mac(let seconds, let note):
            let source = "\(tr("From the Mac", "מהמחשב")) · \(Loc.clock(seconds))"
            switch note {
            case .asInstructed: return "\(source) · \(tr("as instructed", "לפי ההוראה"))"
            case .instructionFailed: return "\(source) · \(tr("the instruction wasn't done", "ההוראה לא בוצעה"))"
            case nil: return source
            }
        case .notPasted: return tr("Dictation · nowhere to paste it", "הכתבה · לא היה איפה להדביק")
        case .maybePasted: return tr("Dictation · may not have been pasted", "הכתבה · אולי לא הודבקה")
        }
    }

    private var isDictation: Bool { self == .notPasted || self == .maybePasted }

    /// A dictation is on the clipboard or in the app too; a file's text may be nowhere but in its card, so the dictation
    /// never takes its place. Whatever was asked for replaces anything.
    func mayCover(_ shown: CardTitle?) -> Bool { !isDictation || shown?.isDictation ?? true }
}

/// The bar at the top of Kol's window: the one thing to fix now, and its button.
struct Warning {
    let text: String, button: String
    var detail: String? = nil
    var dismiss: (() -> Void)? = nil
    let act: () -> Void

    static func micPermission(_ act: @escaping () -> Void) -> Warning {
        Warning(text: tr("Microphone permission missing", "חסרה הרשאת מיקרופון"), button: openSettings, act: act)
    }
    static func accessibility(_ act: @escaping () -> Void) -> Warning {
        Warning(text: tr("Accessibility permission missing", "חסרה הרשאת נגישות"), button: openSettings, act: act)
    }
    static func noKey(_ act: @escaping () -> Void) -> Warning {
        Warning(text: Failure.noKey.text, button: tr("Add a key", "להוספת מפתח"), act: act)
    }
    static func unsent(_ act: @escaping () -> Void) -> Warning {
        Warning(text: tr("The last recording wasn't sent", "ההקלטה האחרונה לא נשלחה"), button: tr("Send again", "שליחה חוזרת"), act: act)
    }
    static func failure(_ f: Notices.Recorded, dismiss: @escaping () -> Void, act: @escaping () -> Void) -> Warning {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm"
        let at = clock.string(from: f.at)
        return Warning(text: "\(f.failure.text) · \(ltr(at))", button: tr("Log", "הלוג"), detail: f.detail, dismiss: dismiss, act: act)
    }

    private static var openSettings: String { tr("Open Settings", "לפתיחת ההגדרות") }
}

/// Shows them. A recording in progress is never covered by a message: the menu bar icon's dot tells instead.
/// The pill has one owner at a time; hiding it is only its owner's business, so a finishing older recording never
/// wipes the pill of a newer one.
@MainActor final class Notices {
    struct Recorded { let failure: Failure; let at: Date; let detail: String; let uptime = now() }

    let pill = Pill()
    let card = Card()
    /// The recording in progress, if any (Capture).
    var capturing: () -> Session? = { nil }
    /// A dictation still on its way to the app, if any: when another message leaves the pill, "Transcribing…" returns.
    var onItsWay: () -> Session? = { nil }
    /// The failure the warning bar shows, if any.
    private(set) var failure: Recorded?
    var onFailureChange: (() -> Void)?

    init() {
        pill.next = { [weak self] in
            guard let self, capturing() == nil, let s = onItsWay() else { return nil }
            return (Progress.transcribing.kind, Progress.transcribing.text, s)
        }
    }

    /// owner: the session (or offer) the message is about — hiding a newer pill is never its business.
    func show(_ n: Notice, owner: AnyObject? = nil) {
        guard capturing() == nil, !pill.isPlacing else { return }
        pill.show(.info, text: n.text, owner: owner)
        pill.hideAfter(n.seconds, owner: owner)
    }

    /// detail: for the log and the warning bar's tooltip; never transcript text, a file name or the key.
    func fail(_ f: Failure, detail: String) {
        failure = Recorded(failure: f, at: Date(), detail: detail)
        klog("ERROR: \(f.logName) | \(detail)")
        onFailureChange?()
        guard capturing() == nil, !pill.isPlacing else { return }
        pill.show(.error, text: f.text, owner: nil)
        pill.hideAfter(5, owner: nil)
    }

    /// before: only a failure older than this (`now()`'s clock).
    func clearFailure(before t: Double = .infinity) {
        guard let f = failure, f.uptime < t else { return }
        failure = nil
        onFailureChange?()
    }

    /// A session's state, in the pill — unless the session is over, or another recording is in progress (its pill
    /// stays). after: the pill appears this late (a hold: a quick tap never flashes it); a newer state for the same
    /// session meanwhile replaces the waiting one, and appears at the same moment. shown: once it is on screen.
    func progress(_ p: Progress, for s: Session, after delay: TimeInterval = 0, shown: (() -> Void)? = nil) {
        guard !s.isOver, capturing().map({ $0 === s }) ?? true else { return }
        pill.show(p.kind, text: p.text, owner: s, after: delay, shown: shown)
    }

    /// The pill's level bars follow this source (the mic, or the Mac's sound) while a take records.
    func follow(level: @escaping () -> Float) { pill.levelSource = level }

    /// Whose message the pill shows (an offer stands while it is its own).
    var pillOwner: AnyObject? { pill.owner }

    func hide(owner: AnyObject? = nil) { pill.hide(owner: owner) }

    /// A text to read, in the card. copied: it is on the clipboard already.
    func read(_ text: String, title: CardTitle, copied: Bool) { card.show(text, title: title, copied: copied) }

    /// A dictation that went nowhere, and is on the clipboard: shown in the card, also during the next recording.
    func notPasted(_ text: String) {
        if CardTitle.notPasted.mayCover(card.title) { read(text, title: .notPasted, copied: true) } else { show(.noTextField) }
    }

    /// A dictation that may have gone in: the card shows it in case it didn't, and nothing is said when the card is taken.
    func maybePasted(_ text: String, copied: Bool) {
        if CardTitle.maybePasted.mayCover(card.title) { read(text, title: .maybePasted, copied: copied) }
    }
}

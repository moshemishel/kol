import Cocoa

/// A dictation: Right ⌥ held (or hands-free) → the mic → the transcriber → the text model if asked → the app in front
/// (or, sent again from Kol's window, the clipboard).
@MainActor final class MicDictation {
    struct Stats { var latency: Double?; var micReadyMs: Int? }
    private(set) var stats = Stats()
    /// The wizard's first dictation: its words go there — not pasted, not kept, not counted.
    var firstDictation: ((String) -> Void)?

    let microphone: Microphone
    private let capture: Capture, notices: Notices, transcriber: Transcriber, unsent: Unsent
    private let permissions: Permissions, history: History, ducker: Ducker

    init(microphone: Microphone, capture: Capture, notices: Notices, transcriber: Transcriber, unsent: Unsent,
         permissions: Permissions, history: History, ducker: Ducker) {
        self.microphone = microphone
        self.capture = capture
        self.notices = notices
        self.transcriber = transcriber
        self.unsent = unsent
        self.permissions = permissions
        self.history = history
        self.ducker = ducker
    }

    // MARK: - recording

    func start(_ kind: Session.Kind, at t: Double) {
        guard capture.session == nil else { return }
        permissions.refresh()   // a permission granted a moment ago counts now
        switch permissions.microphone {
        case .granted: break
        case .undecided: return permissions.requestMicrophone()   // macOS asks; the next press records
        case .denied:
            return notices.fail(.micPermission, detail: "Microphone permission missing — System Settings › Privacy & Security › Microphone")
        }
        let s = Session(kind, at: t)
        capture.begin(s) { [weak self] in self?.stop(cancel: false, ending: .timeLimit) }
        OpenAIClient.warmUp()
        notices.follow { [weak microphone] in microphone?.level ?? 0 }
        microphone.start(onReady: { [weak self] ms in self?.ready(s, ms) },
                         onError: { [weak self] msg in self?.micFailed(s, msg) },
                         onInterrupted: { [weak self] in self?.interrupted(s) })
        notices.progress(.opening, for: s, after: kind == .hold ? Tuning.pillDelay : 0)   // grey: the mic isn't open yet
    }

    /// Ends the take in progress. A kept one records a short tail first, so its last word isn't cut; the Mac's sound
    /// comes back up only once the mic is closed (the tail must not record the music at full volume).
    /// notice: a cancel the user may not have meant (another key, Esc) says so — once the pill was red.
    func stop(cancel: Bool, notice: Bool = false, ending: Session.Ending = .asked) {
        guard let s = capture.session, s.kind != .listen else { return }
        let kept = capture.release(s, cancel: cancel, notice: notice, ending: ending, watchdog: Tuning.micWatchdog)
        microphone.stop(save: kept, after: kept ? Tuning.tail : 0) { [weak self] out in
            self?.ducker.restore()
            self?.recorded(s, out)
        }
    }

    /// Right ⌘ during a hold: the mic goes on recording, as the listening's own — the hold itself ends here.
    func handOff() -> Bool {
        guard let s = capture.session, s.kind == .hold else { return false }
        capture.free(s)
        s.end()
        notices.hide(owner: s)
        ducker.restore()
        klog("listen: what was said before Right ⌘ is the instruction")
        return true
    }

    /// The first audio arrived: the pill turns red (a hold's pill may still be waiting to appear: it appears red).
    private func ready(_ s: Session, _ ms: Int) {
        guard s.opened(after: ms) else { return }   // woke only in the tail: nothing was said into it
        notices.progress(s.kind == .hold ? .recording : .handsFree, for: s) { [weak self] in self?.goLive(s) }
    }

    /// The pill just turned red, the mic really records: the short sound, then the Mac's sound goes down.
    private func goLive(_ s: Session) {
        guard s.told() else { return }
        var duckIn = max(0, s.startedAt + Tuning.tapMax - now())   // a quick tap never dips the volume
        if Prefs.shared.readySound {
            microphone.ignoreSound(for: Tuning.readySoundHeard)     // the mic hears it too: it is not speech
            ReadySound.play()
            duckIn = max(duckIn, Tuning.readySoundFirst)            // the sound plays at full volume first
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duckIn) { [weak self] in
            guard let self, capture.session === s else { return }
            ducker.duck()
        }
    }

    private func micFailed(_ s: Session, _ msg: String) {
        guard !s.isOver else { return }
        if capture.session === s {
            capture.free(s)
            ducker.restore()
        }
        transcriber.fail(s, .micUnavailable, "recorder: \(msg)")
    }

    /// The input device went away under the take (after its opening): the engine stopped, nothing more arrives.
    /// What was recorded is sent, and the pill says why it ended.
    private func interrupted(_ s: Session) {
        guard capture.session === s else { return }
        stop(cancel: false, ending: .deviceChanged)
    }

    // MARK: - after the recording

    private func recorded(_ s: Session, _ out: TakeOutput?) {
        if let out, !s.isOver {
            stats.micReadyMs = s.readyMs
            klog(String(format: "mic ready %@ ms (device start %d ms) | held %.2fs | captured %.2fs + %.2fs tail | peak %.1f dB",
                        s.readyMs.map(String.init) ?? "?", out.startMs, s.duration, out.seconds, out.tail, out.peakDb))
            klog("loudness: \(out.loudness.summary)")
        }
        let rec = capture.collect(out, of: s, as: .mic, unavailable: .micUnavailable) { verdict, _ in
            switch verdict {
            case .neverOpened: .micWokeUp   // released before the mic woke up (first use after a long idle)
            case .silent: .noSpeech
            default: .tooShort
            }
        }
        if let rec { send(rec, s, into: .frontApp) }
    }

    /// Where a dictation's text goes: the app in front, or — sent again from Kol's own window — the clipboard.
    enum Destination { case frontApp, clipboard }

    /// The words, then the text model if asked, then the destination.
    func send(_ rec: Recording, _ s: Session, into destination: Destination) {
        transcriber.send(rec, for: s) { [weak self] raw, stt, key in self?.dictated(s, raw, stt: stt, key: key, into: destination) }
    }

    private func dictated(_ s: Session, _ raw: String, stt: Double, key: String, into destination: Destination) {
        s.polishing()
        let t0 = now()
        // what is selected in Kol's own window is not what the user meant
        Polish.run(raw, key: key, readSelection: destination == .frontApp, working: {
            notices.progress(.wakeWorking, for: s)
        }) { [weak self] outcome in
            guard let self else { return }
            if s.gaveUp { return late(outcome, raw, s) }
            s.end()
            notices.hide(owner: s)
            deliver(outcome, raw, s, into: destination)
            notices.clearFailure()   // a request went through: an older error is no longer current
            unsent.drop()            // and an older failed recording is no longer what the user wants
            let total = now() - (s.stoppedAt ?? s.startedAt)
            stats.latency = total
            klog(String(format: "audio %.1fs | stt %.2fs | %@ %.2fs | total after release %.2fs",
                        s.seconds, stt, outcome.label, now() - t0, total))
        }
    }

    private func deliver(_ outcome: PolishOutcome, _ raw: String, _ s: Session, into destination: Destination) {
        guard let text = outcome.text else {
            if case .wakeMissed(let miss) = outcome {
                if miss == .failed(onSelection: false) { Paster.copy(raw) }   // what was said is not lost
                notices.show(miss.notice)
            }
            return
        }
        if let first = firstDictation { return first(text) }
        switch destination {
        case .frontApp:
            insert(text, outcome.style)
            if case .words(_, .wakeOff) = outcome { notices.show(.wakeOff) }   // a missing paste says so after it
        case .clipboard:
            Paster.copy(text)
            notices.show(.resentCopied)
        }
        if outcome.keptInHistory { history.add(text) }
        Usage.add(words: Words.count(raw), seconds: s.seconds)
    }

    /// The watchdog already gave up: never paste late — copy. (A second answer to a resent recording never gets
    /// here: the transcriber drops it.)
    private func late(_ outcome: PolishOutcome, _ raw: String, _ s: Session) {
        notices.clearFailure()   // "No answer" is no longer true
        switch outcome {
        case .wakeMissed(.failed(onSelection: false)):
            Paster.copy(raw)
            notices.show(.wakeFailed(onSelection: false))
        case .wakeMissed:
            break
        default:
            guard let text = outcome.text else { return }
            if let first = firstDictation { return first(text) }   // the wizard's try waits for it
            Paster.copy(text)
            if outcome.keptInHistory { history.add(text) }
            Usage.add(words: Words.count(raw), seconds: s.seconds)
            notices.show(.lateResultCopied)
        }
    }

    // MARK: - into the app

    /// A text field under the caret → paste (with a space in front when needed). Surely no text field → it stays on
    /// the clipboard for the user's own ⌘V. The field is read on its own queue, never on main (it runs the key tap).
    private func insert(_ result: String, _ style: PolishOutcome.Style) {
        let front = Target.front()
        Target.queue.async {
            let t = Target.inspect(front)
            DispatchQueue.main.async { self.paste(result, style, into: t) }
        }
    }

    private func paste(_ result: String, _ style: PolishOutcome.Style, into t: Target.Info) {
        var text = result
        if style == .dictated, Prefs.shared.chatNoPeriod, Tuning.chatApps.contains(t.app) { text = Spacing.withoutFinalPeriod(text) }
        if t.kind == .notText {
            Paster.copy(text)
            klog("target: \(t.kind.rawValue) (\(t.role)) — copied instead of pasted")
            return notices.show(.noTextField)
        }
        let lead = style == .replace ? "" : Spacing.lead(before: t.before, text: text)
        klog("target: \(t.kind.rawValue) (\(t.role))\(lead.isEmpty ? "" : " +space")")
        // Unclear target (not surely a text field): the ⌘V may land nowhere, so the result stays on the clipboard.
        Paster.paste(lead + text, restore: t.kind == .text)
    }
}

extension PolishOutcome {
    /// How it goes in: a dictation (no final period in chats, a space in front), a snippet or a request's result
    /// (as it is, a space in front), or a result on a selection (it replaces it: nothing added).
    enum Style { case dictated, exact, replace }
    var style: Style {
        switch self {
        case .words: .dictated
        case .wake(_, let onSelection): onSelection ? .replace : .exact
        case .snippet, .wakeMissed: .exact
        }
    }

    /// The history keeps dictations and requests' results; not snippets, and not an edited selection (it is the
    /// user's own text).
    var keptInHistory: Bool {
        switch self {
        case .words, .wake(_, onSelection: false): true
        default: false
        }
    }
}

extension PolishOutcome.Miss {
    var notice: Notice {
        switch self {
        case .noRequest: .wakeNoRequest
        case .selectionTooLong: .wakeSelectionTooLong
        case .failed(let onSelection): .wakeFailed(onSelection: onSelection)
        }
    }
}

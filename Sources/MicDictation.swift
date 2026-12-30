import Cocoa

/// A dictation: Right ⌥ held (or hands-free) → the mic → the transcriber → the text model if asked → the app in front
/// (or, sent again from Kol's window, the clipboard).
@MainActor final class MicDictation {
    struct Stats { var latency: Double?; var micReadyMs: Int? }
    private(set) var stats = Stats()
    /// The wizard's first dictation: its words go there — not pasted, not kept, not counted.
    var firstDictation: ((String) -> Void)?
    /// A dictation, just before it is sent, and its audio's length (LastRecording). cancelled: it is not sent, only
    /// kept there. Not the wizard's.
    var onRecorded: (_ rec: Recording, _ seconds: Double, _ cancelled: Bool) -> Void = { _, _, _ in }

    let microphone: Microphone
    private let capture: Capture, notices: Notices, transcriber: Transcriber, unsent: Unsent
    private let permissions: Permissions, history: History, ducker: Ducker
    /// The dictations go in one at a time, in the order they were recorded.
    private let line = DeliveryLine()
    private let insertion: Insertion
    /// Released takes still recording their tail: the mic is open although the slot is free.
    private var closing = 0
    var isClosing: Bool { closing > 0 }

    /// A dictation whose text has yet to go in (the pill goes back to it).
    var onItsWay: Session? { line.onItsWay }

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
        insertion = Insertion(notices: notices)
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
    /// notice: a cancel the user may not have meant (another key, Esc) says so — once the pill was red — and its audio
    /// is kept as the last recording, to be sent from the history page after all.
    func stop(cancel: Bool, notice: Bool = false, ending: Session.Ending = .asked) {
        guard let s = capture.session, s.kind != .listen else { return }
        let opened = s.readyMs != nil   // asked now: a cancelled session forgets it
        let kept = capture.release(s, cancel: cancel, notice: notice, ending: ending, watchdog: Tuning.micWatchdog)
        let spared = !kept && cancel && notice && s.duration >= Tuning.tapMax && firstDictation == nil
        if kept {
            if line.batchStart == nil { insertion.newBatch(from: s.startedAt) }
            line.join(s)
        }
        closing += 1
        microphone.stop(save: kept || spared, after: kept ? Tuning.tail : 0) { [weak self] out in
            self?.closing -= 1
            self?.ducker.restore()
            if spared { self?.cancelled(s, out, opened: opened) } else { self?.recorded(s, out) }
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
        if let rec, let out, firstDictation == nil { onRecorded(rec, out.seconds + out.tail, false) }
        if let rec { send(rec, s, into: .frontApp) }
    }

    /// Cancelled, maybe by mistake: nothing is sent, and it takes the last recording's place — if there is speech in it.
    private func cancelled(_ s: Session, _ out: TakeOutput?, opened: Bool) {
        guard let out else { return }
        guard out.verdict(opened: opened) == .send, let data = out.read(), data.count <= AudioFile.maxBytes else {
            return out.discard()
        }
        klog(String(format: "the cancelled recording (%.1fs) is kept in RAM as the last one", out.seconds))
        onRecorded(Recording(data: data, uploadName: out.uploadName, seconds: s.seconds, origin: .mic, at: s.releasedAt),
                   out.seconds + out.tail, true)
    }

    /// Where a dictation's text goes: the app in front, or — sent again from Kol's own window — the clipboard.
    enum Destination { case frontApp, clipboard }

    /// The words, then the text model if asked, then the destination.
    func send(_ rec: Recording, _ s: Session, into destination: Destination) {
        let at = rec.at, seconds = rec.seconds   // from here on only these: its audio must not wait in the line
        transcriber.send(rec, for: s) { [weak self] raw, stt, key in self?.dictated(s, raw, at: at, seconds: seconds, stt: stt, key: key, into: destination) }
    }

    private func dictated(_ s: Session, _ raw: String, at: Date, seconds: Double, stt: Double, key: String,
                          into destination: Destination) {
        s.polishing()
        let t0 = now()
        // what is selected in Kol's own window is not what the user meant
        let selection: Polish.SelectionReader? = destination == .frontApp ? { [self] in readSelection($0) } : nil
        Polish.run(raw, key: key, selection: selection, working: {
            notices.progress(.wakeWorking, for: s)
        }) { [self] outcome in
            if s.gaveUp { return late(outcome, raw, at: at, seconds: seconds) }
            s.waitForTurn()
            let ready = now()
            // A request went through: an older error is no longer current, and an older failed recording is no longer what
            // the user wants. One that failed since this batch began is: its words are still missing. A resend is the
            // answer to its own failure.
            let since = destination == .clipboard ? s.startedAt : line.batchStart(for: s)
            let turn: DeliveryLine.Job = { [self] done in
                notices.clearFailure(before: since)
                unsent.drop(keptBefore: since)
                s.end()
                notices.hide(owner: s)
                let total = now() - (s.stoppedAt ?? s.startedAt)
                stats.latency = total
                klog(String(format: "audio %.1fs | stt %.2fs | %@ %.2fs | waited its turn %.2fs | total after release %.2fs",
                            s.seconds, stt, outcome.label, ready - t0, now() - ready, total))
                deliver(outcome, raw, at: at, seconds: seconds, into: destination, done)
            }
            switch destination {
            case .frontApp where outcome.onSelection:   // it replaces what is selected now: an older paste would replace it first
                line.between(turn)
                line.settle(s)
            case .frontApp: line.settle(s, with: turn)
            case .clipboard: line.between(turn)
            }
        }
    }

    /// The selected text, for a request on it. At once, not in turn: an older dictation still on its way would be pasted
    /// over it. Never during a paste: it may take a ⌘C.
    private func readSelection(_ found: @escaping (String?) -> Void) {
        line.between { free in
            Selection.read { selected in
                free()
                found(selected)
            }
        }
    }

    /// done: the clipboard and the app in front are free for the next one.
    private func deliver(_ outcome: PolishOutcome, _ raw: String, at: Date, seconds: Double, into destination: Destination,
                         _ done: @escaping () -> Void) {
        guard let text = outcome.text else {
            if case .wakeMissed(let miss) = outcome {
                if miss == .failed(onSelection: false) { insertion.leave(raw) }   // what was said is not lost
                notices.show(miss.notice)
            }
            return done()
        }
        if let first = firstDictation {
            first(text)
            return done()
        }
        if outcome.keptInHistory { history.add(text, at: at) }
        Usage.add(words: Words.count(raw), seconds: seconds)
        switch destination {
        case .frontApp:
            insertion.insert(text, outcome, done)
        case .clipboard:
            Paster.copy(text)
            notices.show(.resentCopied)
            done()
        }
    }

    /// The watchdog already gave up: never paste late — copy. (A second answer to a resent recording never gets
    /// here: the transcriber drops it.)
    private func late(_ outcome: PolishOutcome, _ raw: String, at: Date, seconds: Double) {
        if case .noAnswer = notices.failure?.failure { notices.clearFailure() }   // no longer true
        switch outcome {
        case .wakeMissed(.failed(onSelection: false)):
            copyLate(raw, .wakeFailed(onSelection: false))
        case .wakeMissed:
            break
        default:
            guard let text = outcome.text else { return }
            if let first = firstDictation { return first(text) }   // the wizard's try waits for it
            if outcome.keptInHistory { history.add(text, at: at) }
            Usage.add(words: Words.count(raw), seconds: seconds)
            copyLate(text, .lateResultCopied)
        }
    }

    /// Its place in the line is gone, but it must not take the clipboard from a paste in progress.
    private func copyLate(_ text: String, _ notice: Notice) {
        line.between { [self] done in
            insertion.leave(text)
            notices.show(notice)
            done()
        }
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

    /// It is about the text that is selected (done, or not): its place is there, not after the older dictations.
    var onSelection: Bool {
        switch self {
        case .wake(_, onSelection: true), .wakeMissed(.failed(onSelection: true)): true
        default: false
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

import Foundation

/// A recording on its way to the transcriber, in RAM only (its file was deleted as soon as it was read).
/// Two recordings are the same when they have the same id: a resend sends the very same one again.
struct Recording: Equatable {
    let id = UUID()
    let data: Data
    let uploadName: String     // "audio.m4a" / "audio.ogg": it tells OpenAI the type; never the user's file name
    let seconds: Double
    let origin: Origin

    /// Where it came from decides what its words do — in one place, so a resend does the same.
    enum Origin {
        case mic                             // a dictation: wake word / snippets / layout, pasted at the caret
        case file(auto: Bool, trash: URL?)   // an audio file: the words as said, read in the card, never pasted,
                                             // not in the history. auto: Kol noticed it itself → a copy button
                                             // (otherwise copied). trash: the user's choice to bin it once it is text.
        case mac(voice: [Recording])         // what the Mac played, read in the card; voice: the user's own words
                                             // meanwhile, an instruction only if they say the wake word

        var isMac: Bool { if case .mac = self { true } else { false } }
        /// A text to read: auto → not copied (the card has a button); trash → that file goes once it is text.
        var delivery: (auto: Bool, trash: URL?) { if case .file(let a, let t) = self { (a, t) } else { (true, nil) } }
    }

    /// How long its answer may take: a dictation is short; a file or the Mac's sound needs room for a long upload.
    var watchdog: TimeInterval {
        if case .mic = origin { Tuning.micWatchdog(seconds) } else { Tuning.fileWatchdog(seconds) }
    }

    static func == (a: Recording, b: Recording) -> Bool { a.id == b.id }
}

/// One recording's life, from the key (or the file) to its text. Every path ends in exactly one `end()` or `giveUp()`;
/// once over, nothing moves it again.
@MainActor final class Session {
    /// A take from the mic (held, or hands-free), the Mac's sound, or a recording that is already whole (a file, a
    /// resend), which starts at the sending.
    enum Kind { case hold, handsFree, listen, upload }

    /// Why a take stopped growing.
    enum Ending: Equatable {
        case asked            // the user's key (or a cancel)
        case deviceChanged    // the input or output device went away under it
        case timeLimit        // Tuning.maxTakeSeconds
    }

    enum Phase: Equatable {
        case opening                                  // the device is opening: nothing is recorded yet
        case ready(ms: Int)                           // audio arrives (ms after the press); the user isn't told yet
        case recording(ms: Int)                       // the user was told to talk: the pill is red
        case closing(readyMs: Int?, ending: Ending)   // the take stopped growing; its tail is written, then judged
        case sending(Recording)                       // on its way to the transcriber
        case polishing                                // the text model works on the words
        case finished
        case gaveUp                                   // no answer in time: a late one is copied, never pasted
    }

    let kind: Kind
    let startedAt: Double
    private(set) var phase: Phase
    private(set) var stoppedAt: Double?
    /// The audio's length, for the log, the counter and the card.
    private(set) var seconds = 0.0
    private var watchdog: DispatchWorkItem?

    /// A take: it starts opening its device at `t` (the key's press).
    init(_ kind: Kind, at t: Double = now()) {
        self.kind = kind
        startedAt = t
        phase = .opening
    }

    /// A recording that is already whole: it starts at the sending.
    static func upload(_ rec: Recording) -> Session {
        let s = Session(.upload)
        s.phase = .sending(rec)
        s.stoppedAt = s.startedAt
        s.seconds = rec.seconds
        return s
    }

    var isCapturing: Bool {
        switch phase {
        case .opening, .ready, .recording: true
        default: false
        }
    }
    var isOver: Bool { phase == .finished || phase == .gaveUp }
    var gaveUp: Bool { phase == .gaveUp }
    /// The user was told to talk (the pill turned red): a cancel from here on says "cancelled".
    var wasTold: Bool { if case .recording = phase { true } else { false } }

    /// How long until audio arrived; nil while opening, and for a take stopped before its device opened.
    var readyMs: Int? {
        switch phase {
        case .ready(let ms), .recording(let ms): ms
        case .closing(let ms, _): ms
        default: nil
        }
    }
    var ending: Ending? { if case .closing(_, let e) = phase { e } else { nil } }
    /// What is on its way to the transcriber, kept for a resend if the answer never comes.
    var inFlight: Recording? { if case .sending(let r) = phase { r } else { nil } }

    /// From the press to the release.
    var duration: Double { (stoppedAt ?? now()) - startedAt }

    // MARK: - moves

    /// The first audio arrived. False when it came too late (the take was already stopped).
    @discardableResult
    func opened(after ms: Int) -> Bool {
        guard phase == .opening else { return false }
        phase = .ready(ms: ms)
        return true
    }

    /// The pill told the user to talk. False when that already happened, or the take is no longer recording.
    @discardableResult
    func told() -> Bool {
        guard case .ready(let ms) = phase else { return false }
        phase = .recording(ms: ms)
        return true
    }

    /// The take stops growing.
    func stop(_ ending: Ending) {
        guard isCapturing else { return }
        stoppedAt = now()
        seconds = duration
        phase = .closing(readyMs: readyMs, ending: ending)
    }

    func sending(_ rec: Recording) { if !isOver { phase = .sending(rec) } }
    func polishing() { if !isOver { phase = .polishing } }

    func end() {
        watchdog?.cancel()
        watchdog = nil
        if !isOver { phase = .finished }
    }

    /// The watchdog: no answer in time. A late answer is still copied, never pasted.
    func giveUp() {
        watchdog = nil
        phase = .gaveUp
    }

    func arm(after seconds: TimeInterval, _ fire: @escaping () -> Void) {
        watchdog?.cancel()
        let w = DispatchWorkItem(block: fire)
        watchdog = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
}

/// The one recording in progress (the mic or the Mac's sound), or nil — only one at a time: the keys, the pill and
/// the menu bar icon follow it. And how a take ends, the same for the mic and the Mac's sound: the slot is freed, the
/// take is judged, and only a take worth sending becomes a `Recording`.
@MainActor final class Capture {
    private(set) var session: Session? { didSet { if session !== oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private let notices: Notices, transcriber: Transcriber

    init(notices: Notices, transcriber: Transcriber) {
        self.notices = notices
        self.transcriber = transcriber
    }

    /// Takes the slot. At the time limit `atLimit` runs (it ends the take, which is sent): the upload must stay under
    /// 25 MB, and a forgotten hands-free take must not record for ever.
    func begin(_ s: Session, limit: TimeInterval = Tuning.maxTakeSeconds, atLimit: @escaping () -> Void) {
        session = s
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
            guard self?.session === s else { return }
            klog(String(format: "the take reached its time limit (%.0f min)", limit / 60))
            atLimit()
        }
    }

    /// Frees the slot without a take (an error, a hold handed over).
    func free(_ s: Session) { if session === s { session = nil } }

    /// The take stops growing and the slot is free. True: it is kept — its audio is on the way, under the watchdog.
    /// False: a cancel, or shorter than a tap — the session is over, and the pill says "Cancelled" only if the user
    /// had been told to talk (`notice`: a cancel they may not have meant).
    func release(_ s: Session, cancel: Bool, notice: Bool, ending: Session.Ending,
                 watchdog: (Double) -> TimeInterval) -> Bool {
        free(s)
        let told = s.wasTold
        s.stop(ending)
        guard cancel || s.duration < Tuning.tapMax else {
            transcriber.watch(s, for: watchdog(s.duration))
            return true
        }
        klog(String(format: "not sent — %@ after %.2fs", cancel ? "cancelled" : "a tap", s.duration))
        s.end()
        notices.hide(owner: s)
        if notice, told, s.duration >= Tuning.tapMax { notices.show(.cancelled) }
        return false
    }

    /// The finished take, judged. Worth sending: its audio as a recording (the file is gone), and the pill says it is
    /// being transcribed. Otherwise the session is over and the pill says why (`says`).
    func collect(_ out: TakeOutput?, of s: Session, as origin: Recording.Origin, unavailable: Failure,
                 says: (TakeOutput.Verdict, TakeOutput) -> Notice) -> Recording? {
        guard !s.isOver else { out?.discard(); return nil }
        guard let out else { transcriber.fail(s, unavailable, "the take returned no audio"); return nil }
        let verdict = out.verdict(opened: s.readyMs != nil)
        switch verdict {
        case .send:
            break
        case .damaged:
            out.discard()
            transcriber.fail(s, .recordingNotSaved, "an audio write failed")
            return nil
        case .neverOpened, .silent, .tooShort:
            klog("not sent — \(verdict)")
            out.discard()
            s.end()
            notices.show(says(verdict, out), owner: s)
            return nil
        }
        guard let data = out.read() else { transcriber.fail(s, unavailable, "cannot read the audio file"); return nil }
        guard data.count <= AudioFile.maxBytes else {
            s.end()
            notices.show(.recordingTooLong, owner: s)
            return nil
        }
        notices.progress(.transcribing(after: s.ending ?? .asked, mac: s.kind == .listen), for: s)
        return Recording(data: data, uploadName: out.uploadName, seconds: s.seconds, origin: origin)
    }
}

/// The recordings whose answer came. The first answer for a recording wins: after a watchdog gave up and the user
/// resent it, both the old request and the resend may answer — the second answer is dropped, never delivered twice.
struct AnswerLedger {
    private var ids: [UUID] = []
    private let capacity: Int

    init(capacity: Int = 32) { self.capacity = capacity }

    /// True the first time; false for every later answer to the same recording.
    mutating func first(_ id: UUID) -> Bool {
        guard !ids.contains(id) else { return false }
        ids.append(id)
        if ids.count > capacity { ids.removeFirst(ids.count - capacity) }
        return true
    }

    func answered(_ id: UUID) -> Bool { ids.contains(id) }
}

/// Sending a recording to the transcriber: the key, one more try after a passing failure, the watchdog, the first
/// answer only, and keeping what could not be sent. Shared by every flow; what the words then do is the flow's.
@MainActor final class Transcriber {
    private let notices: Notices
    private let unsent: Unsent
    private var ledger = AnswerLedger()
    var openKeyPlace: () -> Void = {}

    init(notices: Notices, unsent: Unsent) {
        self.notices = notices
        self.unsent = unsent
    }

    /// A recording that is already whole (a file, a resend): its session, under the watchdog.
    func upload(_ rec: Recording) -> Session {
        let s = Session.upload(rec)
        watch(s, for: rec.watchdog)
        return s
    }

    /// The answer, or the failure. text: never empty (no speech → the flow is not called); key: for the next request.
    func send(_ rec: Recording, for s: Session, tries: Int = 0,
              text: @escaping (_ raw: String, _ stt: Double, _ key: String) -> Void) {
        guard let key = Keychain.apiKey() else {
            unsent.keep(rec)   // once the key is saved, the window's bar sends it
            fail(s, .noKey, "Keychain item '\(Keychain.service)' not found")
            return openKeyPlace()
        }
        s.sending(rec)
        let t0 = now()
        OpenAIClient.transcribe(rec.data, uploadName: rec.uploadName, seconds: rec.seconds, form: .current(), key: key) {
            [weak self] result in
            guard let self, s.phase != .finished else { return }   // cancelled, or already handled
            let stt = now() - t0
            switch result {
            case .failure(let e):
                guard !s.gaveUp, !ledger.answered(rec.id) else { return }   // kept by the watchdog, or answered already
                if e.retry, tries == 0 {
                    klog("stt: \(e.detail) — sending again in \(Int(Tuning.retryAfter))s")
                    DispatchQueue.main.asyncAfter(deadline: .now() + Tuning.retryAfter) {
                        if !s.isOver { self.send(rec, for: s, tries: tries + 1, text: text) }
                    }
                    return
                }
                unsent.keep(rec)
                fail(s, .api(e.kind, resend: true), e.detail)
            case .success(let t):
                guard ledger.first(rec.id) else {
                    klog("stt: a second answer for the same recording — dropped")
                    s.end()
                    notices.hide(owner: s)
                    return
                }
                unsent.resolved(rec.id)   // it made it: it is no longer waiting to be sent
                let raw = t.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else {
                    klog(String(format: "stt returned no text (%.2fs)", stt))
                    if !s.isOver { s.end(); notices.show(.noSpeech, owner: s) }
                    return
                }
                text(raw, stt, key)
            }
        }
    }

    /// Gives up on the session if no result comes in time; what was on its way is kept for a resend.
    func watch(_ s: Session, for seconds: TimeInterval) {
        s.arm(after: seconds) { [weak self, weak s] in
            guard let self, let s, !s.isOver else { return }
            let stage = s.phase
            if let r = s.inFlight { unsent.keep(r) }
            s.giveUp()
            let f: Failure = switch stage {
            case .opening, .ready, .recording, .closing: s.kind == .listen ? .listenFailed : .micNoResponse
            case .sending: .noAnswer(resend: true)
            default: .noAnswer(resend: false)
            }
            notices.fail(f, detail: "watchdog: no result in time (stage: \(stage.logName))")
        }
    }

    func fail(_ s: Session, _ f: Failure, _ detail: String) {
        guard !s.isOver else { return }
        s.end()
        notices.fail(f, detail: detail)   // replaces this session's pill in place
    }
}

extension Session.Phase {
    /// For the log: never the recording itself.
    var logName: String {
        switch self {
        case .opening: "opening"
        case .ready: "ready"
        case .recording: "recording"
        case .closing: "closing"
        case .sending: "sending"
        case .polishing: "polishing"
        case .finished: "finished"
        case .gaveUp: "gave up"
        }
    }
}

/// The last recording that could not be sent, in RAM only, for 5 minutes: the window's warning bar sends it again.
@MainActor final class Unsent {
    private(set) var recording: Recording?
    var onChange: (() -> Void)?
    private var expiry: DispatchWorkItem?

    func keep(_ r: Recording) {
        recording = r
        expiry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.recording != nil else { return }
            klog("the unsent recording was deleted (5 minutes)")
            self.drop()
        }
        expiry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Tuning.unsentTTL, execute: w)
        klog(String(format: "kept the unsent recording (%.1fs) in RAM, to send again from the window", r.seconds))
        onChange?()
    }

    func drop() {
        expiry?.cancel()
        expiry = nil
        guard recording != nil else { return }
        recording = nil
        onChange?()
    }

    /// That recording made it after all (a late answer): it is no longer waiting.
    func resolved(_ id: UUID) { if recording?.id == id { drop() } }

    /// For a resend: it leaves the store (it is kept again if it fails again).
    func take() -> Recording? {
        let r = recording
        drop()
        return r
    }
}

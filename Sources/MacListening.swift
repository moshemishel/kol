import Cocoa

/// What the Mac plays (Right ⌥ + Right ⌘): the Mac's own sound is the text, read in the card and kept in the history.
/// The user may talk meanwhile; what they say is an instruction only if it has the wake word, like a dictation. Both
/// are recorded apart: the Mac's sound from the system (SystemAudio), the user from the mic. Holding Right ⌥, saying
/// it, then pressing Right ⌘ works too: the mic goes on as the listening's own. The mic also hears the speakers: the
/// text model keeps only the user's own words. Right ⌥ ends it, Esc cancels. No lowered volume, no ready sound.
/// With the text model off (a setting) there can be no instruction: the mic stays closed, and only the Mac is sent.
@MainActor final class MacListening {
    private let audio = SystemAudio()
    private let microphone: Microphone
    private let capture: Capture, notices: Notices, transcriber: Transcriber, permissions: Permissions
    private let reader: Reader, history: History
    private var micOn = false   // the mic records alongside, for an instruction

    init(microphone: Microphone, capture: Capture, notices: Notices, transcriber: Transcriber, permissions: Permissions,
         reader: Reader, history: History) {
        self.microphone = microphone
        self.capture = capture
        self.notices = notices
        self.transcriber = transcriber
        self.permissions = permissions
        self.reader = reader
        self.history = history
    }

    /// Ready to take over a hold's running mic: no question from macOS will come first.
    var canTakeOver: Bool { SystemAudio.isAvailable && SystemAudioPermission.status == .granted }

    /// micRunning: the mic already records (a hold handed over): it goes on as this take's.
    /// False: not started now (not possible, or macOS is asking first — it starts after a yes).
    @discardableResult
    func start(micRunning: Bool = false) -> Bool {
        guard capture.session == nil else { return false }
        guard SystemAudio.isAvailable else { notices.show(.needsNewerMacOS); return false }
        switch SystemAudioPermission.status {
        case .granted, .cannotTell:   // cannot tell: macOS asks by itself when the tap starts
            break
        case .denied:
            klog("system audio: permission denied — opening System Settings")
            notices.fail(.systemAudioDenied(openingSettings: true), detail: "System audio recording permission denied")
            Permissions.open(.screenAndAudio)
            return false
        case .undecided:
            klog("system audio: asking for permission")
            SystemAudioPermission.request { [weak self] ok in
                klog("system audio: permission \(ok ? "granted" : "denied")")
                guard let self else { return }
                if ok { self.begin(micRunning: false) }   // straight in: never ask again in a loop
                else { self.notices.fail(.systemAudioDenied(openingSettings: false), detail: "System audio recording permission denied at the prompt") }
            }
            return false
        }
        begin(micRunning: micRunning)
        return true
    }

    private func begin(micRunning: Bool) {
        guard capture.session == nil else { return }
        let s = Session(.listen)
        capture.begin(s) { [weak self] in self?.stop(cancel: false, ending: .timeLimit) }
        OpenAIClient.warmUp()
        notices.follow { [weak audio] in audio?.level ?? 0 }
        notices.progress(.opening, for: s)
        klog("listening to the Mac")
        audio.start(onReady: { [weak self] ms in
            guard let self, s.opened(after: ms) else { return }
            notices.progress(.listening, for: s) { s.told() }
        }, onError: { [weak self] msg in
            guard let self, !s.isOver else { return }
            capture.free(s)
            if micOn { micOn = false; microphone.stop(save: false) { _ in } }
            transcriber.fail(s, .listenFailed, "system audio: \(msg)")
        }, onInterrupted: { [weak self] in
            guard let self, capture.session === s else { return }
            stop(cancel: false, ending: .deviceChanged)
        })
        // the user's voice, for an instruction (sent only if they spoke): only when the text model may do one
        micOn = Prefs.shared.textModel && permissions.microphone == .granted
        if micOn, !micRunning {
            microphone.start(onReady: { _ in }, onError: { msg in klog("listen: the mic didn't open: \(msg)") },
                             onInterrupted: { klog("listen: the mic changed — the instruction may be cut") })
        } else if !micOn, micRunning {
            microphone.stop(save: false) { _ in }
        }
    }

    /// Both takes end together.
    func stop(cancel: Bool, notice: Bool = false, ending: Session.Ending = .asked) {
        guard let s = capture.session, s.kind == .listen else { return }
        let kept = capture.release(s, cancel: cancel, notice: notice, ending: ending, watchdog: Tuning.fileWatchdog)
        let g = DispatchGroup()
        var mac: TakeOutput?
        var voice: [Recording] = []
        g.enter()
        audio.stop(save: kept) { mac = $0; g.leave() }
        if micOn {
            micOn = false
            g.enter()
            microphone.stop(save: kept && Prefs.shared.textModel) { out in   // switched off meanwhile: not kept
                if let out, let r = Self.voice(out) { voice.append(r) }
                g.leave()
            }
        }
        g.notify(queue: .main) { [weak self] in self?.recorded(s, mac, voice: voice) }
    }

    /// A mic take into RAM, only if somebody spoke in it. The file goes either way.
    private static func voice(_ out: TakeOutput) -> Recording? {
        guard out.verdict(opened: true) == .send, let d = out.read() else { out.discard(); return nil }
        return Recording(data: d, uploadName: out.uploadName, seconds: out.seconds, origin: .mic)
    }

    private func recorded(_ s: Session, _ out: TakeOutput?, voice: [Recording]) {
        if let out, !s.isOver {
            klog(String(format: "mac sound: ready %@ ms | %.2fs | peak %.1f dB | the user spoke: %@",
                        s.readyMs.map(String.init) ?? "?", out.seconds, out.peakDb, voice.isEmpty ? "no" : "yes"))
            klog("loudness: \(out.loudness.summary)")
        }
        let rec = capture.collect(out, of: s, as: .mac(voice: voice), unavailable: .listenFailed) { verdict, out in
            switch verdict {
            case .neverOpened: .macNotReady   // stopped before the Mac's sound started arriving
            // the permission was checked before the start: pure digital silence means nothing played
            case .silent: out.peakDb <= -119 ? .nothingPlayed : .macTooQuiet
            default: .tooShort
            }
        }
        if let rec { send(rec, s) }
    }

    /// The Mac's words; the user's own words are transcribed alongside, not after.
    func send(_ rec: Recording, _ s: Session) {
        var heard: Later<Heard>?
        // the text model off (now — also for a resend): the user's voice is not sent, no instruction is looked for
        if Prefs.shared.textModel, case .mac(let takes) = rec.origin, !takes.isEmpty, let key = Keychain.apiKey() {
            let h = Later<Heard>()
            heard = h
            Self.words(of: takes, key: key, done: h.set)
        }
        transcriber.send(rec, for: s) { [weak self] raw, stt, key in
            self?.transcribed(s, rec, raw, stt: stt, key: key, heard: heard)
        }
    }

    /// What the mic heard while the Mac played: the user's words, or a failure — then the instruction, if there was
    /// one, is lost, and the card says so.
    private enum Heard { case words(String), failed }

    /// The Mac's words are in. With no instruction they are shown as they are; otherwise the instruction is done to them.
    private func transcribed(_ s: Session, _ rec: Recording, _ raw: String, stt: Double, key: String, heard: Later<Heard>?) {
        let show: (String, CardTitle.Note?) -> Void = { [weak self] text, note in
            guard let self else { return }
            history.add(text, at: rec.at, fromMac: true)
            reader.show(text, of: rec, s, stt: stt, note: note)
        }
        guard let heard else { return show(raw, nil) }
        s.polishing()
        let ctx = Prompts.Context.current
        heard.wait { [weak self] h in
            guard let self else { return }
            guard case .words(let said) = h else {
                klog("listen: the mic's words could not be transcribed — no instruction")
                return show(raw, .instructionFailed)
            }
            guard Wake.mentioned(in: said, languages: ctx.languages) else {
                klog("listen: the mic's words don't say the name — no instruction")
                return show(raw, nil)
            }
            notices.progress(.wakeWorking, for: s)
            OpenAIClient.chat(system: Prompts.ownWords(ctx), user: Prompts.listening(mic: said, mac: raw),
                              timeout: Tuning.commandTimeout, label: "own words", key: key) { reply in
                guard case .text(let t) = reply else { return show(raw, .instructionFailed) }
                let instruction = Prompts.instruction(fromOwnWords: t)
                guard !instruction.isEmpty else { return show(raw, nil) }
                self.apply(instruction, to: raw, ctx, key: key) { done in
                    show(done ?? raw, done == nil ? .instructionFailed : .asInstructed)
                }
            }
        }
    }

    /// The instruction, done to the Mac's words. done(nil): it failed.
    private func apply(_ instruction: String, to raw: String, _ ctx: Prompts.Context, key: String,
                       done: @escaping (String?) -> Void) {
        let t0 = now()
        OpenAIClient.chat(system: Prompts.command(ctx), user: Prompts.selection(raw, instruction: instruction),
                          timeout: Tuning.commandTimeout + Double(raw.count) / 150,   // minutes of speech take longer
                          label: "command", key: key) { reply in
            let text: String? = if case .text(let t) = reply { t } else { nil }
            klog(String(format: "listen: instruction %.2fs (%@)", now() - t0, text == nil ? "failed" : "ok"))
            done(text)
        }
    }

    /// The mic takes, transcribed together, in order. Any one failing fails them all: a part of an instruction is
    /// not the instruction. done on main.
    private static func words(of takes: [Recording], key: String, done: @escaping (Heard) -> Void) {
        var texts = [String?](repeating: nil, count: takes.count)
        let g = DispatchGroup()
        for (i, r) in takes.enumerated() {
            g.enter()
            OpenAIClient.transcribe(r.data, uploadName: r.uploadName, seconds: r.seconds, form: .current(), key: key) { result in
                if case .success(let t) = result { texts[i] = t.trimmingCharacters(in: .whitespacesAndNewlines) }
                g.leave()
            }
        }
        g.notify(queue: .main) {
            let got = texts.compactMap { $0 }
            done(got.count == texts.count ? .words(got.filter { !$0.isEmpty }.joined(separator: " ")) : .failed)
        }
    }
}

/// A value that arrives later, on main: wait runs at once if it is in, or when it comes.
@MainActor private final class Later<T> {
    private var value: T?
    private var waiting: [(T) -> Void] = []
    func set(_ v: T) { value = v; waiting.forEach { $0(v) }; waiting = [] }
    func wait(_ f: @escaping (T) -> Void) { if let value { f(value) } else { waiting.append(f) } }
}

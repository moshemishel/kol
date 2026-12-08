import Cocoa

/// A recording on its way to the transcriber, in RAM only (the file is deleted as soon as it is read).
/// If it can't be sent, the Controller keeps it for 5 minutes, so the menu can send it again.
/// name: what it is called on the way out ("….m4a", "audio.ogg"): it gives OpenAI the type.
struct Recording {
    let data: Data; let name: String; let dur: Double; var origin = Origin.mic

    /// Where it came from decides what happens to its words. In one place, so a resend does the same.
    enum Origin {
        case mic                          // a dictation: פימו / snippets / cleanup, pasted where the caret is
        case file(auto: Bool, trash: URL?) // an audio file: the words as said, never pasted, not in the history.
                                          // auto: Kol noticed it by itself → a copy button; otherwise copied.
                                          // trash: the user's choice to throw the file away once it is text.
        case mac(Listening)               // what the Mac played: like a file (read in the card, with a copy button),
                                          // with what the user asked to do to it

        var isMic: Bool { if case .mic = self { true } else { false } }
        var isMac: Bool { if case .mac = self { true } else { false } }
        /// Read, not typed: shown in the card. auto → not copied: the card has a copy button. trash → that file goes once it is text.
        var delivery: (auto: Bool, trash: URL?) { if case .file(let a, let t) = self { (a, t) } else { (true, nil) } }
    }

    /// Listening to the Mac: the user's own voice, recorded alongside. An instruction only if it says פימו.
    struct Listening {
        var mic: [Recording] = []
    }
}

/// One dictation, from key press to paste. Every path ends in exactly one finish() or fail().
final class Job {
    enum Mode { case hold, locked, listen }   // listen: what the Mac plays, until Right ⌥
    enum Stage: String { case record, stt, cleanup }

    /// What happens to what was said — decided after the transcription, by its first word.
    enum Action: String {
        case dictate     // the words, as said (or a saved snippet)
        case command     // "פימו, …" with text selected: the instruction is done to the selection
        case instruct    // "פימו, …" with nothing selected: the instruction (and what follows) → the text
    }

    let mode: Mode
    var origin: Recording.Origin
    var action = Action.dictate
    let t0 = now()
    var readyMs: Int?
    var tStop = 0.0, dur = 0.0
    var cancelled = false, done = false, abandoned = false
    var live = false      // the mic really records: sound played, volume lowered
    var selection: String?           // "פימו, …": the selected text (nil = nothing selected)
    var stage = Stage.record
    var file: URL?                   // the recorder's file, until it is read into `audio`
    var audio: Recording?
    var tries = 0                    // the transcription is sent again once, after a passing network problem
    var watchdog: DispatchWorkItem?
    var micOn = false                // listen: the mic records alongside the Mac's sound
    var micWords: Later<String>?     // listen: the user's voice, transcribed alongside the Mac's sound

    init(_ mode: Mode, origin: Recording.Origin = .mic) { self.mode = mode; self.origin = origin }

    var label: String { action == .dictate ? "cleanup" : action.rawValue }   // for the log
}

/// Another key (not Esc) pressed while Right ⌥ is held. At the start it is ⌥+key typing, so the recording is
/// cancelled; later it is a slip, and it must neither cancel the recording nor type anything.
enum HoldKey {
    case cancel, ignore, shortcut

    static func decide(held: TimeInterval, rightAltDown: Bool, command: Bool) -> HoldKey {
        if !rightAltDown { return .cancel }   // the release was missed: never leave the keyboard blocked
        if held < Config.minSeconds { return .cancel }
        return command ? .shortcut : .ignore
    }
}

/// How the text goes in: a dictation (chat period rule, a space in front), a saved snippet or a פימו result
/// (as it is, a space in front), or a פימו result on a selection (replaces it: nothing added).
enum InsertStyle { case dictated, exact, replace }

/// The dictation: keys → recording → transcription → (cleanup) → into the app you are in.
extension Controller {

    // MARK: - keys

    func keyDown(_ e: CGEvent) -> Bool {
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        let f = e.flags
        if pill.isPlacing {   // dragging the pill: ↩ / Enter / Esc finish it
            if code == Key.esc || code == Key.ret || code == Key.enter { pill.endPlacement(); return true }
            return false
        }
        guard let job = current else {
            if code == Key.esc, card.isShown { DispatchQueue.main.async { self.card.close() }; return true }
            return false
        }
        if Key.cancels(code) { stopRecording(cancel: true, notice: true); return true }   // Esc / Delete, swallowed
        guard job.mode == .hold else { return false }
        switch HoldKey.decide(held: now() - job.t0, rightAltDown: f.rawValue & rightAltMask != 0, command: f.contains(.maskCommand)) {
        case .cancel:
            stopRecording(cancel: true, notice: true)
            return false
        case .ignore:
            return true
        case .shortcut:   // without our own held ⌥, so ⌘⇥ is ⌘⇥
            var raw = f.rawValue & ~rightAltMask
            if raw & leftAltMask == 0 { raw &= ~CGEventFlags.maskAlternate.rawValue }
            e.flags = CGEventFlags(rawValue: raw)
            return false
        }
    }

    func rightAltDown(_ flags: CGEventFlags = []) {
        if pill.isPlacing { pill.endPlacement() }
        if let j = current, j.mode == .locked || j.mode == .listen { return stopRecording(cancel: false) }
        if flags.rawValue & rightCmdMask != 0 { startListening(); return }   // Right ⌘ held, then Right ⌥
        if current != nil { return }
        if now() - lastTapUp < Config.doubleTapWindow {
            lastTapUp = 0
            return startRecording(.locked)
        }
        startRecording(.hold)
    }

    /// Another modifier changed right at the start of a hold: a shortcut is being typed, not a dictation.
    /// Right ⌘ pressed while Right ⌥ is held: "what the Mac plays" (or its end).
    func otherModifier(_ code: Int64 = 0, _ flags: CGEventFlags = []) {
        if code == Key.rightCmd, flags.rawValue & rightCmdMask != 0, flags.rawValue & rightAltMask != 0 {
            if let j = current {
                if j.mode == .listen { return stopRecording(cancel: false) }
                guard j.mode == .hold else { return }
                if now() - j.t0 >= Config.minSeconds { return handOver(j) }   // what was said so far: the instruction
                stopRecording(cancel: true)                                  // only the start of the combo: nothing said
            }
            startListening()
            return
        }
        if let job = current, job.mode == .hold, now() - job.t0 < Config.minSeconds { stopRecording(cancel: true, notice: true) }
    }

    func rightAltUp() {
        guard let job = current, job.mode == .hold else { return }
        if now() - job.t0 < Config.minSeconds {
            stopRecording(cancel: true)
            if takeOffer() { return }   // the tap answers "הקלטה חדשה · ⌥ ימני לתמלול"
            lastTapUp = now()
        } else {
            stopRecording(cancel: false)
        }
    }

    // MARK: - recording

    private func recKind(_ job: Job) -> Pill.Kind {
        job.readyMs == nil ? .warming : (job.mode == .listen ? .listen : job.mode == .locked ? .locked : .rec)   // grey "רגע…" until it's open
    }

    private func startRecording(_ mode: Job.Mode) {
        guard let recorder else {
            return showError("אין הרשאת מיקרופון", "Microphone permission missing — System Settings › Privacy & Security › Microphone")
        }
        let job = Job(mode)
        current = job
        OpenAI.warmUp()
        pill.levelSource = { [weak recorder] in recorder?.level ?? 0 }
        menu?.setRecording(true)
        recorder.start(onReady: { [weak self] ms in
            guard let self, job.tStop == 0 else { return }   // woke only in the tail: nothing was said into it
            job.readyMs = ms
            if self.current === job, self.pill.owner === job, !self.pill.isPending {
                self.pill.show(self.recKind(job), owner: job)
                self.goLive(job)
            }
        }, onError: { [weak self] msg in
            guard let self, !job.done else { return }
            if self.current === job {
                self.current = nil
                self.menu?.setRecording(false)
                self.ducker.restore()
            }
            self.fail(job, "המיקרופון לא זמין", "recorder: \(msg)")
        })
        if mode == .hold {
            pill.showAfter(0.15, owner: job) { [weak self] in
                guard let self else { return (.warming, nil) }
                let kind = self.recKind(job)
                if kind != .warming { self.goLive(job) }
                return (kind, nil)
            }
        } else {
            pill.show(recKind(job), owner: job)
        }
    }

    /// The pill just turned red, the mic really records: the short sound, then the Mac's sound goes down.
    private func goLive(_ job: Job) {
        guard !job.live else { return }
        job.live = true
        var duckIn = max(0, job.t0 + Config.minSeconds - now())   // a quick tap never dips the volume
        if Config.readySound {
            recorder?.ignorePeak(for: 0.35)   // the sound reaches the mic too: it must not count as speech
            ReadySound.play()
            duckIn = max(duckIn, 0.25)        // let the sound play at full volume first
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duckIn) { [weak self] in
            guard let self, self.current === job else { return }
            self.ducker.duck()
        }
    }

    /// notice: a cancel the user may not have meant (another key, Esc) says "בוטל" — once the pill was red.
    func stopRecording(cancel: Bool, notice: Bool = false) {
        guard let job = current, job.mode == .listen || recorder != nil else { return }
        current = nil
        menu?.setRecording(false)
        job.tStop = now()
        job.dur = job.tStop - job.t0
        job.cancelled = cancel || job.dur < Config.minSeconds
        // stop the mic FIRST, so a UI problem can never leave it recording. A kept dictation records a short
        // tail first, so its last word isn't cut. The sound comes back up only once the mic is closed:
        // the tail must not record the music at full volume.
        let done: (TakeOutput?) -> Void = { [weak self] out in
            self?.ducker.restore()
            self?.recorded(job, out)
        }
        if job.mode == .listen {
            stopListening(job, done: done)
        } else {
            recorder?.stop(save: !job.cancelled, after: job.cancelled ? 0 : Config.tail, done: done)
        }
        if job.cancelled {
            klog(String(format: "not sent — %@ after %.2fs", cancel ? "cancelled / short tap" : "too short", job.dur))
            pill.hide(owner: job)
            if notice, job.live, job.dur >= Config.minSeconds { showInfo("בוטל", owner: nil, secs: 1) }
        } else {
            startWatchdog(job)   // the pill stays red through the tail; "מתמלל…" comes once there is a voice to send
        }
    }

    private func recorded(_ job: Job, _ out: TakeOutput?) {
        if job.done { if let u = out?.url { try? FileManager.default.removeItem(at: u) }; return }
        if job.cancelled { return finish(job) }
        guard let out else { return fail(job, "המיקרופון לא זמין", "the recorder returned no audio") }
        job.file = out.url
        stats.mic = (job.readyMs, job.dur, out.seconds)
        klog(String(format: "mic ready %@ ms (%@) | held %.2fs | captured %.2fs + %.2fs tail | peak %.1f dB",
                    job.readyMs.map { String($0) } ?? "?",
                    "device start \(out.startMs) ms", job.dur, out.seconds, out.tail, out.peakDb))
        klog("loudness: \(out.loudness.summary)")
        if job.readyMs == nil {   // released before the mic woke up (first use after a long idle)
            finish(job)
            return showInfo("המיקרופון התעורר · אפשר לנסות שוב", owner: job, secs: 2.5)
        }
        if !out.loudness.hasVoice {
            finish(job)
            guard job.mode == .listen else { klog("not sent — no voice"); return showInfo("לא נשמע דיבור", owner: job) }
            // the permission was checked before the start: pure digital silence means nothing played
            let nothing = out.peakDb <= -119
            klog(nothing ? "not sent — the Mac played nothing" : "not sent — the Mac's sound was too quiet")
            return showInfo(nothing ? "שום דבר לא התנגן במחשב" : "השמע מהמחשב היה שקט מדי", owner: job, secs: 3)
        }
        if out.seconds < Config.minCaptured {
            klog("not sent — only \(String(format: "%.2f", out.seconds))s of audio")
            finish(job)
            return showInfo("קצר מדי · לא נשלח", owner: job)
        }
        guard let data = try? Data(contentsOf: out.url) else { return fail(job, "המיקרופון לא זמין", "cannot read the audio file") }
        try? FileManager.default.removeItem(at: out.url)
        job.file = nil
        if pill.owner === job { pill.show(.busy, owner: job) }   // not over a recording started during the tail
        guard data.count <= AudioFile.maxBytes else { finish(job); return showInfo("ארוך מדי לשליחה · עד \u{2066}25MB\u{2069}", owner: job, secs: 3) }
        job.audio = Recording(data: data, name: out.url.lastPathComponent, dur: job.dur, origin: job.origin)
        transcribe(job)
    }

    // MARK: - transcription

    private func transcribe(_ job: Job) {
        guard let audio = job.audio else { return }
        guard let key = Keychain.apiKey() else {
            keepUnsent(job)   // once the key is saved, the menu sends it
            finish(job)
            showError("חסר מפתח OpenAI", "Keychain item '\(Config.keychainService)' not found")
            return openKeyPlace()
        }
        job.stage = .stt
        if case .mac(let l) = audio.origin, !l.mic.isEmpty, job.micWords == nil {   // both at once, not one after the other
            let w = Later<String>()
            job.micWords = w
            Self.words(of: l.mic, key: key, done: w.set)
        }
        let tSend = now()
        OpenAI.transcribe(audio: audio.data, name: audio.name, key: key, seconds: audio.dur) { [weak self] result in
            guard let self else { return }
            let tStt = now() - tSend
            if job.done && !job.abandoned { return }
            switch result {
            case .failure(let e):
                if job.done { return }   // the watchdog gave up and already kept the recording
                if e.retry, job.tries == 0 {
                    job.tries += 1
                    klog("stt: \(e.detail) — sending again in 1s")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        if !job.done { self?.transcribe(job) }
                    }
                    return
                }
                self.keepUnsent(job)
                self.fail(job, "\(e.short) · שליחה חוזרת בחלון של \u{2066}Kol\u{2069}", e.detail)
            case .success(let text):
                job.audio = nil
                let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if raw.isEmpty {
                    klog(String(format: "stt returned no text (%.2fs)", tStt))
                    if !job.done { self.finish(job); self.showInfo("לא נשמע דיבור", owner: job) }
                    return
                }
                switch job.origin {
                case .mic: self.dictated(job, raw, key: key, tStt: tStt)
                case .file: self.fileDone(job, raw, tStt: tStt)
                case .mac(let l): self.macDone(job, raw, l, key: key, tStt: tStt)
                }
            }
        }
    }

    /// A dictation's words: פימו / snippet / cleanup, then into the app under the caret.
    private func dictated(_ job: Job, _ raw: String, key: String, tStt: Double) {
        job.stage = .cleanup
        let tc = now()
        polish(job, raw, key: key) { text, how in
            let replace = job.action == .command        // the result replaces the selected text
            let nothing = job.action != .dictate && how != "ok"   // פימו didn't manage: nothing goes in
            if job.done {   // the watchdog already gave up: never paste late, copy it
                if !nothing {
                    self.dropUnsent()   // it came after all: nothing is left to send again
                    Paster.copy(text)
                    self.keep(job, text, how)
                    self.showInfo("התוצאה הגיעה · הועתק, \u{2066}⌘V\u{2069} להדבקה", owner: nil, secs: 4)
                }
                return
            }
            self.finish(job)
            self.pill.hide(owner: job)
            if nothing {
                if job.action == .instruct, !Wake.alone(in: raw) {
                    Paster.copy(raw)   // what was said is not lost
                }
                self.showInfo(Self.wakeMiss(job, how), owner: nil, secs: 3.5)
            } else if let caught = self.tryCatcher {   // the wizard's first dictation: not pasted, not counted
                caught(text)
            } else {
                let style: InsertStyle = replace ? .replace : (job.action == .dictate && how != "snippet" ? .dictated : .exact)
                self.insert(text, as: style)
                self.keep(job, text, how)
                Usage.add(words: Usage.words(in: raw), seconds: job.dur)
            }
            self.clearError()   // a request went through: an older error is no longer current
            self.dropUnsent()   // and an older failed recording is no longer what the user wants
            let total = now() - job.tStop
            self.stats.latency = total
            klog(String(format: "audio %.1fs | stt %.2fs | %@ %.2fs (%@) | total after release %.2fs",
                        job.dur, tStt, job.label, now() - tc, how, total))
        }
    }

    // MARK: - an audio file (Finder's "Open With", a saved voice message)

    /// Never becomes `current`: a dictation can start while the file is on its way.
    /// auto: Kol noticed the file by itself. trash: throw the file away once it is text (the user's setting).
    func transcribeFile(_ url: URL, auto: Bool = false, trash: Bool = false) {
        guard AudioFile.isAccepted(url) else {
            return showInfo("אפשר לתמלל רק קובץ שמע", owner: nil, secs: 2.5)
        }
        let size = AudioFile.size(url)
        if size > AudioFile.maxBytes { return showInfo("הקובץ גדול מדי · עד \u{2066}25MB\u{2069}", owner: nil, secs: 3) }
        guard size > 0, let data = try? Data(contentsOf: url) else {
            return showError("לא הצלחתי לקרוא את הקובץ", "cannot read the audio file (\(size) bytes)")
        }
        let secs = AudioFile.seconds(url)
        let origin = Recording.Origin.file(auto: auto, trash: trash ? url : nil)
        let job = Job(.hold, origin: origin)
        job.readyMs = 0
        job.tStop = now()
        job.dur = secs ?? Double(data.count) / 4_000   // unknown: about 32 kbps
        job.audio = Recording(data: data, name: AudioFile.uploadName(url.pathExtension), dur: job.dur, origin: origin)
        klog(String(format: "file: .%@, %d KB, %@%@", url.pathExtension.lowercased(), data.count / 1024,
                    secs.map { String(format: "%.1fs", $0) } ?? "length unknown", auto ? ", noticed by Kol" : ""))
        startWatchdog(job)
        if current == nil { pill.show(.busy, text: "מתמלל הקלטה…", owner: job) }
        transcribe(job)
    }

    // MARK: - a new audio file in Downloads

    func newDownload(_ url: URL) {
        guard Config.downloads != .off else { return }
        let size = AudioFile.size(url)
        guard size <= AudioFile.maxBytes else { return klog("downloads: a new audio file over 25 MB — not offered") }
        let secs = AudioFile.seconds(url)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if Self.autoTranscribe(front: front, seconds: secs, bytes: size) {
            return transcribeFile(url, auto: true, trash: Config.downloads == .trash)
        }
        guard current == nil else { return klog("downloads: a new audio file during a dictation — not offered") }
        offer = (url, now() + Config.offerSecs)
        klog("downloads: a new audio file — offered")
        let len = secs.map { " (\u{2066}\(Self.clock($0))\u{2069})" } ?? ""
        showInfo("הקלטה חדשה\(len) · לחיצה על ⌥ ימני לתמלול", owner: nil, secs: Config.offerSecs)
    }

    /// Saved from a chat app, and short: it is a voice message to read now. Anything else waits for a tap.
    static func autoTranscribe(front: String, seconds: Double?, bytes: Int) -> Bool {
        guard Config.chatApps.contains(front) else { return false }
        if let seconds { return seconds <= Config.autoMaxSeconds }
        return bytes <= Config.autoMaxBytes
    }

    static func clock(_ secs: Double) -> String {
        let s = Int(secs.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func takeOffer() -> Bool {
        guard let o = offer else { return false }
        offer = nil
        guard now() < o.until else { return false }
        pill.hide()
        transcribeFile(o.url, trash: Config.downloads == .trash)
        return true
    }

    /// A file's words are read, not typed: never pasted, not in the history, not in the word counter.
    /// note: added to the card's title.
    func fileDone(_ job: Job, _ text: String, tStt: Double, note: String? = nil) {
        let (auto, trash) = job.origin.delivery
        if !job.done { finish(job) }
        pill.hide(owner: job)
        if !auto { Paster.copy(text) }
        if let trash {
            do { try FileManager.default.trashItem(at: trash, resultingItemURL: nil) }
            catch { klog("could not move the transcribed file to the Trash: \(error.localizedDescription)") }
        }
        clearError()
        klog(String(format: "file %.1fs | stt %.2fs | %d chars%@", job.dur, tStt, text.count, trash == nil ? "" : " | moved to the Trash"))
        card.show(text, title: "\(job.origin.isMac ? "מהמחשב" : "הקלטה") · \u{2066}\(Self.clock(job.dur))\u{2069}\(note.map { " · \($0)" } ?? "")",
                  copied: !auto)
    }

    /// The text that goes in. פימו anywhere → an instruction (on the selection, or on the rest of what was said);
    /// otherwise a saved snippet, or the words with only the "new line" layout (and only when asked for).
    /// done(text, how): how = ok / error / timeout / off / skipped / snippet / no-order / too-long.
    private func polish(_ job: Job, _ raw: String, key: String, done: @escaping (String, String) -> Void) {
        if Wake.mentioned(in: raw) {
            job.action = .instruct
            if pill.owner === job { pill.show(.busy, text: "\(Wake.name) עובד…", owner: job) }
            return Selection.read { selected in   // the keys are up by now: a ⌘C can't mix with them
                job.selection = selected
                if selected != nil { job.action = .command }
                guard !Wake.alone(in: raw) else { return done("", "no-order") }
                guard let selected else { return OpenAI.instruct(raw, key: key, done: done) }
                guard selected.count <= Config.commandMaxChars else { return done("", "too-long") }
                OpenAI.command(raw, on: selected, key: key, done: done)
            }
        }
        if let s = Snippets.match(raw) { return done(s.text, "snippet") }
        guard Config.cleanupEnabled else { return done(raw, "off") }
        guard OpenAI.needsCleanup(raw) else { return done(raw, "skipped") }
        OpenAI.cleanup(raw, key: key, done: done)
    }

    private static func wakeMiss(_ job: Job, _ how: String) -> String {
        switch how {
        case "no-order": "עם „\(Wake.name)” אומרים גם מה לעשות"
        case "too-long": "הטקסט המסומן ארוך מדי · עד \(Config.commandMaxChars) תווים"
        default: job.action == .command ? "\(Wake.name) לא הצליח · הטקסט לא השתנה"
                                        : "\(Wake.name) לא הצליח · מה שנאמר הועתק"
        }
    }

    /// Into the history, where the menu copies it back. An edited selection stays out (it is the user's own text,
    /// not a dictation), and so do snippets.
    private func keep(_ job: Job, _ text: String, _ how: String) {
        if job.action != .command, how != "snippet" { history.add(text) }
    }

    private func startWatchdog(_ job: Job) {
        let w = DispatchWorkItem { [weak self] in
            guard let self, !job.done else { return }
            job.abandoned = true
            if job.stage == .stt { self.keepUnsent(job) }   // the menu can send it again
            self.fail(job, job.stage == .record ? "המיקרופון לא הגיב"
                           : job.stage == .stt ? "לא התקבלה תשובה · שליחה חוזרת בחלון של \u{2066}Kol\u{2069}" : "לא התקבלה תשובה",
                      "watchdog: no result after release (stage: \(job.stage.rawValue))")
        }
        job.watchdog = w
        // a file can be long: room for OpenAI's slower answer (see the upload's timeout) and one more try
        let wait = job.origin.isMic ? Config.watchdog + job.dur * 0.15 : Config.fileWatchdog(job.dur)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
    }

    func finish(_ job: Job) {
        job.done = true
        job.watchdog?.cancel()
        job.watchdog = nil
        if let f = job.file { try? FileManager.default.removeItem(at: f); job.file = nil }
        job.audio = nil
    }

    func fail(_ job: Job, _ short: String, _ detail: String) {
        guard !job.done else { return }
        finish(job)
        showError(short, detail)   // replaces this job's pill in place
    }

    // MARK: - into the app

    /// A text field under the caret → paste (with a space in front when needed).
    /// Surely no text field → don't lose it: it stays on the clipboard for the user's own ⌘V.
    private func insert(_ result: String, as style: InsertStyle = .dictated) {
        let t = Target.inspect()
        var text = result
        if style == .dictated, Config.noChatPeriod, Config.chatApps.contains(t.app) { text = Spacing.withoutFinalPeriod(text) }
        if t.kind == .notText {
            Paster.copy(text)
            klog("target: \(t.kind.rawValue) (\(t.role)) — copied instead of pasted")
            return showInfo("אין כאן שדה טקסט · הועתק, \u{2066}⌘V\u{2069} להדבקה", owner: nil, secs: 3)
        }
        let lead = style == .replace ? "" : Spacing.lead(before: t.before, text: text)
        klog("target: \(t.kind.rawValue) (\(t.role))\(lead.isEmpty ? "" : " +space")")
        // Unclear target (not surely a text field): the ⌘V may land nowhere, so the result stays on the clipboard.
        Paster.paste(lead + text, restore: t.kind == .text)
    }

    // MARK: - a recording that didn't go out (RAM only, 5 minutes)

    private func keepUnsent(_ job: Job) {
        guard let a = job.audio else { return }
        unsent = a
        unsentExpiry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard self?.unsent != nil else { return }
            self?.unsent = nil
            klog("the unsent recording was deleted (5 minutes)")
        }
        unsentExpiry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Config.lastTTL, execute: w)
        klog(String(format: "kept the unsent recording (%.1fs) in RAM, to send again from the window", a.dur))
    }

    func dropUnsent() {
        unsent = nil
        unsentExpiry?.cancel()
        unsentExpiry = nil
    }

    /// From the window's warning bar, after a failed send: the same recording goes through the whole pipeline again.
    func resend() {
        guard let a = unsent, current == nil else { return }   // during a recording: try again after it
        dropUnsent()
        let job = Job(.hold, origin: a.origin)   // a file stays a file: its words are never pasted as a dictation
        job.readyMs = 0
        job.tStop = now()
        job.dur = a.dur
        job.audio = a
        klog("sending the kept recording again")
        startWatchdog(job)
        pill.show(.busy, owner: job)
        transcribe(job)
    }

    /// From the history page: a normal copy (it stays on the clipboard), the user pastes with ⌘V.
    func copyFromHistory(_ text: String) {
        Paster.copy(text)
        showInfo("הועתק · \u{2066}⌘V\u{2069} להדבקה", owner: nil, secs: 2)
    }
}

import Cocoa

/// "What the Mac plays" (Right ⌥ + Right ⌘): the Mac's own sound is the text. The user may talk while it listens;
/// what they say is an instruction only if it says פימו ("פימו, תסכם"), like a dictation. Both are recorded apart:
/// the Mac's sound from the system (`SystemAudio`), the user from the mic. Holding Right ⌥, saying it, then pressing
/// Right ⌘ works too: the mic goes on as the listening's own. The mic also hears the speakers: the model keeps only
/// the user's own words.
extension Controller {

    /// Right ⌥ ends it, Esc cancels. No lowered volume, no ready sound. nil: not started (yet).
    /// micRunning: the mic already records (a hold handed over): it goes on as this take's.
    @discardableResult
    func startListening(micRunning: Bool = false) -> Job? {
        guard current == nil else { return nil }
        guard SystemAudio.isAvailable else { showInfo("צריך \u{2066}macOS 14.2\u{2069} ומעלה", owner: nil, secs: 3); return nil }
        switch AudioCapturePermission.status {
        case .granted: break
        case .denied:
            klog("system audio: permission denied — opening System Settings")
            showError("אין הרשאה לשמע של המחשב · נפתחות ההגדרות", "System audio recording permission denied")
            AudioCapturePermission.openSettings()
            return nil
        case .unknown:   // macOS asks now; the take starts only after a yes
            klog("system audio: asking for permission")
            AudioCapturePermission.request { [weak self] ok in
                klog("system audio: permission \(ok ? "granted" : "denied")")
                if ok { self?.startListening() } else {
                    self?.showError("אין הרשאה לשמע של המחשב", "System audio recording permission denied at the prompt")
                }
            }
            return nil
        }
        let job = Job(.listen, origin: .mac(Recording.Listening()))
        current = job
        OpenAI.warmUp()
        pill.levelSource = { [weak self] in self?.systemAudio.level ?? 0 }
        menu?.setRecording(true)
        pill.show(.warming, owner: job)
        klog("listening to the Mac")
        systemAudio.start(onReady: { [weak self] ms in
            guard let self, job.tStop == 0 else { return }
            job.readyMs = ms
            job.live = true
            if self.current === job, self.pill.owner === job { self.pill.show(.listen, owner: job) }
        }, onError: { [weak self] msg in
            guard let self, !job.done else { return }
            if self.current === job { self.current = nil; self.menu?.setRecording(false) }
            if job.micOn { self.recorder?.stop(save: false) { _ in } }
            self.fail(job, "לא הצלחתי להקשיב למחשב", "system audio: \(msg)")
        })
        if let recorder {   // the user's voice, for an instruction (sent only if they spoke)
            job.micOn = true
            if !micRunning { recorder.start(onReady: { _ in }, onError: { msg in klog("listen: the mic didn't open: \(msg)") }) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Config.listenMaxSeconds) { [weak self] in
            if self?.current === job { self?.stopRecording(cancel: false) }   // the upload must stay under 25 MB
        }
        return job
    }

    /// Right ⌘ during a hold that already has words: they are the instruction for what the Mac will play.
    /// The mic just goes on recording, as the listening's own mic: no gap, nothing to join.
    func handOver(_ hold: Job) {
        guard SystemAudio.isAvailable, AudioCapturePermission.status == .granted else {
            stopRecording(cancel: true)   // the first time macOS asks now; the words before it are not kept
            startListening()
            return
        }
        current = nil
        finish(hold)
        pill.hide(owner: hold)
        ducker.restore()
        klog("listen: what was said before Right ⌘ is the instruction")
        if startListening(micRunning: true) == nil { recorder?.stop(save: false) { _ in } }
    }

    /// Both takes end together; done gets the Mac's.
    func stopListening(_ job: Job, done: @escaping (TakeOutput?) -> Void) {
        let g = DispatchGroup()
        var mac: TakeOutput?
        g.enter()
        systemAudio.stop(save: !job.cancelled) { mac = $0; g.leave() }
        if job.micOn, let recorder {
            g.enter()
            recorder.stop(save: !job.cancelled) { out in
                if let out, let r = Self.voice(out), case .mac(var l) = job.origin { l.mic.append(r); job.origin = .mac(l) }
                g.leave()
            }
        }
        g.notify(queue: .main) { done(mac) }
    }

    /// A mic take into RAM, only if somebody spoke in it. The file goes either way.
    private static func voice(_ out: TakeOutput) -> Recording? {
        defer { try? FileManager.default.removeItem(at: out.url) }
        guard out.loudness.hasVoice, out.seconds >= Config.minCaptured, let d = try? Data(contentsOf: out.url) else { return nil }
        return Recording(data: d, name: out.url.lastPathComponent, dur: out.seconds)
    }

    /// The Mac's words are in. With no instruction they are shown as they are; otherwise the instruction is done to them.
    func macDone(_ job: Job, _ raw: String, _ l: Recording.Listening, key: String, tStt: Double) {
        guard !l.mic.isEmpty else { return fileDone(job, raw, tStt: tStt) }
        job.stage = .cleanup
        if current == nil, !job.done { pill.show(.busy, text: "\(Wake.name) עובד…", owner: job) }

        let apply = { [weak self] (own: String) in
            guard let self else { return }
            let order = own.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !order.isEmpty else { return self.fileDone(job, raw, tStt: tStt) }
            let t = now()
            OpenAI.command(order, on: raw, key: key, timeout: Config.commandTimeout + Double(raw.count) / 150) { text, how in
                klog(String(format: "listen: instruction %.2fs (%@)", now() - t, how))
                if how == "ok", !text.isEmpty {
                    self.fileDone(job, text, tStt: tStt, note: "לפי ההוראה")
                } else {
                    self.fileDone(job, raw, tStt: tStt, note: "ההוראה לא הצליחה")
                }
            }
        }
        guard let heard = job.micWords else { return apply("") }   // started with the Mac's transcription
        heard.wait { said in
            if said.isEmpty { return apply("") }
            guard Wake.mentioned(in: said) else { klog("listen: the mic's words don't say the name — no instruction"); return apply("") }
            OpenAI.ownWords(mic: said, mac: raw, key: key, done: apply)
        }
    }

    /// The mic takes, transcribed together, in order. A failed one is left out. done on main.
    static func words(of takes: [Recording], key: String, done: @escaping (String) -> Void) {
        guard !takes.isEmpty else { return done("") }
        var texts = [String](repeating: "", count: takes.count)
        let g = DispatchGroup()
        for (i, r) in takes.enumerated() {
            g.enter()
            OpenAI.transcribe(audio: r.data, name: r.name, key: key, seconds: r.dur) { result in
                if case .success(let t) = result { texts[i] = t.trimmingCharacters(in: .whitespacesAndNewlines) }
                g.leave()
            }
        }
        g.notify(queue: .main) { done(texts.filter { !$0.isEmpty }.joined(separator: " ")) }
    }
}

/// A value that arrives later, on main: wait runs at once if it is in, or when it comes.
final class Later<T> {
    private var value: T?
    private var waiting: [(T) -> Void] = []
    func set(_ v: T) { value = v; waiting.forEach { $0(v) }; waiting = [] }
    func wait(_ f: @escaping (T) -> Void) { if let value { f(value) } else { waiting.append(f) } }
}

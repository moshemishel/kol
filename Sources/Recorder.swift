import AVFoundation

/// The microphone, feeding a `Take` (which writes the file). The mic opens on key-down and closes after the
/// release, so the orange dot is off between dictations. Engine control runs on its own queue: a slow device
/// never blocks the keyboard tap or the UI.
///
/// Release keeps recording a short tail (see stop): the input arrives in ~0.1s chunks, and closing the engine
/// drops the chunk not yet delivered — the very end of the last word.
final class Recorder {
    private let engine = AVAudioEngine()
    private let ctl = DispatchQueue(label: "kol.rec.ctl")   // start / stop; owns the two flags below
    private let io = DispatchQueue(label: "kol.rec.io")     // file writes; owns `take` and `startMs`
    private var engineOn = false     // tap installed and engine started
    private var recording = false    // between start() and stop()

    private var take: Take?          // the recording being written; nil between dictations
    private var startMs = 0          // how long opening the device took

    private let meter = LevelMeter()
    /// RMS of the latest audio buffer (0…1), for the pill's level bars. Safe from any thread.
    var level: Float { meter.value }

    init() {
        ctl.async { _ = self.engine.inputNode; self.engine.prepare() }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: nil) { [weak self] _ in
            self?.ctl.async {
                guard let self else { return }
                klog("audio device changed")
                if !self.engineOn { self.engine.prepare() }
            }
        }
    }

    // MARK: - public

    /// onReady(ms): the first audio buffer arrived — speech from here on is captured.
    func start(onReady: @escaping (Int) -> Void, onError: @escaping (String) -> Void) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        ctl.async {
            guard !self.recording else { return }
            do {
                try self.begin(t0: t0, onReady: onReady)
                self.recording = true
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { onError(msg) }
            }
        }
    }

    /// Ends the recording `tail` seconds from now (0 = right away, e.g. a cancel: nothing is sent).
    /// done(nil) when cancelled or nothing was recorded. Always called exactly once, on main.
    func stop(save: Bool, after tail: TimeInterval = 0, done: @escaping (TakeOutput?) -> Void) {
        ctl.async {
            let atRelease = self.io.sync { self.take?.frames ?? 0 }   // after every chunk delivered so far
            if save, tail > 0, self.engineOn, self.engine.isRunning {
                // Blocks this control queue only, on purpose: a press during the tail waits here and then
                // starts a fresh recording, instead of finding this one still running. The audio itself keeps
                // flowing to the file meanwhile (audio thread → io queue).
                Thread.sleep(forTimeInterval: tail)
            }
            self.meter.set(0)
            self.recording = false
            self.closeMic()                       // mic released → orange dot off
            self.io.async {
                let take = self.take
                self.take = nil
                let out = take?.finish(save: save, release: atRelease, startMs: self.startMs)
                DispatchQueue.main.async { done(out) }
            }
        }
    }

    /// Audio from now until `secs` later is not used to decide "silence" (our own ready sound).
    func ignorePeak(for secs: Double) {
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(secs * 1e9)
        io.async { self.take?.quietUntil = until }
    }

    // MARK: - internals (ctl queue)

    /// The file comes first, so the very first buffer lands in it.
    private func begin(t0: UInt64, onReady: @escaping (Int) -> Void) throws {
        if engineOn { closeMic() }
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw AudioFailure(msg: "no input device") }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: fmt.sampleRate,
                                       channels: 1, interleaved: false) else { throw AudioFailure(msg: "audio format") }
        let take = try Take(rate: fmt.sampleRate, t0: t0, onFirst: onReady)
        io.sync { self.take = take }
        let tEngine = DispatchTime.now().uptimeNanoseconds
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in self?.ingest(buf, mono) }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            io.sync { _ = take.finish(save: false); self.take = nil }
            throw error
        }
        engineOn = true
        let ms = Int((DispatchTime.now().uptimeNanoseconds - tEngine) / 1_000_000)
        io.sync { startMs = ms }
    }

    private func closeMic() {
        guard engineOn else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engineOn = false
        engine.prepare()                          // ready for the next start
    }

    /// Audio thread: copy channel 0 to mono, measure the level, hand the rest to the io queue.
    private func ingest(_ buf: AVAudioPCMBuffer, _ mono: AVAudioFormat) {
        guard let src = buf.floatChannelData?[0],
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buf.frameLength),
              let dst = out.floatChannelData?[0] else { return }
        let n = Int(buf.frameLength)
        out.frameLength = buf.frameLength
        var ss: Float = 0
        for i in 0..<n { let v = src[i]; dst[i] = v; ss += v * v }
        meter.set(n > 0 ? (ss / Float(n)).squareRoot() : 0)
        io.async { self.take?.write(out, at: DispatchTime.now().uptimeNanoseconds) }
    }
}

/// How long the recording was loud, in 20 ms windows. The peak alone lets one click pass for speech: a click
/// is over in a moment, a spoken word fills many windows. Decides "silence"; numbers only, never audio.
struct Loudness {
    static let window = 0.02
    private(set) var db: [Float] = []   // each window's RMS, in dB
    private var restSS: Float = 0, restN = 0   // a window can span buffers

    /// A window can span several buffers: the Mac's own sound comes in 512-frame buffers, shorter than one
    /// 20 ms window (960 frames). Until 2026-12-06 a leftover was dropped, so that sound measured as silence.
    mutating func add(_ p: UnsafePointer<Float>, count: Int, rate: Double) {
        let w = max(1, Int(rate * Loudness.window))
        for k in 0..<count {
            restSS += p[k] * p[k]
            restN += 1
            if restN == w {
                db.append(restSS > 0 ? max(-120, 10 * log10(restSS / Float(w))) : -120)
                restSS = 0
                restN = 0
            }
        }
    }

    /// Somebody spoke (or the room is loud): worth sending.
    var hasVoice: Bool { db.filter { $0 > Config.voiceDb }.count >= Config.minVoiceWindows }

    /// Seconds above the level, all together.
    func seconds(above level: Float) -> Double { Double(db.filter { $0 > level }.count) * Loudness.window }

    /// The room's own noise: the level of the quiet tenth of the windows.
    var floor: Float { db.isEmpty ? -120 : db.sorted()[db.count / 10] }

    /// For the log: the room's noise, then the time above each level.
    var summary: String {
        let parts = [-50, -45, -40, -35, -30].map { String(format: "%d: %.2fs", $0, seconds(above: Float($0))) }
        return String(format: "noise %.0f dB | above ", floor) + parts.joined(separator: ", ")
    }
}

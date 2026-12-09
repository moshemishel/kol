import AVFoundation

/// The microphone, feeding a `Take` (which writes the file). It opens on key-down and closes after the release, so the
/// orange dot is off between dictations. Engine control runs on its own queue: a slow device never blocks the
/// keyboard tap or the UI. Callers check the permission first (Permissions); the engine is first touched in `warmUp`.
///
/// Release keeps recording a short tail (see stop): the input arrives in 0.1s chunks (4800 frames at 48 kHz) whatever
/// buffer size is asked for, and closing the engine drops the chunk not yet delivered — the very end of the last word.
///
/// A device change while opening is part of opening: starting a Bluetooth input (AirPods) changes the configuration
/// by itself. In the first `Tuning.deviceSettle` seconds it is ignored, and an engine it stopped is started once more,
/// converting to the take's rate if the new device's differs. A change later ends the take with what it has.
final class Microphone {
    private let engine = AVAudioEngine()
    private let ctl = DispatchQueue(label: "kol.mic.ctl")   // start / stop; owns the flags below
    private let io = DispatchQueue(label: "kol.mic.io")     // file writes; owns `take` and `startMs`
    private var prepared = false
    private var engineOn = false     // tap installed and engine started
    private var recording = false    // between start() and stop()
    private var begunAt = 0.0        // uptime of the last start: device changes soon after it are part of opening
    private var restarted = false    // the one restart while opening was used
    private var onInterrupted: (() -> Void)?

    private var take: Take?          // the recording being written; nil between dictations
    private var startMs = 0          // how long opening the device took

    private let meter = LevelMeter()
    /// RMS of the latest audio buffer (0…1), for the pill's level bars. Safe from any thread.
    var level: Float { meter.value }

    init() {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: nil) { [weak self] _ in self?.ctl.async { self?.deviceChanged() } }
    }

    /// Readies the engine, so the first dictation opens faster. Only once the microphone is allowed.
    func warmUp() {
        ctl.async {
            guard !self.prepared else { return }
            self.prepared = true
            _ = self.engine.inputNode
            self.engine.prepare()
        }
    }

    /// onReady(ms): the first audio buffer arrived — speech from here on is captured. onInterrupted: the input device
    /// changed under the recording: the engine stopped, the caller ends the take. All three on main.
    func start(onReady: @escaping (Int) -> Void, onError: @escaping (String) -> Void,
               onInterrupted: @escaping () -> Void) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        ctl.async {
            guard !self.recording else { return }
            do {
                try self.begin(t0: t0, onReady: onReady)
                self.recording = true
                self.onInterrupted = onInterrupted
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { onError(msg) }
            }
        }
    }

    /// Ends the recording `tail` seconds from now (0 = right away, e.g. a cancel: nothing is sent).
    /// done(nil) when not saved or nothing was recorded. Always called exactly once, on main.
    func stop(save: Bool, after tail: TimeInterval = 0, done: @escaping (TakeOutput?) -> Void) {
        ctl.async {
            let atRelease = self.io.sync { self.take?.frames ?? 0 }   // after every chunk delivered so far
            if save, tail > 0, self.engineOn, self.engine.isRunning {
                // Blocks this control queue only, on purpose: a press during the tail waits here and then starts a
                // fresh recording, instead of finding this one still running. The audio keeps flowing to the file
                // meanwhile (audio thread → io queue).
                Thread.sleep(forTimeInterval: tail)
            }
            self.meter.set(0)
            self.recording = false
            self.onInterrupted = nil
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
    func ignoreSound(for secs: Double) {
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(secs * 1e9)
        io.async { self.take?.quietUntil = until }
    }

    // MARK: - internals (ctl queue)

    /// The file comes first, so the very first buffer lands in it.
    private func begin(t0: UInt64, onReady: @escaping (Int) -> Void) throws {
        if engineOn { closeMic() }
        prepared = true
        let rate = engine.inputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0 else { throw AudioFailure(msg: "no input device") }
        let take = try Take(rate: rate, t0: t0, onFirst: onReady)
        io.sync { self.take = take }
        let tEngine = DispatchTime.now().uptimeNanoseconds
        do {
            try installTap(writingAt: rate)
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            io.sync { _ = take.finish(save: false); self.take = nil }
            throw error
        }
        engineOn = true
        begunAt = now()
        restarted = false
        let ms = Int((DispatchTime.now().uptimeNanoseconds - tEngine) / 1_000_000)
        io.sync { startMs = ms }
    }

    /// The input as it is now, into the take at its rate.
    private func installTap(writingAt rate: Double) throws {
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw AudioFailure(msg: "no input device") }
        let feed = try Feed(from: fmt, to: rate)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            self?.ingest(buf, feed, at: DispatchTime.now().uptimeNanoseconds)
        }
    }

    private func closeMic() {
        guard engineOn else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engineOn = false
        engine.prepare()                          // ready for the next start
    }

    /// The input or output hardware changed. While opening, it is part of opening (a Bluetooth input reconfigures
    /// itself as it starts): an engine it stopped is started again, once. Later, the engine stops itself and the rest
    /// of the take would silently never arrive: the caller is told, so the take is ended and the user told.
    private func deviceChanged() {
        guard recording else {
            klog("audio device changed")
            if !engineOn, prepared { engine.prepare() }
            return
        }
        let opening = now() - begunAt < Tuning.deviceSettle
        klog("audio device changed during a recording\(opening ? ", while opening" : "")")
        guard !engine.isRunning else { return }
        if opening, !restarted, restart() { return }
        guard let cb = onInterrupted else { return }
        onInterrupted = nil
        DispatchQueue.main.async { cb() }
    }

    /// The engine again, with the tap on the current device; the take goes on in the same file.
    private func restart() -> Bool {
        restarted = true
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        guard let rate = io.sync(execute: { take?.rate }) else { return false }
        do {
            try installTap(writingAt: rate)
            engine.prepare()
            try engine.start()
            klog("mic: started again after the device changed while opening")
            return true
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            klog("mic: could not start again after the device changed (\((error as NSError).code))")
            return false
        }
    }

    /// Audio thread: one mono buffer at the take's rate, its level, then the io queue writes it.
    /// t: the moment it arrived, read here — not when the io queue gets to it.
    private func ingest(_ buf: AVAudioPCMBuffer, _ feed: Feed, at t: UInt64) {
        guard let out = feed.convert(buf), let d = out.floatChannelData?[0] else { return }
        let n = Int(out.frameLength)
        var ss: Float = 0
        for i in 0..<n { ss += d[i] * d[i] }
        meter.set(n > 0 ? (ss / Float(n)).squareRoot() : 0)
        io.async { self.take?.write(out, at: t) }
    }

    /// Channel 0 of the input, as mono Float32 at the take's rate (resampled only after a device change mid-opening).
    private final class Feed {
        private let mono: AVAudioFormat
        private let converter: AVAudioConverter?
        private let target: AVAudioFormat

        init(from input: AVAudioFormat, to rate: Double) throws {
            guard let m = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: input.sampleRate, channels: 1, interleaved: false),
                  let t = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
            else { throw AudioFailure(msg: "audio format") }
            mono = m
            target = t
            converter = input.sampleRate == rate ? nil : AVAudioConverter(from: m, to: t)
            if input.sampleRate != rate, converter == nil { throw AudioFailure(msg: "audio converter") }
        }

        func convert(_ buf: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
            guard let src = buf.floatChannelData?[0],
                  let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buf.frameLength),
                  let dst = out.floatChannelData?[0] else { return nil }
            out.frameLength = buf.frameLength
            dst.update(from: src, count: Int(buf.frameLength))
            guard let converter else { return out }
            let capacity = AVAudioFrameCount(Double(out.frameLength) * target.sampleRate / mono.sampleRate) + 16
            guard let res = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
            var given = false
            var err: NSError?
            converter.convert(to: res, error: &err) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return out
            }
            return err == nil ? res : nil
        }
    }
}

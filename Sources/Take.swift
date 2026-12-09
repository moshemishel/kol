import AVFoundation

/// One recording being written: mono Float32 buffers in → a temporary m4a (or wav), with its peak and loudness.
/// It doesn't know where the sound comes from: the mic and the Mac's own sound feed it the same way.
/// Not thread-safe on purpose: its owner calls it from one serial queue only.
final class Take {
    let url: URL
    let rate: Double
    private var file: AVAudioFile?
    private(set) var frames: AVAudioFramePosition = 0
    private(set) var loudness = Loudness()
    private var peak: Float = 0
    private var writeFailed = false
    private let t0: UInt64
    private var onFirst: ((Int) -> Void)?   // nil once called
    var quietUntil: UInt64 = 0              // sound before this (our own ready sound) doesn't count as speech

    /// t0: the press (uptime ns). onFirst(ms): called on main with the first buffer — speech from here on is kept.
    /// rate: fixed for the take; a source at another rate converts before it writes (Microphone.Feed).
    init(rate: Double, t0: UInt64, onFirst: ((Int) -> Void)?) throws {
        (file, url) = try Take.makeFile(rate: rate)
        self.rate = rate
        self.t0 = t0
        self.onFirst = onFirst
    }

    /// t: when the buffer arrived (uptime ns), read on the audio thread — not when this queue got to it.
    func write(_ buf: AVAudioPCMBuffer, at t: UInt64) {
        guard let file else { return }
        if let cb = onFirst {
            onFirst = nil
            let ms = Int((t &- t0) / 1_000_000)
            DispatchQueue.main.async { cb(ms) }
        }
        do { try file.write(from: buf) } catch {
            if !writeFailed { klog("audio write failed: \((error as NSError).domain) \((error as NSError).code)") }
            writeFailed = true   // a file with a hole in it is not the recording: it is never sent
        }
        let n = Int(buf.frameLength)
        frames += AVAudioFramePosition(n)
        guard t >= quietUntil, let d = buf.floatChannelData?[0] else { return }
        for i in 0..<n { peak = max(peak, abs(d[i])) }
        loudness.add(d, count: n, rate: rate)
    }

    var peakDb: Double { peak > 0 ? 20 * log10(Double(peak)) : -120 }

    /// Ends the take; nothing is written after this (releasing the writer closes the m4a). save: its file and numbers —
    /// release: the frame count when the key came up, the rest is the tail. Not saved: the file goes now.
    func finish(save: Bool, release: AVAudioFramePosition? = nil, startMs: Int = 0) -> TakeOutput? {
        file = nil
        onFirst = nil
        guard save else { try? FileManager.default.removeItem(at: url); return nil }
        let at = release ?? frames
        return TakeOutput(url: url, seconds: Double(at) / rate, tail: Double(frames - at) / rate, peakDb: peakDb,
                          loudness: loudness, startMs: startMs, damaged: writeFailed)
    }

    /// Recordings left on disk: by a crash or a forced quit (at launch, after the one-Kol-at-a-time check: another Kol
    /// could be writing one), or by a quit mid-recording (at the quit). The user's voice must not stay on disk.
    static func sweepLeftovers(in dir: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        let left = names.filter { $0.hasPrefix(prefix) && ($0.hasSuffix(".m4a") || $0.hasSuffix(".wav")) }
        left.forEach { try? fm.removeItem(at: dir.appendingPathComponent($0)) }
        if !left.isEmpty { klog("deleted \(left.count) recording(s) left by an earlier run") }
    }

    private static let prefix = "kol-"

    /// AAC in an m4a (small upload); plain WAV if the encoder refuses this sample rate.
    private static func makeFile(rate: Double) throws -> (AVAudioFile, URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString)
        let m4a = base.appendingPathExtension("m4a")
        let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                  AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000]
        if let f = try? AVAudioFile(forWriting: m4a, settings: aac, commonFormat: .pcmFormatFloat32, interleaved: false) {
            return (f, m4a)
        }
        try? FileManager.default.removeItem(at: m4a)
        let wav = base.appendingPathExtension("wav")
        let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                  AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        return (try AVAudioFile(forWriting: wav, settings: pcm, commonFormat: .pcmFormatFloat32, interleaved: false), wav)
    }
}

/// A finished take, as the flows read it. tail / startMs are the mic's (0 for the Mac's sound).
struct TakeOutput {
    /// Whether it is worth sending. Never sent: a take stopped before its device opened, a file with a hole in it,
    /// silence, or too little audio — the transcriber invents words from those.
    enum Verdict: Equatable { case send, neverOpened, damaged, silent, tooShort }

    let url: URL
    let seconds: Double
    var tail = 0.0
    let peakDb: Double
    let loudness: Loudness
    var startMs = 0
    var damaged = false   // a write failed: the file is not the whole recording

    /// opened: audio arrived before the take stopped.
    func verdict(opened: Bool) -> Verdict {
        guard opened else { return .neverOpened }
        guard !damaged else { return .damaged }
        guard loudness.hasVoice else { return .silent }
        guard seconds >= Tuning.minCaptured else { return .tooShort }
        return .send
    }

    /// The audio, into RAM; the file is deleted either way.
    func read() -> Data? {
        defer { discard() }
        return try? Data(contentsOf: url)
    }

    func discard() { try? FileManager.default.removeItem(at: url) }

    /// "audio.m4a" / "audio.wav": the name the upload goes out with (it tells OpenAI the type).
    var uploadName: String { "audio." + url.pathExtension }
}

struct AudioFailure: LocalizedError { let msg: String; var errorDescription: String? { msg } }

/// The latest audio level (RMS 0…1) for the pill's bars: set on an audio thread, read by the UI.
final class LevelMeter {
    private let lock = NSLock()
    private var v: Float = 0
    var value: Float { lock.lock(); defer { lock.unlock() }; return v }
    func set(_ x: Float) { lock.lock(); v = x; lock.unlock() }
}

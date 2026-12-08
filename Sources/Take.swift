import AVFoundation

/// A finished recording, as the dictation reads it. tail / startMs are the mic's (0 for the Mac's sound).
struct TakeOutput {
    let url: URL; let seconds: Double; var tail = 0.0; let peakDb: Double; let loudness: Loudness
    var startMs = 0
}

struct AudioFailure: LocalizedError { let msg: String; var errorDescription: String? { msg } }

/// The latest audio level (RMS 0…1) for the pill's bars: set on an audio thread, read by the UI.
final class LevelMeter {
    private let lock = NSLock()
    private var v: Float = 0
    var value: Float { lock.lock(); defer { lock.unlock() }; return v }
    func set(_ x: Float) { lock.lock(); v = x; lock.unlock() }
}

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
    private let t0: UInt64
    private var onFirst: ((Int) -> Void)?   // nil once called
    var quietUntil: UInt64 = 0   // sound before this (our own ready sound) doesn't count as speech

    /// t0: the press (uptime ns). onFirst(ms): called on main with the first buffer — speech from here on is kept.
    init(rate: Double, t0: UInt64, onFirst: ((Int) -> Void)?) throws {
        (file, url) = try Take.makeFile(rate: rate)
        self.rate = rate
        self.t0 = t0
        self.onFirst = onFirst
    }

    /// t: when the buffer arrived (uptime ns).
    func write(_ buf: AVAudioPCMBuffer, at t: UInt64) {
        guard let file else { return }
        if let cb = onFirst {
            onFirst = nil
            let ms = Int((t &- t0) / 1_000_000)
            DispatchQueue.main.async { cb(ms) }
        }
        do { try file.write(from: buf) } catch { klog("audio write failed: \(error.localizedDescription)") }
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
                          loudness: loudness, startMs: startMs)
    }

    /// AAC in an m4a (small upload); plain WAV if the encoder refuses this sample rate.
    private static func makeFile(rate: Double) throws -> (AVAudioFile, URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("kol-\(UUID().uuidString)")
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

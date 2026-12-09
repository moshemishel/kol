import Foundation

/// How long a recording was loud, in 20 ms windows. Decides "silence"; numbers only, never audio.
/// The peak alone lets one click pass for speech: a click is over in a moment, a spoken word fills many windows.
struct Loudness {
    static let window = 0.02
    private(set) var db: [Float] = []           // each window's RMS, in dB
    private var restSS: Float = 0, restN = 0    // the window still filling

    /// A window can span several buffers: the Mac's own sound comes in 512-frame buffers, shorter than one 20 ms
    /// window (960 frames). Dropping the leftover made loud Mac sound (peak -6 dB) measure as silence (2026-12-06).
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
    var hasVoice: Bool { db.filter { $0 > Tuning.voiceDb }.count >= Tuning.minVoiceWindows }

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

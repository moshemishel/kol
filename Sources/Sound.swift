import Cocoa

/// The "you can talk" sound: a soft marimba-like knock, synthesized once in memory (no sound file).
/// A struck bar: a 2ms attack, then an exponential decay; the 4th partial gives the wooden colour.
enum ReadySound {
    private static let rate = 48_000
    private static let pitch = 660.0                        // Hz
    private static let length = 0.18                        // seconds
    private static let decay = 0.045                        // seconds to fall to ~37%
    private static let partials: [(Double, Double)] = [(1, 1.0), (4, 0.25)]   // (harmonic, strength)

    private static let sound: NSSound? = NSSound(data: wav())

    static func play() {
        sound?.stop()
        sound?.play()
    }

    private static func wav() -> Data {
        let n = Int(Double(rate) * length)
        var pcm = Data(capacity: n * 2)
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            let env = min(1, t / 0.002) * exp(-t / decay)
            let v = partials.reduce(0.0) { $0 + $1.1 * sin(2 * .pi * pitch * $1.0 * t) }
            let s = Int16(max(-1, min(1, Config.readySoundLevel * env * v)) * 32767)
            withUnsafeBytes(of: s.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)       // PCM, mono
        u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)                    // 16-bit
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }
}

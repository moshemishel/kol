import CoreAudio
import Foundation

/// Lowers the Mac's sound (music, videos) while you dictate, and brings it back after.
///  • the volume glides down to 30% of where it was — no jump
///  • if you change the volume yourself meanwhile, yours wins: nothing is put back (a read-back differing by ≥ 0.03)
///  • while the sound is down, a note says so (device, from, to). If Kol quits or crashes, or the device disconnects
///    before the sound is back, the next launch / dictation puts it back — on that same device only, and only if
///    nobody touched its volume since.
@MainActor final class Ducker {
    private var saved: (device: AudioDeviceID, volume: Float32)?
    private var lastSet: Float32 = 0      // what the device reported after our last change
    private var gen = 0

    func duck() {
        Ducker.recover()                                          // a note left from a device that was away
        guard Prefs.shared.lowerVolume, saved == nil, let dev = AudioHW.defaultOutput(), AudioHW.canSetVolume(dev),
              !AudioHW.isMuted(dev), let v = AudioHW.volume(dev), v > 0.02 else { return }
        let target = v * Tuning.duckLevel
        saved = (dev, v)
        lastSet = v
        if let uid = AudioHW.uid(dev) { Prefs.shared.duckNote = .init(device: uid, from: Double(v), to: Double(target)) }
        glide(dev, from: v, to: target)
    }

    /// immediately: set at once, for quitting (scheduled steps would never run).
    func restore(immediately: Bool = false) {
        guard let s = saved else { return }
        saved = nil
        gen += 1                                                  // stops a glide still on its way down
        guard let now = AudioHW.volume(s.device) else { return }  // device gone: the note stays for later
        guard abs(now - lastSet) < 0.03 else { Prefs.shared.duckNote = nil; return }   // you changed it: keep yours
        if immediately {
            _ = AudioHW.setVolume(s.device, s.volume)
            Prefs.shared.duckNote = nil
        } else {
            glide(s.device, from: now, to: s.volume) { Prefs.shared.duckNote = nil }
        }
    }

    /// Puts back a volume that a quit, a crash or a disconnect left lowered.
    static func recover() {
        guard let n = Prefs.shared.duckNote, let dev = AudioHW.device(uid: n.device) else { return }   // away: later
        Prefs.shared.duckNote = nil
        guard let now = AudioHW.volume(dev), abs(Double(now) - n.to) < 0.03 else { return }   // changed since: leave it
        if AudioHW.setVolume(dev, Float32(n.from)) { klog("volume put back after an interrupted dictation") }
    }

    /// 6 steps over ~120ms. A newer glide (or restore) cancels the remaining steps.
    private func glide(_ dev: AudioDeviceID, from a: Float32, to b: Float32, then done: (() -> Void)? = nil) {
        gen += 1
        let g = gen
        let steps = 6
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.02) { [weak self] in
                guard let self, self.gen == g else { return }
                let v = a + (b - a) * Float32(i) / Float32(steps)
                if AudioHW.setVolume(dev, v) { self.lastSet = AudioHW.volume(dev) ?? v }   // devices round to their own steps
                if i == steps { done?() }
            }
        }
    }
}

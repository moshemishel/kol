import AudioToolbox
import CoreAudio
import Foundation

/// Lowers the Mac's sound (music, videos) while you dictate, and brings it back after.
///  • the volume glides down to 30% of where it was — no jump
///  • if you change the volume yourself meanwhile, yours wins: nothing is put back
///  • while the sound is down, a note on disk says so (device, from, to). If Kol quits or crashes,
///    or the device disconnects before the sound is back, the next launch / dictation puts it back —
///    on that same device only, and only if nobody touched its volume since.
final class Ducker {
    private var saved: (device: AudioDeviceID, volume: Float32)?
    private var lastSet: Float32 = 0      // what the device reported after our last change
    private var gen = 0
    private static let noteKey = "duckNote"

    func duck() {
        Ducker.recover()                                          // a note left from a device that was away
        guard Config.duckEnabled, saved == nil, let dev = AudioHW.defaultOutput(), Ducker.canSet(dev),
              !Ducker.isMuted(dev), let v = Ducker.volume(dev), v > 0.02 else { return }
        let target = v * Config.duckLevel
        saved = (dev, v)
        lastSet = v
        Ducker.writeNote(dev, from: v, to: target)
        glide(dev, from: v, to: target)
    }

    /// immediately: set at once, for quitting (scheduled steps would never run).
    func restore(immediately: Bool = false) {
        guard let s = saved else { return }
        saved = nil
        gen += 1                                                  // stops a glide still on its way down
        guard let now = Ducker.volume(s.device) else { return }   // device gone: the note stays for later
        guard abs(now - lastSet) < 0.03 else { return Ducker.clearNote() }   // you changed it: keep yours
        if immediately {
            _ = Ducker.set(s.device, s.volume)
            Ducker.clearNote()
        } else {
            glide(s.device, from: now, to: s.volume, then: Ducker.clearNote)
        }
    }

    /// Puts back a volume that a quit, a crash or a disconnect left lowered.
    static func recover() {
        UserDefaults.standard.removeObject(forKey: "duckedFrom")  // the first version's note
        guard let n = UserDefaults.standard.dictionary(forKey: noteKey), let uid = n["uid"] as? String,
              let from = n["from"] as? Double, let to = n["to"] as? Double else { return }
        guard let dev = device(uid: uid) else { return }          // not connected now: try again later
        clearNote()
        guard let now = volume(dev), abs(Double(now) - to) < 0.03 else { return }   // changed since: leave it
        if set(dev, Float32(from)) { klog("volume put back after an interrupted dictation") }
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
                if Ducker.set(dev, v) { self.lastSet = Ducker.volume(dev) ?? v }   // devices round to their own steps
                if i == steps { done?() }
            }
        }
    }

    private static func writeNote(_ dev: AudioDeviceID, from: Float32, to: Float32) {
        guard let u = AudioHW.uid(dev) else { return }
        UserDefaults.standard.set(["uid": u, "from": Double(from), "to": Double(to)], forKey: noteKey)
    }

    private static func clearNote() { UserDefaults.standard.removeObject(forKey: noteKey) }

    // MARK: - Core Audio

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioHW.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }

    private static func device(uid: String) -> AudioDeviceID? {
        var addr = AudioHW.address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cf = uid as CFString
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let st = withUnsafePointer(to: &cf) { q in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), q, &size, &dev)
        }
        return st == noErr && dev != kAudioObjectUnknown ? dev : nil
    }

    private static func volume(_ dev: AudioDeviceID) -> Float32? {
        var addr = volumeAddress()
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func set(_ dev: AudioDeviceID, _ v: Float32) -> Bool {
        var addr = volumeAddress()
        var x = min(max(v, 0), 1)
        return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &x) == noErr
    }

    private static func canSet(_ dev: AudioDeviceID) -> Bool {
        var addr = volumeAddress()
        var ok = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(dev, &addr, &ok) == noErr && ok.boolValue
    }

    private static func isMuted(_ dev: AudioDeviceID) -> Bool {
        var addr = AudioHW.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m) == noErr && m != 0
    }
}

/// Small Core Audio reads shared by the ducker and the Mac's own sound.
enum AudioHW {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The output the user hears (default), or the one for system sounds (the tap's aggregate uses that one).
    static func defaultOutput(_ which: AudioObjectPropertySelector = kAudioHardwarePropertyDefaultOutputDevice) -> AudioDeviceID? {
        var addr = address(which)
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr,
              dev != kAudioObjectUnknown else { return nil }
        return dev
    }

    static func uid(_ dev: AudioDeviceID) -> String? {
        var addr = address(kAudioDevicePropertyDeviceUID)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &s) == noErr, let s else { return nil }
        return s.takeRetainedValue() as String
    }
}

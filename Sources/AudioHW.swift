import AudioToolbox
import CoreAudio
import Foundation

/// Small Core Audio reads shared by the ducker and the Mac's own sound.
enum AudioHW {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The output the user hears (default), or the one for system sounds (the listening tap's device clocks from it).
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

    static func device(uid: String) -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cf = uid as CFString
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let st = withUnsafePointer(to: &cf) { q in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), q, &size, &dev)
        }
        return st == noErr && dev != kAudioObjectUnknown ? dev : nil
    }

    /// False once the device is gone (unplugged, disconnected).
    static func isAlive(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyDeviceIsAlive)
        var alive = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &alive) == noErr && alive != 0
    }

    /// Kol's own audio object (exists once Kol has played a sound), so the listening tap can leave it out.
    static func processObject(_ pid: pid_t) -> AudioObjectID? {
        var p = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let s = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                           UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        return s == noErr && obj != kAudioObjectUnknown ? obj : nil
    }

    // MARK: - an output's volume (the ducker)

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }

    static func volume(_ dev: AudioDeviceID) -> Float32? {
        var addr = volumeAddress()
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func setVolume(_ dev: AudioDeviceID, _ v: Float32) -> Bool {
        var addr = volumeAddress()
        var x = min(max(v, 0), 1)
        return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &x) == noErr
    }

    static func canSetVolume(_ dev: AudioDeviceID) -> Bool {
        var addr = volumeAddress()
        var ok = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(dev, &addr, &ok) == noErr && ok.boolValue
    }

    static func isMuted(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m) == noErr && m != 0
    }
}

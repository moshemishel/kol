import AVFoundation
import AppKit
import CoreAudio

/// Permission to record the Mac's audio. macOS has no public way to ask about it, so this uses the TCC
/// framework's own calls (private, the same ones Apple's samples' community uses; fine for this local app, NOT for an
/// App Store build). If they are missing, `.unknown` lets the start go ahead and macOS asks by itself.
enum AudioCapturePermission {
    enum Status { case granted, denied, unknown }
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void
    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        guard let s = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(s, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }

    /// Shows macOS's own question (once). done(granted) on main.
    static func request(_ done: @escaping (Bool) -> Void) {
        guard let s = dlsym(tcc, "TCCAccessRequest") else { return done(true) }
        unsafeBitCast(s, to: Request.self)(service, nil) { ok in DispatchQueue.main.async { done(ok) } }
    }

    /// System Settings › Privacy & Security › Screen & System Audio Recording.
    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(u)
        }
    }
}

/// What the Mac plays (every app but Kol), taken straight from the system: no microphone, no room noise, and the
/// volume doesn't matter. A Core Audio process tap (macOS 14.2+) inside a private aggregate device, both made for
/// one take and destroyed after it (a reused tap can keep delivering silence). It feeds a `Take`, like the mic.
/// The first start makes macOS ask for permission to record the Mac's audio. A denied permission is not an error:
/// the buffers are silent, so the take's `Loudness` says nothing was heard.
final class SystemAudio {
    static var isAvailable: Bool { if #available(macOS 14.2, *) { return true } else { return false } }

    private let q = DispatchQueue(label: "kol.sys")      // open / close
    private let io = DispatchQueue(label: "kol.sys.io")  // the audio callbacks and the take (never blocked by a close:
                                                         // stopping the device waits for its callbacks to finish)
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var agg = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var take: Take?
    private var format: AVAudioFormat?
    private var mono: AVAudioPCMBuffer?   // reused for a mix-down (the tap is mono, so usually not needed)

    private let meter = LevelMeter()
    /// RMS of the latest buffer (0…1), for the pill's bars. Safe from any thread.
    var level: Float { meter.value }

    /// onReady(ms): the first buffer arrived. onError: on main, nothing is left open.
    func start(onReady: @escaping (Int) -> Void, onError: @escaping (String) -> Void) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        q.async {
            guard #available(macOS 14.2, *) else { return DispatchQueue.main.async { onError("needs macOS 14.2") } }
            do { try self.open(t0: t0, onReady: onReady) } catch {
                self.close()
                self.io.sync { _ = self.take?.finish(save: false); self.take = nil }
                let msg = error.localizedDescription
                DispatchQueue.main.async { onError(msg) }
            }
        }
    }

    /// done(nil) when cancelled or nothing was taken. Always called exactly once, on main.
    func stop(save: Bool, done: @escaping (TakeOutput?) -> Void) {
        q.async {
            self.close()
            self.meter.set(0)
            let out = self.io.sync { () -> TakeOutput? in
                defer { self.take = nil }
                return self.take?.finish(save: save)
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    // MARK: - internals (q)

    private func ok(_ s: OSStatus, _ what: String) throws { if s != noErr { throw AudioFailure(msg: "\(what) failed (\(s))") } }

    @available(macOS 14.2, *)
    private func open(t0: UInt64, onReady: @escaping (Int) -> Void) throws {
        let me = Self.processObject(getpid()).map { [$0] } ?? []   // Kol's own sounds stay out
        let d = CATapDescription(monoGlobalTapButExcludeProcesses: me)
        d.name = "Kol"
        d.isPrivate = true
        d.muteBehavior = .unmuted                                   // the user keeps hearing it
        try ok(AudioHardwareCreateProcessTap(d, &tap), "create the tap")

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioHW.address(kAudioTapPropertyFormat)
        try ok(AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &asbd), "read the tap format")
        guard let fmt = AVAudioFormat(streamDescription: &asbd), fmt.sampleRate > 0, fmt.channelCount > 0,
              let m = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: fmt.sampleRate, channels: 1, interleaved: false)
        else { throw AudioFailure(msg: "unexpected tap format") }
        let mix = fmt.channelCount == 1 && !fmt.isInterleaved ? nil : AVAudioPCMBuffer(pcmFormat: m, frameCapacity: 8192)

        guard let dev = AudioHW.defaultOutput(kAudioHardwarePropertyDefaultSystemOutputDevice), let output = AudioHW.uid(dev)
        else { throw AudioFailure(msg: "no output device") }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Kol",
            kAudioAggregateDeviceUIDKey: "kol-tap-\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: d.uuid.uuidString]],
        ]
        try ok(AudioHardwareCreateAggregateDevice(desc as CFDictionary, &agg), "create the device")

        let take = try Take(rate: fmt.sampleRate, t0: t0, onFirst: onReady)
        io.sync { format = fmt; mono = mix; self.take = take }
        try ok(AudioDeviceCreateIOProcIDWithBlock(&proc, agg, io) { [weak self] _, input, _, _, _ in self?.ingest(input) },
               "attach to the device")
        try ok(AudioDeviceStart(agg, proc), "start")
        klog(String(format: "mac sound: %.0f Hz, %d channel(s)", fmt.sampleRate, fmt.channelCount))
    }

    /// Into the take as it comes (the tap is mono); any other layout is mixed down to one channel first.
    private func ingest(_ input: UnsafePointer<AudioBufferList>) {
        guard let fmt = format, let take,
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: UnsafeMutablePointer(mutating: input), deallocator: nil),
              buf.frameLength > 0 else { return }
        var out = buf
        if let mono, mono.frameCapacity >= buf.frameLength, let src = buf.floatChannelData, let dst = mono.floatChannelData?[0] {
            let n = Int(buf.frameLength), ch = Int(fmt.channelCount), inter = fmt.isInterleaved
            for i in 0..<n {
                var v: Float = 0
                for c in 0..<ch { v += inter ? src[0][i * ch + c] : src[c][i] }
                dst[i] = v / Float(ch)
            }
            mono.frameLength = buf.frameLength
            out = mono
        } else if mono != nil { return }   // a mix buffer too small: never seen (the tap sends 512 frames)
        guard let d = out.floatChannelData?[0] else { return }
        var ss: Float = 0
        for i in 0..<Int(out.frameLength) { ss += d[i] * d[i] }
        meter.set((ss / Float(out.frameLength)).squareRoot())
        take.write(out, at: DispatchTime.now().uptimeNanoseconds)
    }

    private func close() {
        if let proc, agg != kAudioObjectUnknown {
            AudioDeviceStop(agg, proc)
            AudioDeviceDestroyIOProcID(agg, proc)
        }
        proc = nil
        if agg != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(agg) }
        agg = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    /// Kol's own audio object (exists once Kol has played a sound), so the tap can leave it out.
    private static func processObject(_ pid: pid_t) -> AudioObjectID? {
        var p = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioHW.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let s = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                           UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        return s == noErr && obj != kAudioObjectUnknown ? obj : nil
    }
}

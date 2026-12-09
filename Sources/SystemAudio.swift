import AVFoundation
import CoreAudio

/// What the Mac plays (every app but Kol), taken straight from the system: no microphone, no room noise, and the
/// volume doesn't matter. A Core Audio process tap (macOS 14.2+) inside a private aggregate device, both made for
/// one take and destroyed after it (a reused tap can keep delivering silence). It feeds a `Take`, like the mic.
/// The permission to record the Mac's audio is checked before the start (Permissions.swift). Were it denied anyway,
/// the buffers would be silent, and the take's `Loudness` would say nothing was heard. The output device that clocks
/// it going away (headphones unplugged) ends the take with what it has, like a mic change.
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
    private var clock = AudioObjectID(kAudioObjectUnknown)     // the output device the aggregate runs on
    private var aliveListener: AudioObjectPropertyListenerBlock?
    private var onInterrupted: (() -> Void)?

    private let meter = LevelMeter()
    /// RMS of the latest buffer (0…1), for the pill's bars. Safe from any thread.
    var level: Float { meter.value }

    /// onReady(ms): the first buffer arrived. onError: nothing is left open. onInterrupted: the output device went
    /// away; the caller ends the take. All three on main.
    func start(onReady: @escaping (Int) -> Void, onError: @escaping (String) -> Void,
               onInterrupted: @escaping () -> Void) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        q.async {
            guard #available(macOS 14.2, *) else { return DispatchQueue.main.async { onError("needs macOS 14.2") } }
            self.onInterrupted = onInterrupted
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
            self.onInterrupted = nil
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
        let me = AudioHW.processObject(getpid()).map { [$0] } ?? []   // Kol's own sounds stay out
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

        // the aggregate is clocked by the system-sounds output; the tap itself takes every process's sound, wherever it plays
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
        watchAlive(dev)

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
        take.write(out, at: DispatchTime.now().uptimeNanoseconds)   // this is the audio callback itself
    }

    /// The clock device going away (headphones unplugged) would stop the buffers without a word.
    private func watchAlive(_ dev: AudioDeviceID) {
        var addr = AudioHW.address(kAudioDevicePropertyDeviceIsAlive)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.clockChanged() }
        guard AudioObjectAddPropertyListenerBlock(dev, &addr, q, listener) == noErr else { return }
        clock = dev
        aliveListener = listener
    }

    private func clockChanged() {
        guard clock != kAudioObjectUnknown, !AudioHW.isAlive(clock), let cb = onInterrupted else { return }
        onInterrupted = nil
        klog("mac sound: the output device went away")
        DispatchQueue.main.async { cb() }
    }

    private func close() {
        if let aliveListener, clock != kAudioObjectUnknown {
            var addr = AudioHW.address(kAudioDevicePropertyDeviceIsAlive)
            AudioObjectRemovePropertyListenerBlock(clock, &addr, q, aliveListener)
        }
        aliveListener = nil
        clock = AudioObjectID(kAudioObjectUnknown)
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
}

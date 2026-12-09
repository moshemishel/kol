import AppKit
import AVFoundation

/// What macOS lets Kol do: the microphone, Accessibility (the key and the paste), and recording the Mac's sound.
/// Read again whenever Kol comes forward and, while something is missing, every 2 seconds — the switches are
/// flipped in System Settings, which tells nobody. `onChange` runs on main when anything changed.
@MainActor final class Permissions: ObservableObject {
    enum Access { case granted, denied, undecided }

    @Published private(set) var microphone = Permissions.readMicrophone()
    @Published private(set) var accessibility = AXIsProcessTrusted()
    var onChange: (() -> Void)?

    private var poll: Timer?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        keepPolling()
    }

    var allGranted: Bool { microphone == .granted && accessibility }

    func refresh() {
        let mic = Self.readMicrophone(), ax = AXIsProcessTrusted()
        defer { keepPolling() }
        guard mic != microphone || ax != accessibility else { return }
        if ax != accessibility { klog("accessibility \(ax ? "granted" : "missing")") }
        if mic != microphone { klog("microphone \(mic)") }
        microphone = mic
        accessibility = ax
        onChange?()
    }

    /// macOS asks the user (once); denied before → System Settings opens instead. done(granted) on main.
    func requestMicrophone(_ done: ((Bool) -> Void)? = nil) {
        guard microphone == .undecided else {
            if microphone == .denied { Self.open(.microphone) }
            done?(microphone == .granted)
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                klog("microphone \(ok ? "allowed" : "denied") at the prompt")
                self.refresh()
                done?(ok)
            }
        }
    }

    /// Accessibility has no question window: asking once puts Kol in the list in System Settings, switched off,
    /// and the user switches it on there.
    func promptAccessibility(openSettings: Bool = true) {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if openSettings { Self.open(.accessibility) }
    }

    private func keepPolling() {
        if allGranted { poll?.invalidate(); poll = nil; return }
        guard poll == nil else { return }
        poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private static func readMicrophone() -> Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .undecided
        default: .denied
        }
    }

    // MARK: - System Settings

    enum Pane: String {
        case microphone = "Privacy_Microphone", accessibility = "Privacy_Accessibility"
        case screenAndAudio = "Privacy_ScreenCapture", files = "Privacy_FilesAndFolders"
    }

    /// System Settings › Privacy & Security, at that list.
    static func open(_ pane: Pane) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(u)
        }
    }
}

/// Permission to record the Mac's audio. macOS has no public way to ask about it, so this uses the TCC framework's own
/// calls (private; fine for this local app, NOT for an App Store build). Should they ever be missing, the answer is
/// `.cannotTell`: the start goes ahead and macOS asks by itself — never a loop of asking again.
enum SystemAudioPermission {
    enum Status { case granted, denied, undecided, cannotTell }
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void
    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        guard let s = dlsym(tcc, "TCCAccessPreflight") else { return .cannotTell }
        switch unsafeBitCast(s, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .undecided
        }
    }

    /// Shows macOS's own question (once). done(granted) on main; without the private call, done(true): macOS asks
    /// by itself when the tap starts.
    static func request(_ done: @escaping (Bool) -> Void) {
        guard let s = dlsym(tcc, "TCCAccessRequest") else { return done(true) }
        unsafeBitCast(s, to: Request.self)(service, nil) { ok in DispatchQueue.main.async { done(ok) } }
    }
}

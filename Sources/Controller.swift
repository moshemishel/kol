import Cocoa
import AVFoundation
import ServiceManagement

/// The app's state, its setup (permissions, keyboard, timers), the settings it owns, and the pill messages.
/// The dictation itself — key → recording → transcription → paste — is in Dictation.swift.
final class Controller {
    struct Stats {
        var latency: Double?
        var error: (at: String, short: String, detail: String)?
        var mic: (readyMs: Int?, held: Double, captured: Double)?
    }

    let pill = Pill()
    let card = Card()                                  // the text of a transcribed recording, to read
    let history = History()
    let ducker = Ducker()
    let tap = EventTap()
    var stats = Stats()
    var menu: MenuBar?
    var recorder: Recorder?
    let systemAudio = SystemAudio()                    // "what the Mac plays"
    var current: Job?                                  // the recording in progress; nil between dictations
    var lastTapUp = 0.0
    var unsent: Recording? { didSet { refreshWindow() } }   // couldn't be sent: the window's warning bar sends it again (RAM, 5 min)
    var unsentExpiry: DispatchWorkItem?
    let downloads = DownloadsWatcher()
    var offer: (url: URL, until: Double)?             // a new audio file in Downloads: a tap of Right ⌥ transcribes it
    var tryCatcher: ((String) -> Void)?               // the wizard's first dictation: its words go there, not into an app
    private(set) var tapOn = false

    private var axTimer: Timer?
    private var pruneTimer: Timer?
    private lazy var settings: SettingsWindow = {
        let s = SettingsWindow(controller: self)
        s.model.onKeySaved = { [weak self] in self?.clearError() }
        return s
    }()
    lazy var setup = SetupWindow(controller: self)

    var micStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    var accessibilityOK: Bool { AXIsProcessTrusted() }
    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    // MARK: - launch and permissions

    func launch() {
        Ducker.recover()   // the previous run quit while the sound was lowered
        menu = MenuBar(self)
        DispatchQueue.global(qos: .userInitiated).async { _ = Keychain.apiKey() }   // warm the key cache
        tap.onRightAlt = { [weak self] down, flags in
            if down { self?.rightAltDown(flags) } else { self?.rightAltUp() }
        }
        tap.onOtherModifier = { [weak self] code, flags in self?.otherModifier(code, flags) }
        tap.onKeyDown = { [weak self] e in self?.keyDown(e) ?? false }
        // entries leave the disk within an hour of turning a week old, even with no new dictations
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.history.prune()
        }
        UserDefaults.standard.removeObject(forKey: "warmMicUntil")   // the open-mic setting, removed 2026-12-06
        klog("launched \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?")")
        if Self.needsSetup(forced: CommandLine.arguments.contains("--setup")) {   // each permission is a step there
            if micStatus == .authorized { micReady() }
            if accessibilityOK { startTap(quiet: true) }
            setup.show()
        } else {
            setUpMicrophone { [weak self] in self?.setUpAccessibility() }   // one permission dialog at a time
        }
    }

    private func setUpMicrophone(then next: @escaping () -> Void) {
        switch micStatus {
        case .authorized:
            recorder = Recorder()
            next()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    if ok { self.recorder = Recorder() } else { klog("microphone permission denied") }
                    next()
                }
            }
        default:
            klog("microphone permission denied")
            next()
        }
    }

    private func setUpAccessibility() {
        if AXIsProcessTrusted() { return startTap() }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        showError("חסרה הרשאת נגישות", "Accessibility permission missing — System Settings › Privacy & Security › Accessibility")
        axTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
            guard AXIsProcessTrusted() else { return }
            t.invalidate()
            self?.axTimer = nil
            self?.clearError()   // resolved: don't leave a stale warning in the menu
            klog("accessibility granted")
            self?.startTap()
        }
    }

    /// quiet: from the wizard — no "ready" message, and Downloads only once its step was answered.
    func startTap(quiet: Bool = false) {
        if tap.start() {
            tapOn = true
            klog("ready — mic permission: \(micStatus == .authorized ? "yes" : "no")")
            if !quiet { showInfo("מוכן · ⌥ ימני להכתבה", owner: nil, secs: 2.5) }
            if !quiet || Config.downloadsChosen { applyDownloads() }   // after the other permissions: macOS asks about Downloads once
        } else {
            showError("לא הצלחתי להאזין למקלדת", "CGEvent.tapCreate failed")
        }
    }

    func openWindow() { settings.show() }                  // the page seen last
    /// The menu bar icon: opens the window, or closes it if it is already in front.
    func toggleWindow() { if settings.isFront { settings.close() } else { settings.show() } }
    /// Something the warning bar shows changed (an error, an unsent recording).
    func refreshWindow() { if settings.isOpen { settings.model.refreshAttention() } }
    func openSettings() { settings.show(page: .settings) }
    func openHistory() { settings.show(page: .history) }

    /// Watch Downloads for saved voice messages, as the setting says.
    func applyDownloads() {
        downloads.onNew = { [weak self] url in self?.newDownload(url) }
        downloads.onDenied = { [weak self] in
            self?.showError("אין גישה לתיקיית ההורדות", "Downloads folder access denied — System Settings › Privacy & Security › Files and Folders")
        }
        if Config.downloads == .off { downloads.stop() } else { downloads.start() }
    }

    func toggleLaunchAtLogin() {
        do {
            if launchAtLogin { try SMAppService.mainApp.unregister(); klog("launch at login: off") }
            else { try SMAppService.mainApp.register(); klog("launch at login: on") }
        } catch {
            showError("לא הצלחתי לשנות פתיחה אוטומטית", error.localizedDescription)
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    // MARK: - messages

    /// short: a few Hebrew words for the pill. detail: the full text for the menu and the log.
    func showError(_ short: String, _ detail: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        stats.error = (f.string(from: Date()), short, detail)
        klog("ERROR: \(short) | \(detail)")
        menu?.setBadge(true)
        refreshWindow()
        if current != nil || pill.isPlacing { return }   // never cover a recording; the menu badge tells
        pill.show(.error, text: short, owner: nil)
        pill.hideAfter(5, owner: nil)
    }

    func clearError() {
        stats.error = nil
        menu?.setBadge(false)
        refreshWindow()
    }

    func showInfo(_ text: String, owner: AnyObject?, secs: Double = 1.5) {
        if current != nil || pill.isPlacing { return }
        pill.show(.info, text: text, owner: owner)
        pill.hideAfter(secs, owner: owner)
    }
}

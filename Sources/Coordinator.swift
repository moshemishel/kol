import Cocoa
import ServiceManagement

/// Wires Kol's parts together: the keys to the flows, the flows to the pill and the window, permissions to what needs
/// them. It decides nothing about a recording itself — that is MicDictation, FileTranscription and MacListening.
/// The window and the wizard see it only as `Controls`.
@MainActor final class Coordinator {
    private let permissions = Permissions()
    private let notices = Notices()
    private let history = History()
    private let unsent = Unsent()
    private let last = LastRecording()
    private let ducker = Ducker()
    private let microphone = Microphone()
    private let transcriber: Transcriber
    private let capture: Capture
    private let mic: MicDictation
    private let files: FileTranscription
    private let mac: MacListening

    private let tap = EventTap()
    private var gestures = Gestures()
    private let downloads = DownloadsWatcher()
    private var status: StatusItem?
    private var pruneTimer: Timer?

    private lazy var window = MainWindow(controls: self)
    private var setupWindow: SetupWindow?
    private var setup: SetupWindow {
        if let w = setupWindow { return w }
        let w = SetupWindow(controls: self)
        setupWindow = w
        return w
    }

    init() {
        transcriber = Transcriber(notices: notices, unsent: unsent)
        capture = Capture(notices: notices, transcriber: transcriber)
        let reader = Reader(notices: notices)
        mic = MicDictation(microphone: microphone, capture: capture, notices: notices, transcriber: transcriber,
                           unsent: unsent, permissions: permissions, history: history, ducker: ducker)
        files = FileTranscription(capture: capture, notices: notices, transcriber: transcriber, reader: reader)
        mac = MacListening(microphone: microphone, capture: capture, notices: notices, transcriber: transcriber,
                           permissions: permissions, reader: reader, history: history)
        transcriber.openKeyPlace = { [weak self] in self?.openKeyPlace() }
        notices.capturing = { [weak capture] in capture?.session }
        notices.onItsWay = { [weak mic] in mic?.onItsWay }
        notices.onFailureChange = { [weak self] in
            guard let self else { return }
            status?.badge = notices.failure != nil
            refreshWindow()
        }
        unsent.onChange = { [weak self] in self?.refreshWindow() }
        history.onChange = { [weak self] in self?.refreshWindow() }
        mic.onRecorded = { [weak last] rec, seconds, cancelled in last?.keep(rec, seconds: seconds, waits: cancelled) }
        transcriber.onWaits = { [weak last] id, waits in last?.mark(id, waits: waits) }
        last.onChange = { [weak self] in self?.refreshWindow() }
        last.onFailure = { [weak self] detail in self?.notices.fail(.cantPlay, detail: detail) }
        capture.onChange = { [weak self] in self?.captureChanged() }
        permissions.onChange = { [weak self] in self?.permissionsChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.becameActive() } }
    }

    // MARK: - launch and quit

    func launch() {
        Take.sweepLeftovers()   // after the one-Kol check: another Kol could have been writing one
        Prefs.shared.migrate()
        Ducker.recover()        // the previous run quit while the sound was lowered
        OpenAIClient.billed = { Usage.addTranscribed($0) }   // every transcription, whichever flow asked for it
        status = StatusItem { [weak self] in self?.toggleWindow() }
        DispatchQueue.global(qos: .userInitiated).async { _ = Keychain.apiKey() }   // read once, off main
        tap.handler = { [weak self] event in
            MainActor.assumeIsolated { self?.key(event) ?? .pass }   // the tap runs on the main run loop
        }
        // history entries leave the disk within an hour of turning a week old, even with no new dictations
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.history.prune() }
        }
        klog("launched \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?")")
        if CommandLine.arguments.contains("--setup") || !Prefs.shared.setupDone {   // each permission is a step there
            if permissions.microphone == .granted { microphone.warmUp() }
            if permissions.accessibility { startTap(quiet: true) }
            setup.show()
            return
        }
        // one permission question at a time: the microphone, then Accessibility
        switch permissions.microphone {
        case .granted: microphone.warmUp(); setUpAccessibility()
        case .undecided: permissions.requestMicrophone { [weak self] _ in self?.setUpAccessibility() }
        case .denied: klog("microphone permission denied"); setUpAccessibility()
        }
    }

    /// Quitting must not leave the Mac quiet, nor a recording on disk (a quit mid-take).
    func willTerminate() {
        ducker.restore(immediately: true)
        Take.sweepLeftovers()
    }

    private func setUpAccessibility() {
        if permissions.accessibility { return startTap() }
        permissions.promptAccessibility(openSettings: false)   // macOS's own question; the switch is the user's
        notices.fail(.accessibility, detail: "Accessibility permission missing — System Settings › Privacy & Security › Accessibility")
    }

    /// Also after Accessibility was revoked and granted again: a dead tap is made anew.
    /// quiet: from the wizard — no "ready" message, and Downloads only once its step was answered.
    private func startTap(quiet: Bool = false) {
        guard !tap.isOn else { return }
        guard tap.start() else { return notices.fail(.keyboard, detail: "CGEvent.tapCreate failed") }
        klog("ready — mic permission: \(permissions.microphone == .granted ? "yes" : "no")")
        if !quiet { notices.show(.ready) }
        if !quiet || Prefs.shared.downloadsAnswered { downloadsChanged() }   // after the others: macOS asks about Downloads once
    }

    /// A permission changed (System Settings, a prompt): what was waiting for it starts now.
    private func permissionsChanged() {
        if permissions.microphone == .granted {
            microphone.warmUp()
            if notices.failure?.failure == .micPermission { notices.clearFailure() }
        }
        if permissions.accessibility {
            if notices.failure?.failure == .accessibility { notices.clearFailure() }
            startTap(quiet: setupWindow?.isShown == true)
        }
        setupWindow?.model.refresh()
        refreshWindow()
    }

    /// Kol came to the front: a key added meanwhile (from Terminal) is read now — off main, it starts a process.
    private func becameActive() {
        DispatchQueue.global(qos: .userInitiated).async {
            guard Keychain.recheckIfMissing() else { return }
            DispatchQueue.main.async { [weak self] in
                klog("api key: found in the Keychain")
                self?.keySaved()
                self?.window.model.key.reload()
                self?.setupWindow?.model.key.reload()
            }
        }
    }

    // MARK: - keys

    /// Inside the event tap: only the gestures' answer. What the intents do runs right after, outside the tap.
    private func key(_ event: KeyEvent) -> KeyAnswer {
        let context = Gestures.Context(placing: notices.pill.isPlacing, card: notices.card.title.map { $0 == .maybePasted ? .unasked : .asked } ?? .none,
                                       offered: files.isOffering)
        let (answer, intents) = gestures.handle(event, at: now(), context)
        if !intents.isEmpty { DispatchQueue.main.async { self.perform(intents) } }
        return answer
    }

    private func perform(_ intents: [Gestures.Intent]) {
        for intent in intents {
            switch intent {
            case .startHold(let t): mic.start(.hold, at: t)
            case .startHandsFree(let t): mic.start(.handsFree, at: t)
            case .keep, .finish: stopCapture(cancel: false)
            case .cancel(let notice): stopCapture(cancel: true, notice: notice)
            case .tap(let takesOffer):
                mic.stop(cancel: true)
                if takesOffer { files.takeOffer() }
            case .listen: mac.start()
            case .handOver:
                if mac.canTakeOver, mic.handOff() {
                    if !mac.start(micRunning: true) { microphone.stop(save: false) { _ in } }
                } else {   // macOS will ask first: the words before it are not kept
                    mic.stop(cancel: true)
                    mac.start()
                }
            case .endPlacement: notices.pill.endPlacement()
            case .closeCard: notices.card.close()
            }
        }
        syncGestures()
    }

    private func stopCapture(cancel: Bool, notice: Bool = false) {
        if capture.session?.kind == .listen { mac.stop(cancel: cancel, notice: notice) }
        else { mic.stop(cancel: cancel, notice: notice) }
    }

    private func captureChanged() {
        status?.recording = capture.session != nil
        if capture.session != nil { last.stop() }   // before the mic opens: it would hear it
        syncGestures()
    }

    /// The gestures follow the recording that really runs (it can end without a key: an error, a time limit).
    private func syncGestures() {
        switch capture.session?.kind {
        case .hold: gestures.mode = .holding(since: capture.session?.startedAt ?? now())
        case .handsFree: gestures.mode = .handsFree
        case .listen: gestures.mode = .listening
        case .upload, nil: gestures.mode = .idle   // an upload never holds the slot
        }
    }

    // MARK: - files and resends

    /// Finder › Open With, Services, a file dropped on Kol.
    func transcribeFile(_ url: URL) { files.transcribe(url) }

    /// The warning bar's button: the recording that could not be sent.
    private func resend() {
        guard capture.session == nil, let rec = unsent.take() else { return }   // during a recording: after it
        resend(rec)
    }

    /// It goes through its own pipeline again — the same recording, so an answer that comes for both is delivered
    /// once (Transcriber).
    private func resend(_ rec: Recording) {
        let s = transcriber.upload(rec)
        klog("sending the kept recording again")
        notices.progress(.transcribing, for: s)
        switch rec.origin {
        case .mic: mic.send(rec, s, into: .clipboard)   // Kol's own window is in front: never pasted there
        case .file: files.send(rec, s)
        case .mac: mac.send(rec, s)
        }
    }

    // MARK: - windows

    /// The key is missing: the wizard if Kol was never set up, else the settings.
    private func openKeyPlace() { if Prefs.shared.setupDone { window.show(page: .settings) } else { setup.show() } }

    private func toggleWindow() { if window.isFront { window.close() } else { window.show() } }

    /// Something the warning bar or the history shows changed.
    private func refreshWindow() { window.refresh() }
}

extension Coordinator: Controls {
    func warning() -> Warning? {
        if permissions.microphone == .denied { return .micPermission { Permissions.open(.microphone) } }
        if !permissions.accessibility { return .accessibility { Permissions.open(.accessibility) } }
        if !Keychain.hasKey { return .noKey { [weak self] in self?.openKeyPlace() } }
        if unsent.recording != nil { return .unsent { [weak self] in self?.resend() } }
        if let f = notices.failure {
            return .failure(f, dismiss: { [weak self] in self?.notices.clearFailure() }) { NSWorkspace.shared.open(Log.url) }
        }
        return nil
    }

    var historyEntries: [History.Entry] {
        history.prune()
        return history.entries
    }

    /// A normal copy: the user pastes with ⌘V.
    func copyFromHistory(_ text: String) {
        Paster.copy(text)
        notices.show(.copied)
    }

    func clearHistory() {
        let texts = !history.entries.isEmpty
        history.clear()
        last.clear()
        if case .mic? = unsent.recording?.origin { unsent.drop() }   // a dictation's audio, waiting to be sent again
        notices.show(texts ? .historyCleared : .recordingDeleted)
    }

    var lastRecording: LastRecording.Info? { last.info }
    func playLastRecording() { if capture.session == nil, !mic.isClosing { last.play() } }   // never into an open mic
    func stopLastRecording() { last.stop() }
    func sendLastRecording() {
        guard capture.session == nil, let rec = last.toSend else { return }   // during a recording: after it
        last.stop()
        if unsent.recording == rec { unsent.drop() }   // the warning bar's too: sent once
        resend(rec)
    }

    var stats: MicDictation.Stats { mic.stats }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setLaunchAtLogin(_ on: Bool) {
        guard on != launchAtLogin else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            klog("launch at login: \(on ? "on" : "off")")
        } catch {
            notices.fail(.launchAtLogin, detail: "\((error as NSError).domain) \((error as NSError).code)")
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// Watch Downloads for saved voice messages, as the setting says.
    func downloadsChanged() {
        downloads.onNew = { [weak self] url in self?.files.newDownload(url) }
        downloads.onDenied = { [weak self] in
            self?.notices.fail(.downloadsDenied, detail: "Downloads folder access denied — System Settings › Privacy & Security › Files and Folders")
        }
        if Prefs.shared.downloads == .off { downloads.stop() } else { downloads.start() }
    }

    func movePill() { notices.pill.beginPlacement() }
    func resetPill() { notices.pill.resetPosition() }

    func keySaved() {
        notices.clearFailure()   // a key error (missing, rejected) is no longer current
        refreshWindow()
        setupWindow?.model.refresh()
    }

    var micAllowed: Bool { permissions.microphone == .granted }
    var accessibilityAllowed: Bool { permissions.accessibility }

    func askMicrophone(_ done: @escaping (Bool) -> Void) { permissions.requestMicrophone(done) }
    func askAccessibility() { permissions.promptAccessibility() }

    func catchFirstDictation(_ catcher: ((String) -> Void)?) { mic.firstDictation = catcher }

    func setupFinished() {
        Prefs.shared.setupDone = true
        klog("setup: done")
    }

    func wizardClosed() { notices.show(.ready) }
}

import Foundation

/// The first-run wizard's state. Five steps in a list — the microphone, Accessibility, the user's languages, voice
/// messages, the OpenAI key — then the hello screen, a first dictation into the wizard, and a done screen.
/// Shown at launch until the five are done; `Kol --setup` shows it again. The app reaches it through `Controls`, and
/// tells it when a permission changes (`refresh`). Without controls (the snapshots) nothing is read from the system:
/// the fields are set by hand.
@MainActor final class SetupModel: ObservableObject {
    enum Phase { case list, trying, done }
    enum Step: CaseIterable { case mic, accessibility, languages, voiceMessages, key }

    private weak var controls: Controls?
    let key: KeyEntry

    @Published var phase = Phase.list
    @Published var open: Step? = .mic
    @Published var mic = false
    @Published var accessibility = false
    @Published var languagesConfirmed: Bool
    @Published var voiceMessagesAnswered: Bool
    /// The languages step's list, saved when the user confirms it.
    @Published var languages: [String]
    @Published var micDenied = false
    @Published var waitingForAccessibility = false
    @Published var tried = ""             // what the first dictation wrote
    @Published var openAtLogin = true
    var onAllDone: (() -> Void)?

    private var allDone = false
    private var following = false          // the window is open: permission changes move the list on
    private var seen: [Bool] = []          // which steps were done at the last look

    init(controls: Controls?, key: KeyEntry) {
        self.controls = controls
        self.key = key
        languages = Prefs.shared.languages
        languagesConfirmed = Prefs.shared.savedLanguages != nil
        voiceMessagesAnswered = Prefs.shared.downloadsAnswered
        key.onSaved = { [weak self] in self?.controls?.keySaved() }   // it calls refresh() back
    }

    func isDone(_ s: Step) -> Bool {
        switch s {
        case .mic: mic
        case .accessibility: accessibility
        case .languages: languagesConfirmed
        case .voiceMessages: voiceMessagesAnswered
        case .key: key.saved
        }
    }

    var doneCount: Int { Step.allCases.filter(isDone).count }

    /// The window opened: read where things stand, and follow the permissions (switched in System Settings).
    func start() {
        allDone = false
        following = true
        refresh()
        seen = Step.allCases.map(isDone)
        open = Step.allCases.first { !isDone($0) }
    }

    func stop() { following = false }

    /// Where things stand now (a permission switched, a key saved, a step answered).
    func refresh() {
        guard following, let c = controls, phase == .list else { return }
        mic = c.micAllowed
        accessibility = c.accessibilityAllowed
        languagesConfirmed = Prefs.shared.savedLanguages != nil
        voiceMessagesAnswered = Prefs.shared.downloadsAnswered
        let now = Step.allCases.map(isDone)
        guard now != seen else { return }
        seen = now
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.next() }   // let the tick show first
    }

    /// After a step is done: the next open one, or (all five) the hello screen.
    private func next() {
        if let o = open, !isDone(o) { return }
        open = Step.allCases.first { !isDone($0) }
        guard open == nil, !allDone, phase == .list else { return }
        allDone = true
        stop()
        onAllDone?()
    }

    // MARK: - the steps

    func askMic() {
        controls?.askMicrophone { [weak self] granted in   // denied before: System Settings opens
            self?.micDenied = !granted
            klog("setup: microphone \(granted ? "allowed" : "denied")")
        }
    }

    func openAccessibility() {
        controls?.askAccessibility()   // puts Kol in the list, switched off; the user switches it on
        waitingForAccessibility = true
        klog("setup: waiting for the Accessibility switch")
    }

    func confirmLanguages() {
        Prefs.shared.languages = languages
        klog("setup: languages \(languages.joined(separator: ","))")
        refresh()
    }

    func voiceMessages(_ on: Bool) {
        Prefs.shared.downloads = on ? .transcribe : .off
        klog("setup: voice messages \(on ? "on" : "off")")
        controls?.downloadsChanged()   // on: macOS asks about the Downloads folder now
        refresh()
    }

    // MARK: - after the list

    /// The list is done: Kol is set up.
    func setupFinished() { controls?.setupFinished() }

    func beginTrying() {
        phase = .trying
        tried = ""
        controls?.catchFirstDictation { [weak self] text in
            guard let self else { return }
            tried = tried.isEmpty ? text : tried + " " + text
            klog("setup: the first dictation worked")
        }
    }

    func toDone() {
        controls?.catchFirstDictation(nil)
        phase = .done
        openAtLogin = true
    }

    func finish() { controls?.setLaunchAtLogin(openAtLogin) }

    /// The window closed: the first dictation goes back to normal, and after the list Kol says it is ready.
    func closed() {
        stop()
        controls?.catchFirstDictation(nil)
        key.closeEditing()
        guard phase != .list else { return }   // finished, or closed after the list: the normal first message
        phase = .list
        controls?.wizardClosed()
    }

    /// The voice-messages step's line: what was chosen, once it was.
    var voiceMessagesChoice: Prefs.Downloads? { voiceMessagesAnswered ? Prefs.shared.downloads : nil }
}

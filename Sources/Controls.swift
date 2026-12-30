import Foundation

/// What Kol's window and the wizard may ask of the app — and nothing more: no view reaches the pill, the history,
/// the permissions or a recording flow itself. The Coordinator answers; the snapshots pass none (their models are
/// filled by hand).
@MainActor protocol Controls: AnyObject {
    // the window
    /// The one thing that needs attention now (the orange bar), or nil.
    func warning() -> Warning?
    /// The history, without entries older than a week.
    var historyEntries: [History.Entry] { get }
    func copyFromHistory(_ text: String)
    /// The texts, and the last recording with them.
    func clearHistory()
    /// The last dictation's audio, if there is one (in RAM only).
    var lastRecording: LastRecording.Info? { get }
    func playLastRecording()
    func stopLastRecording()
    /// To the transcriber after all (it was cancelled, or could not be sent); its text goes to the clipboard and the history.
    func sendLastRecording()
    var stats: MicDictation.Stats { get }
    var launchAtLogin: Bool { get }
    func setLaunchAtLogin(_ on: Bool)
    /// The voice-messages setting changed: Downloads is watched (or not) from now.
    func downloadsChanged()
    func movePill()
    func resetPill()
    /// A key was checked and saved.
    func keySaved()

    // the wizard
    var micAllowed: Bool { get }
    var accessibilityAllowed: Bool { get }
    /// macOS asks (once); denied before → System Settings opens. done(allowed).
    func askMicrophone(_ done: @escaping (Bool) -> Void)
    /// Puts Kol in the Accessibility list in System Settings, switched off: the user switches it on there.
    func askAccessibility()
    /// The wizard's first dictation goes here instead of into an app; nil: back to normal.
    func catchFirstDictation(_ catcher: ((String) -> Void)?)
    /// The wizard's list is done: Kol is set up.
    func setupFinished()
    /// The wizard closed: the usual first message.
    func wizardClosed()
}

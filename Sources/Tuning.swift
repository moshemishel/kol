// Kol — push-to-talk dictation for macOS.
//
//   hold Right ⌥          → record; release → transcribe → (spoken layout) → paste
//   double-tap Right ⌥    → hands-free; Right ⌥ again finishes
//   say the wake word     → the AI does the request: on the selected text, or on what was said (Wake.swift)
//   a saved phrase alone  → its saved text (Snippets.swift)
//   Esc / Delete          → cancel, nothing is sent (another key cancels only in the first 0.5s)
//   Right ⌥ + Right ⌘     → transcribe what the Mac plays (MacListening.swift); Right ⌥ ends it
//
// Privacy: audio is read into RAM and its file deleted before it is sent; the history (optional) stays on this
//          Mac for a week; the log holds timings and error details only, never transcript text.

import Foundation

/// The numbers Kol runs on. Each one was measured or chosen for a reason, written next to it.
enum Tuning {
    // MARK: keys

    static let tapMax: TimeInterval = 0.5            // a shorter press is a tap: nothing is sent (it may start a double-tap)
    static let doubleTapWindow: TimeInterval = 0.35  // tap release → second press
    static let pillDelay: TimeInterval = 0.15        // a hold shows the pill this late, so a quick tap never flashes it

    // MARK: recording

    static let tail: TimeInterval = 0.3              // after release, keep recording: the last syllable and the audio on its way in
    static let minCaptured: TimeInterval = 0.3       // less audio than this is never sent: the transcriber invents words from it
    // Silence = fewer than 3 windows (0.06s) louder than -45 dB: not sent. Measured 2026-12-03: silence (with peaks up to
    // -35.9 dB) had 0.00s, the quietest transcribed speech 0.10s. The peak alone let one click pass for speech.
    // 2 windows let a breath or a click (exactly 0.04s) go out and come back empty; 3 stays well under the quietest speech.
    static let voiceDb: Float = -45
    static let minVoiceWindows = 3
    static let readySoundLevel = 0.11                // the marimba "you can talk" sound (0…1)
    static let readySoundHeard: TimeInterval = 0.35  // the mic hears our own sound this long: it must not count as speech
    static let readySoundFirst: TimeInterval = 0.25  // the sound plays at full volume before the Mac's sound goes down
    static let duckLevel: Float32 = 0.3              // while dictating, the Mac's sound goes down to 30%
    static let maxTakeSeconds: Double = 20 * 60      // any take (held, hands-free, the Mac's sound) stops and is sent here:
                                                     // 20 min of 48 kbps AAC is 7 MB, well under the 25 MB upload limit
    static let deviceSettle: TimeInterval = 1.5      // a device change this soon after the mic opens is part of opening
                                                     // (a Bluetooth input reconfigures itself as it starts)

    // MARK: OpenAI

    static let api = URL(string: "https://api.openai.com/v1/")!
    static let sttModel = "gpt-transcribe"
    /// OpenAI's price for `sttModel`, in dollars per minute of audio, and when it was read off their model page.
    /// OpenAI has no API for prices: update both with the model, or when the price changes.
    static let sttDollarsPerMinute = 0.0045
    static let sttPriceAsOf = DateComponents(year: 2026, month: 12)
    static let textModel = "gpt-6-luna"              // spoken layout, the wake word's requests (allowed in the "Kol" project)
    static let cleanupTimeout: TimeInterval = 3      // slower than this → the words go in as said
    static let commandTimeout: TimeInterval = 12     // a wake-word request: slower than this → nothing is changed
    static let commandMaxChars = 4000                // a request on a selection: longer selections are not sent
    static let retryAfter: TimeInterval = 1          // a passing network problem: sent once more after this

    /// A dictation's answer: 15s after the release, plus 15% of the audio's length.
    static func micWatchdog(_ seconds: Double) -> TimeInterval { 15 + seconds * 0.15 }
    /// A file or the Mac's sound: room for OpenAI's slower answer to a long upload, plus one more try.
    static func fileWatchdog(_ seconds: Double) -> TimeInterval { 35 + seconds * 0.45 }
    /// How long OpenAI may take to answer an upload: a long file takes longer than the usual 30s.
    static func uploadTimeout(_ seconds: Double) -> TimeInterval { max(30, 15 + seconds * 0.2) }

    static let unsentTTL: TimeInterval = 300         // an unsent recording stays in RAM this long, for the resend button

    // MARK: audio files and Downloads

    static let autoMaxSeconds: Double = 300          // saved from a chat app and this short: transcribed at once
    static let autoMaxBytes = 1_500_000              // the same, when the length can't be read
    static let offerSeconds: TimeInterval = 8        // any other new audio file: offered this long (a tap of Right ⌥)

    // MARK: apps

    /// Chat apps: a message there doesn't end with a period.
    static let chatApps: Set<String> = [
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
        "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "org.whispersystems.signal-desktop",
        "com.microsoft.teams2", "com.microsoft.teams",
    ]
}

/// Seconds since boot: the clock every duration in Kol is measured on.
func now() -> Double { ProcessInfo.processInfo.systemUptime }

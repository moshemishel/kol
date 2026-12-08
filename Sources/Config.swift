// Kol — push-to-talk dictation for macOS.
//
//   hold Right ⌥        → record; release → transcribe → (layout cleanup) → paste
//   double-tap Right ⌥  → hands-free recording; press Right ⌥ again to finish
//   say "פימו" anywhere  → the AI does the request: on the selected text, or on what was said (Wake.swift)
//   a saved phrase alone → its saved text (voice snippets, settings)
//   Esc / Delete while recording → cancel, nothing is sent (another key cancels only in the first 0.5s)
//   Right ⌥ + Right ⌘    → transcribe what the Mac plays (SystemAudio.swift); Right ⌥ ends it
//
// Privacy: the audio file is deleted as soon as the request returns; history (optional) stays on this
//          Mac for a week; the open mic (optional) keeps only the last half second, in RAM;
//          the log holds timings and error details only, never transcript text.

import Foundation

enum Config {
    static let sttModel = "gpt-transcribe"
    static let languages = ["he", "en"]   // a hint only; never force a single language
    /// Words the transcriber should spell as written. Empty on a new Mac; no screen edits them yet.
    static var keywords: [String] { UserDefaults.standard.stringArray(forKey: keywordsKey) ?? [] }
    static let keywordsKey = "keywords"
    static let wordsBeforeSetup = ["deploy", "Cloud Run", "Zimun", "Claude", "PR", "API"]   // the owner's words, kept on the owner's Mac
    static let cleanupModel = "gpt-6-luna"
    static let cleanupTimeout: TimeInterval = 3   // slower than this → paste the raw text
    // Closed list: the LLM cleanup runs ONLY when the transcript contains one of these
    // (whole words, case-insensitive, a leading Hebrew ו also matches). The transcriber already
    // punctuates and drops fillers by itself (13-sentence test, 2026-11-23).
    static let cleanupTriggers = ["שורה חדשה", "פסקה חדשה", "new line", "newline", "new paragraph",
                                  "מקף", "קו תחתון", "סלש", "סלאש"]   // spoken symbols: - _ /
    // Not "נקודה" / "נקודתיים": everyday words ("נקודה טובה", "תיקונים נקודתיים"), and the transcriber
    // already writes . and : by itself. Every trigger costs ~1s of cleanup on each dictation that has it.
    static let minSeconds: TimeInterval = 0.5         // shorter press = tap (discarded, may start a double-tap)
    static let tail: TimeInterval = 0.3               // after release, keep recording: the last syllable and the audio still on its way in
    static let minCaptured: TimeInterval = 0.3        // less audio than this is never sent: STT invents words from it
    static let doubleTapWindow: TimeInterval = 0.35   // tap release → second press
    // Silence = fewer than 3 windows (0.06s) louder than -45 dB: not sent. Measured 2026-12-03: silence (with peaks
    // up to -35.9 dB) had 0.00s, the quietest transcribed speech 0.10s. The peak alone let one click pass for speech.
    // Was 2 windows until 2026-12-06: three silent holds had exactly 0.04s (a breath, a click), went out, and came
    // back empty — sent for nothing. 3 stays well under the quietest speech.
    static let voiceDb: Float = -45
    static let minVoiceWindows = 3
    static let watchdog: TimeInterval = 15            // after release (+15% of the audio length)
    /// How long OpenAI may take to answer an upload: a long file takes longer than the usual 30s.
    static func uploadTimeout(_ seconds: Double) -> TimeInterval { max(30, 15 + seconds * 0.2) }
    /// A file / the Mac's sound: room for that answer, plus one more try.
    static func fileWatchdog(_ seconds: Double) -> TimeInterval { 35 + seconds * 0.45 }
    static let lastTTL: TimeInterval = 300            // seconds an unsent recording stays in RAM
    static let keychainService = "kol-openai"
    static let api = URL(string: "https://api.openai.com/v1/")!

    static let readySoundLevel = 0.11                 // the marimba "you can talk" sound (0…1)
    static let duckLevel: Float32 = 0.3               // while dictating, the Mac's sound goes down to 30%
    static let commandTimeout: TimeInterval = 12      // "פימו, …": slower than this → nothing is changed
    static let commandMaxChars = 4000                 // "פימו, …" on a selection: longer ones are not sent
    /// Chat apps: a message there doesn't end with a period.
    static let chatApps: Set<String> = [
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
        "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "org.whispersystems.signal-desktop",
        "com.microsoft.teams2", "com.microsoft.teams",
    ]

    /// A voice message saved to Downloads (a new audio file there): off / transcribe / transcribe, then to the Trash.
    enum Downloads: String { case off, transcribe, trash }
    static var downloads: Downloads {
        get { Downloads(rawValue: UserDefaults.standard.string(forKey: "downloads") ?? "") ?? .transcribe }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "downloads") }
    }
    // Saved while a chat app is in front and this short: transcribed at once. Anything else: offered (a tap of Right ⌥).
    static var downloadsChosen: Bool { UserDefaults.standard.object(forKey: "downloads") != nil }   // answered in the wizard (or settings)
    static let autoMaxSeconds: Double = 300
    static let autoMaxBytes = 1_500_000            // when the length can't be read
    static let offerSecs: TimeInterval = 8         // how long the offer waits for the tap
    static let listenMaxSeconds: Double = 20 * 60  // "what the Mac plays" stops by itself after this (upload size)

    static var noChatPeriod: Bool {
        get { UserDefaults.standard.object(forKey: "noChatPeriod") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "noChatPeriod") }
    }

    /// Toggled from the menu; persisted.
    static var cleanupEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "cleanup") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "cleanup") }
    }


    /// Lower the Mac's sound (music, videos) while dictating.
    static var duckEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "duck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "duck") }
    }

    /// A short sound the moment the mic is really recording.
    static var readySound: Bool {
        get { UserDefaults.standard.object(forKey: "readySound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "readySound") }
    }
}

enum Key {
    static let rightCmd: Int64 = 54
    static let rightAlt: Int64 = 61, esc: Int64 = 53, v: Int64 = 9, ret: Int64 = 36, enter: Int64 = 76
    static let c: Int64 = 8
    static let delete: Int64 = 51, forwardDelete: Int64 = 117
    /// Esc or Delete during a recording: cancel it, nothing is sent (the owner's choice, 2026-12-07).
    static func cancels(_ code: Int64) -> Bool { code == esc || code == delete || code == forwardDelete }
}
let rightAltMask: UInt64 = 0x40          // NX_DEVICERALTKEYMASK
let rightCmdMask: UInt64 = 0x10          // NX_DEVICERCMDKEYMASK
let leftAltMask: UInt64 = 0x20           // NX_DEVICELALTKEYMASK
let syntheticMarker: Int64 = 0x4B4F4C   // tags our own ⌘V so the event tap ignores it

func now() -> Double { ProcessInfo.processInfo.systemUptime }

/// "החתימה שלי." / "  My Address! " → ["החתימה", "שלי"] / ["my", "address"]: lowercased, punctuation and symbols are
/// spaces. The one way Kol splits spoken text into words (snippets, cleanup triggers, listening).
func splitWords(_ s: String) -> [String] {
    let strip = CharacterSet.punctuationCharacters.union(.symbols)
    return String(String.UnicodeScalarView(s.lowercased().unicodeScalars.map { strip.contains($0) ? " " : $0 }))
        .split(whereSeparator: \.isWhitespace).map(String.init)
}

// MARK: - log (timings and errors only — never transcript text)

enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Kol.log")
    static var echo = false   // self-test: also print to stderr
    private static let q = DispatchQueue(label: "kol.log")
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
    }()

    static func setup() {
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 512_000 {
            let old = url.deletingPathExtension().appendingPathExtension("old.log")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
    }

    static func write(_ s: String) {
        q.async {
            let line = "\(stamp.string(from: Date())) \(s)\n"
            if echo { FileHandle.standardError.write(Data(line.utf8)) }
            guard let h = try? FileHandle(forWritingTo: url) else { return }
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
        }
    }
}

func klog(_ s: String) { Log.write(s) }

// MARK: - API key
// Read through /usr/bin/security: the Keychain item was created by that tool, so it can read it
// without a prompt. The key lives in RAM only and is never logged.

enum Keychain {
    private static var cached: String?
    private static let lock = NSLock()

    static func apiKey() -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", Config.keychainService, "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let k = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return nil }
        cached = k
        return k
    }

    /// Only the characters an OpenAI key is made of — so it is safe to hand to `security`.
    static func isWellFormed(_ k: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return k.hasPrefix("sk-") && (20...400).contains(k.count) && k.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// Saved through `security` too, so it reads it back later without a password prompt.
    /// The key goes in through its stdin, never its arguments (those are visible to other processes).
    static func save(_ key: String) -> Bool {
        guard isWellFormed(key) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["-i"]
        let input = Pipe()
        p.standardInput = input
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        input.fileHandleForWriting.write(Data("add-generic-password -U -a kol -s \(Config.keychainService) -w \(key)\n".utf8))
        try? input.fileHandleForWriting.close()
        p.waitUntilExit()
        lock.lock(); cached = nil; lock.unlock()
        return apiKey() == key                     // read back: the only proof it was really saved
    }
}

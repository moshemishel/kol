import Foundation

/// Developer checks from a terminal, without the microphone:
///   Kol --selftest unit              the logic checks (no mic, network or screen) — build.sh runs them
///   Kol --selftest snapshot|keys|setup <png> …   draw a window, a tab, a wizard screen or the pills (Snapshot.swift)
/// Those two run on settings in memory: they never read or write the user's own, and leave no file behind.
/// These call OpenAI with the saved key and PRINT the text they get back — use them on test audio, not private recordings:
///   Kol --selftest <audio-file>      transcribe a file (then the spoken layout, if a command is in it)
///   Kol --selftest cleanup "<text>"  only the spoken layout
///   Kol --selftest instruct "<request and text>"         the wake word with nothing selected
///   Kol --selftest command "<instruction>" "<selected>"  the wake word on a selection
///   Kol --selftest ownwords "<mic>" "<what the Mac played>"   listening: the user's instruction, without the echo
@MainActor enum SelfTest {
    static func run(_ args: [String]) -> Never {
        if args.first == "unit" {
            Prefs.useScratch()
            exit(Checks.run() ? 0 : 1)
        }
        if let command = args.first, ["snapshot", "keys", "setup"].contains(command), args.count >= 2 {
            Prefs.useScratch()
            exit(Snapshot.run(command, Array(args.dropFirst())) ? 0 : 1)
        }
        guard let key = Keychain.apiKey() else { print("selftest: no API key in the Keychain"); exit(2) }
        let ctx = Prompts.Context.current
        let t0 = now()

        func ask(_ label: String, _ system: String, _ user: String, timeout: TimeInterval = Tuning.commandTimeout) {
            OpenAIClient.chat(system: system, user: user, timeout: timeout, label: label, key: key) { reply in
                switch reply {
                case .text(let t):
                    print(String(format: "%@: %.2fs", label, now() - t0))
                    print("---\n\(label == "own words" ? Prompts.instruction(fromOwnWords: t) : t)\n---")
                    exit(0)
                case .failed: print("\(label): failed"); exit(1)
                case .timedOut: print("\(label): timed out"); exit(1)
                }
            }
        }
        func layout(_ raw: String) {
            guard SpokenCommands.said(in: raw, languages: ctx.languages) else { print("cleanup: skipped (no layout command)"); exit(0) }
            ask("cleanup", Prompts.cleanup(ctx), Prompts.transcript(raw), timeout: Tuning.cleanupTimeout)
        }

        switch (args.first, args.count) {
        case ("instruct", 2...): ask("instruct", Prompts.instruct(ctx), Prompts.dictation(args[1]))
        case ("command", 3...): ask("command", Prompts.command(ctx), Prompts.selection(args[2], instruction: args[1]))
        case ("ownwords", 3...): ask("own words", Prompts.ownWords(ctx), Prompts.listening(mic: args[1], mac: args[2]))
        case ("cleanup", 2...): layout(args[1])
        case (let path?, _):
            let url = URL(fileURLWithPath: path)
            guard let audio = try? Data(contentsOf: url) else { print("selftest: cannot read the file"); exit(2) }
            OpenAIClient.transcribe(audio, uploadName: AudioFile.uploadName(url.pathExtension), seconds: AudioFile.seconds(url) ?? 0,
                                    form: .current(), key: key) { r in
                switch r {
                case .failure(let e):
                    print("stt error: \(e.kind) | \(e.detail)")
                    exit(1)
                case .success(let raw):
                    print(String(format: "stt: %.2fs", now() - t0))
                    print("raw: \(raw)")
                    print("digits: \(SpokenDigits.written(raw))")
                    layout(raw)
                }
            }
        default:
            print("usage: Kol --selftest unit | <audio-file> | cleanup \"<text>\" | instruct … | command … | ownwords …")
            exit(64)
        }
        dispatchMain()
    }
}

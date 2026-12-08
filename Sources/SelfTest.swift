import Foundation

/// Developer check of the OpenAI side, without the microphone or the UI:
///   Kol --selftest <audio-file>      transcribe a file (then clean it up if a trigger word is in it)
///   Kol --selftest cleanup "<text>"  run only the layout cleanup on a text
///   Kol --selftest instruct "<instruction and text>"          "פימו, …" with nothing selected
///   Kol --selftest command "<instruction>" "<selected text>"   "פימו, …" on a selection
///   Kol --selftest ownwords "<mic>" "<what the Mac played>"     listening: the user's instruction, without the echo
///   Kol --selftest unit              the logic checks (no mic, network or screen) — build.sh runs them
///   Kol --selftest snapshot <png> [saved|missing|error|full|keys|history]   render the settings window to an image
///   Kol --selftest keys <png> [0|1|2] [dark]   render one tab of "מקשים והוראות"
///   Kol --selftest setup <png> [list|mic-denied|ax|dl|key|key-error|try|tried|done|hello]   one screen of the wizard
/// Prints the text it gets back — use it on test audio, not on private recordings.
enum SelfTest {
    static func run(_ args: [String]) -> Never {
        Log.echo = true
        if args.first == "unit" { exit(Checks.run() ? 0 : 1) }
        if args.first == "snapshot", args.count >= 2 {
            exit(SettingsWindow.snapshot(to: args[1], state: args.count > 2 ? args[2] : "missing") ? 0 : 1)
        }
        if args.first == "keys", args.count >= 2 {
            exit(KeysSnapshot.render(to: args[1], tab: args.count > 2 ? Int(args[2]) ?? 0 : 0, dark: args.contains("dark")) ? 0 : 1)
        }
        if args.first == "setup", args.count >= 2 {
            exit(SetupWindow.snapshot(to: args[1], state: args.count > 2 ? args[2] : "list") ? 0 : 1)
        }
        guard let key = Keychain.apiKey() else { print("selftest: no API key in the Keychain"); exit(2) }

        func clean(_ raw: String) {
            let t0 = now()
            guard OpenAI.needsCleanup(raw) else { print("cleanup: skipped (no trigger word)"); exit(0) }
            OpenAI.cleanup(raw, key: key) { text, how in
                print(String(format: "cleanup: %.2fs (%@)", now() - t0, how))
                print("---\n\(text)\n---")
                exit(0)
            }
        }

        let t0 = now()
        func show(_ label: String) -> (String, String) -> Void {
            { text, how in
                print(String(format: "%@: %.2fs (%@)", label, now() - t0, how))
                print("---\n\(text)\n---")
                exit(how == "ok" ? 0 : 1)
            }
        }

        if args.count >= 2, args[0] == "instruct" {
            OpenAI.instruct(args[1], key: key, done: show("instruct"))
        } else if args.count >= 3, args[0] == "command" {
            OpenAI.command(args[1], on: args[2], key: key, done: show("command"))
        } else if args.count >= 3, args[0] == "ownwords" {   // the mic while listening: only the user's own words
            OpenAI.ownWords(mic: args[1], mac: args[2], key: key) { own in
                print(String(format: "own words: %.2fs", now() - t0))
                print("---\n\(own)\n---")
                exit(0)
            }
        } else if args.count >= 2, args[0] == "cleanup" {
            clean(args[1])
        } else if let path = args.first {
            let t0 = now()
            guard let audio = try? Data(contentsOf: URL(fileURLWithPath: path)) else { print("selftest: cannot read \(path)"); exit(2) }
            let url = URL(fileURLWithPath: path)
            OpenAI.transcribe(audio: audio, name: AudioFile.uploadName(url.pathExtension), key: key,
                              seconds: AudioFile.seconds(url) ?? 0) { r in
                switch r {
                case .failure(let e):
                    print("stt error: \(e.short) | \(e.detail)")
                    exit(1)
                case .success(let raw):
                    print(String(format: "stt: %.2fs", now() - t0))
                    print("raw: \(raw)")
                    clean(raw)
                }
            }
        } else {
            print("usage: Kol --selftest <audio-file> | Kol --selftest cleanup \"<text>\"")
            exit(64)
        }
        dispatchMain()
    }
}

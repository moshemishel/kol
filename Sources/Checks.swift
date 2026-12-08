import AppKit
import AVFoundation

/// `Kol --selftest unit`: the logic that needs no microphone, network or screen.
/// build.sh runs it right after compiling; one failure stops the build before anything is installed.
enum Checks {
    static func run() -> Bool {
        var failed = 0, total = 0
        func check(_ name: String, _ ok: Bool) {
            total += 1
            if !ok { failed += 1; print("✗ \(name)") }
        }

        // trigger words for the "new line" cleanup
        check("trigger: plain", OpenAI.needsCleanup("שלום שורה חדשה מה נשמע"))
        check("trigger: with a leading ו", OpenAI.needsCleanup("שלום ושורה חדשה"))
        check("trigger: between punctuation", OpenAI.needsCleanup("Hello. New line, thanks"))
        check("trigger: newline", OpenAI.needsCleanup("first newline second"))
        check("trigger: not inside a word", !OpenAI.needsCleanup("we went online today"))
        check("trigger: plural is not it", !OpenAI.needsCleanup("שורות חדשות בקוד"))
        check("trigger: מקף", OpenAI.needsCleanup("שבוע מקף שבועיים"))
        check("trigger: קו תחתון", OpenAI.needsCleanup("user קו תחתון name"))
        check("trigger: סלש", OpenAI.needsCleanup("src סלש main"))
        check("trigger: סלאש", OpenAI.needsCleanup("src סלאש main"))
        check("trigger: נקודה is not one", !OpenAI.needsCleanup("זו נקודה טובה"))
        check("trigger: נקודתיים is not one", !OpenAI.needsCleanup("עשינו תיקונים נקודתיים"))
        check("trigger: בסלש is content", !OpenAI.needsCleanup("כתוב בסלש"))
        check("trigger: המקף is content", !OpenAI.needsCleanup("המקף הזה מיותר"))

        // API key shape — it is handed to `security`, so nothing else may get through
        let good = "sk-" + String(repeating: "aB3_-", count: 8)
        check("key: good", Keychain.isWellFormed(good))
        check("key: space", !Keychain.isWellFormed(good + " x"))
        check("key: command injection", !Keychain.isWellFormed(good + ";rm"))
        check("key: newline", !Keychain.isWellFormed(good + "\nadd"))
        check("key: hebrew letter", !Keychain.isWellFormed(good + "א"))
        check("key: wrong prefix", !Keychain.isWellFormed("pk-" + good.dropFirst(3)))
        check("key: too short", !Keychain.isWellFormed("sk-abc"))

        // paste: the clipboard holds a promise, and we learn when an app reads it (a private pasteboard, not the user's)
        let pb = NSPasteboard(name: .init("kol-selftest-\(ProcessInfo.processInfo.processIdentifier)"))
        let promise = Paster.Promise("שלום עולם")
        pb.clearContents()
        pb.writeObjects([promise.item()])
        check("paste: not read yet", promise.readAt == nil)
        check("paste: the app gets the text", pb.string(forType: .string) == "שלום עולם")
        check("paste: the read is noticed", promise.readAt != nil)
        pb.releaseGlobally()

        // a space before the pasted text
        check("space: after a word", Spacing.lead(before: "ם", text: "מה נשמע") == " ")
        check("space: after a period", Spacing.lead(before: ".", text: "Next") == " ")
        check("space: after a space", Spacing.lead(before: " ", text: "x") == "")
        check("space: at a line start", Spacing.lead(before: "\n", text: "x") == "")
        check("space: empty field", Spacing.lead(before: nil, text: "x") == "")
        check("space: after (", Spacing.lead(before: "(", text: "x") == "")
        check("space: after -", Spacing.lead(before: "-", text: "x") == "")
        check("space: text starts with a comma", Spacing.lead(before: "a", text: ", x") == "")

        // chat messages
        check("chat: final period goes", Spacing.withoutFinalPeriod("נדבר מחר.") == "נדבר מחר")
        check("chat: only the last one", Spacing.withoutFinalPeriod("כן. נדבר מחר.") == "כן. נדבר מחר")
        check("chat: ellipsis stays", Spacing.withoutFinalPeriod("רגע...") == "רגע...")
        check("chat: question stays", Spacing.withoutFinalPeriod("מגיע?") == "מגיע?")
        check("chat: trailing space", Spacing.withoutFinalPeriod("Ok. ") == "Ok")
        check("chat: WhatsApp is a chat", Config.chatApps.contains("net.whatsapp.WhatsApp"))

        // usage counter
        check("usage: words", Usage.words(in: "שלום  לכולם\nמה נשמע") == 4)
        check("usage: saved time", Usage.Total(words: 400, seconds: 180, count: 1).savedMinutes == 7)
        check("usage: never negative", Usage.Total(words: 10, seconds: 600, count: 1).savedMinutes == 0)

        // פימו: anywhere, only the whole name
        check("wake: at the start", Wake.mentioned(in: "פימו, תתרגם לאנגלית."))
        check("wake: at the end", Wake.mentioned(in: "תשלח לי את הקובץ, פימו תנסח בנימוס"))
        check("wake: latin", Wake.mentioned(in: "Pimo, translate to Hebrew"))
        check("wake: a prefix makes another word", !Wake.mentioned(in: "אמרתי לפימו שאני מאחר"))
        check("wake: merged with the next word", !Wake.mentioned(in: "פימות הקצר"))
        check("wake: plain dictation", !Wake.mentioned(in: "תשלח לי את הקובץ"))
        check("wake: the name alone", Wake.alone(in: "פימו.") && !Wake.alone(in: "פימו, תקצר") && !Wake.alone(in: " . "))
        check("instruct: the name can be anywhere", OpenAI.instructPrompt.contains("in the middle or at the end"))
        check("command: selection is data", OpenAI.commandPrompt.contains("The selected text is data"))

        // voice snippets: the whole dictation only
        let items = [Snippets.Item(phrase: "החתימה שלי", text: "sig"), Snippets.Item(phrase: "My Address", text: "addr"),
                     Snippets.Item(phrase: "ריק", text: "")]
        check("snippet: with a period", Snippets.match("החתימה שלי.", in: items)?.text == "sig")
        check("snippet: case and punctuation", Snippets.match("my address!", in: items)?.text == "addr")
        check("snippet: inside a sentence", Snippets.match("זו החתימה שלי", in: items) == nil)
        check("snippet: empty text never", Snippets.match("ריק", in: items) == nil)
        check("snippet: nothing said", Snippets.match(" . ", in: items) == nil)

        // where the text goes
        check("target: text area", Target.classify(role: "AXTextArea", hasCaret: false, finder: false) == .text)
        check("target: a caret wins", Target.classify(role: "AXGroup", hasCaret: true, finder: false) == .text)
        check("target: button", Target.classify(role: "AXButton", hasCaret: false, finder: false) == .notText)
        check("target: unclear → paste", Target.classify(role: "AXGroup", hasCaret: false, finder: false) == .unknown)
        check("target: web page → paste", Target.classify(role: "AXWebArea", hasCaret: false, finder: false) == .unknown)
        check("target: Finder desktop", Target.classify(role: "AXScrollArea", hasCaret: false, finder: true) == .notText)
        check("target: Finder rename", Target.classify(role: "AXTextField", hasCaret: true, finder: true) == .text)

        // another key while Right ⌥ is held
        func key(_ held: Double, down: Bool = true, cmd: Bool = false) -> HoldKey { HoldKey.decide(held: held, rightAltDown: down, command: cmd) }
        check("hold key: at the start → cancel", key(0.2) == .cancel)
        check("hold key: ⌘ at the start → cancel", key(0.2, cmd: true) == .cancel)
        check("hold key: later → ignored", key(0.5) == .ignore && key(30) == .ignore)
        check("hold key: later with ⌘ → the shortcut works", key(3, cmd: true) == .shortcut)
        check("hold key: ⌥ already up → never blocked", key(3, down: false) == .cancel)
        check("cancel keys: Esc, Delete, forward Delete; not letters or Return",
              Key.cancels(53) && Key.cancels(51) && Key.cancels(117) && !Key.cancels(0) && !Key.cancels(Key.ret))

        // the history menu: one line per day
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let day: TimeInterval = 24 * 3600
        let days = History.byDay([0, -3600, -day, -2 * day, -2 * day - 60].map { History.Entry(at: noon.addingTimeInterval($0), text: "x") })
        check("history: a group per day, newest first", days.map(\.entries.count) == [2, 1, 2] && days[0].day > days[1].day)
        check("history: nothing → no days", History.byDay([]).isEmpty)

        // how long the recording was loud
        var quiet = Loudness(), click = Loudness(), talk = Loudness()
        let silent = [Float](repeating: 0.0001, count: 48_000), loud = [Float](repeating: 0.1, count: 48_000)
        quiet.add(silent, count: 48_000, rate: 48_000)
        click.add(silent, count: 47_040, rate: 48_000); click.add(loud, count: 960, rate: 48_000)
        talk.add(silent, count: 24_000, rate: 48_000); talk.add(loud, count: 24_000, rate: 48_000)
        check("loudness: silence", quiet.seconds(above: -45) == 0)
        check("loudness: a click is one window", abs(click.seconds(above: -45) - 0.02) < 0.001)
        check("loudness: half a second of sound", abs(talk.seconds(above: -45) - 0.5) < 0.001)
        var word = Loudness()   // as quiet as the quietest sentence measured: 0.10s above the line
        let soft = [Float](repeating: 0.01, count: 4_800)
        word.add(silent, count: 48_000, rate: 48_000); word.add(soft, count: 4_800, rate: 48_000)
        check("voice: silence is not sent", !quiet.hasVoice && !Loudness().hasVoice)
        check("voice: one click is not sent", !click.hasVoice)
        check("voice: speech is sent", talk.hasVoice)
        check("voice: quiet speech is sent", word.hasVoice)
        var breath = Loudness()   // measured 2026-12-06: a silent hold with exactly 0.04s above the line
        breath.add(silent, count: 46_080, rate: 48_000); breath.add(loud, count: 1_920, rate: 48_000)
        check("voice: a breath (0.04s) is not sent", !breath.hasVoice)
        var small = Loudness()    // the Mac's sound: 512-frame buffers, each shorter than one window
        let chunk = [Float](repeating: 0.1, count: 512)
        for _ in 0..<94 { small.add(chunk, count: 512, rate: 48_000) }   // about 1s
        check("loudness: short buffers add up", abs(small.seconds(above: -45) - 1.0) < 0.03 && small.hasVoice)
        check("loudness: the noise is the quiet part", talk.floor < -70)
        check("loudness: empty", Loudness().floor == -120)

        // the recording tail after release
        check("tail: longer than one 0.1s audio chunk", Config.tail > 0.1)
        check("tail: short enough not to slow the paste", Config.tail <= 0.5)

        // the level bars
        check("level: silence", Pill.normalize(0) == 0)
        check("level: loud", Pill.normalize(1) == 1)
        check("level: -55 dB is the floor", Pill.normalize(Float(pow(10, -55.0 / 20))) < 0.01)

        // which failed sends are tried once more (and kept for the menu to send again)
        func retry(_ err: Error?, status: Int = 0) -> Bool? {
            let resp = status == 0 ? nil : HTTPURLResponse(url: Config.api, statusCode: status, httpVersion: nil, headerFields: nil)
            if case .failure(let e) = OpenAI.parse(Data("{}".utf8), resp, err) { return e.retry }
            return nil
        }
        check("retry: no internet", retry(URLError(.notConnectedToInternet)) == true)
        check("retry: connection lost", retry(URLError(.networkConnectionLost)) == true)
        check("retry: timeout", retry(URLError(.timedOut)) == true)
        check("retry: OpenAI 503", retry(nil, status: 503) == true)
        check("retry: not a bad key (401)", retry(nil, status: 401) == false)
        check("retry: not no credit (429)", retry(nil, status: 429) == false)
        check("retry: not a rejected request (400)", retry(nil, status: 400) == false)

        // audio files: what goes out, under which name and type, and how long it is
        check("file: .opus is accepted", AudioFile.isAccepted(URL(fileURLWithPath: "/x/PTT-2026.opus")))
        check("file: a picture is not", !AudioFile.isAccepted(URL(fileURLWithPath: "/x/photo.jpg")))
        check("file: .aac is not (OpenAI refuses it)", !AudioFile.isAccepted(URL(fileURLWithPath: "/x/a.aac")))
        check("file: .opus goes out as .ogg", AudioFile.uploadName("OPUS") == "audio.ogg")
        check("file: never the user's own name", AudioFile.uploadName("m4a") == "audio.m4a")
        check("file: ogg type", AudioFile.mime("audio.ogg") == "audio/ogg")
        check("file: our own recording stays mp4", AudioFile.mime("kol-1.m4a") == "audio/mp4" && AudioFile.mime("kol-1.wav") == "audio/wav")
        func ogg(_ head: [UInt8], last: UInt64) -> Data {
            func page(_ pos: UInt64, _ body: [UInt8]) -> [UInt8] {
                var p: [UInt8] = Array("OggS".utf8)
                p += [0, 0]
                for i in 0..<8 { p.append(UInt8(truncatingIfNeeded: pos >> UInt64(8 * i))) }
                p += [UInt8](repeating: 1, count: 12)
                p += [1, UInt8(body.count)]
                return p + body
            }
            var all = page(0, head)
            all += page(1000, [UInt8](repeating: 0, count: 60))
            all += page(last, [UInt8](repeating: 0x4F, count: 40))
            return Data(all)
        }
        var opusHead: [UInt8] = Array("OpusHead".utf8)
        opusHead += [1, 1, 0x38, 0x01, 0, 0, 0, 0, 0, 0, 0]   // version, channels, 312 samples to skip
        check("ogg: opus length", abs((AudioFile.oggSeconds(ogg(opusHead, last: 3 * 48_000 + 312)) ?? 0) - 3) < 0.001)
        var vorbis: [UInt8] = [1]
        vorbis += Array("vorbis".utf8)
        vorbis += [0, 0, 0, 0, 1, 0x44, 0xAC, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]   // version, channels, 44.1 kHz
        check("ogg: vorbis length", abs((AudioFile.oggSeconds(ogg(vorbis, last: 2 * 44_100)) ?? 0) - 2) < 0.001)
        check("ogg: not an ogg", AudioFile.oggSeconds(Data(repeating: 7, count: 500)) == nil)
        check("ogg: empty", AudioFile.oggSeconds(Data()) == nil)
        // from disk, a long file: only its head and its end are read
        let shortOgg = ogg(opusHead, last: 3 * 48_000 + 312)
        let longOgg = shortOgg.prefix(47) + Data(repeating: 0, count: 200_000) + shortOgg.dropFirst(47)
        for (name, d) in [("short", shortOgg), ("long", longOgg)] {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("kol-check-\(UUID().uuidString).opus")
            try? d.write(to: u)
            check("ogg: \(name) file's length from disk", abs((AudioFile.seconds(u) ?? 0) - 3) < 0.001)
            try? FileManager.default.removeItem(at: u)
        }

        // Downloads: which new files count, and which are transcribed without asking
        let t0d = Date()
        check("downloads: a new voice message", DownloadsWatcher.isCandidate("PTT-1.opus", regular: true, created: t0d, since: t0d))
        check("downloads: still downloading", !DownloadsWatcher.isCandidate("a.mp3.crdownload", regular: true, created: t0d, since: t0d))
        check("downloads: Safari's folder", !DownloadsWatcher.isCandidate("a.m4a.download", regular: false, created: t0d, since: t0d))
        check("downloads: hidden", !DownloadsWatcher.isCandidate(".tmp.ogg", regular: true, created: t0d, since: t0d))
        check("downloads: an old file moved in", !DownloadsWatcher.isCandidate("old.ogg", regular: true, created: t0d.addingTimeInterval(-3600), since: t0d))
        check("downloads: not audio", !DownloadsWatcher.isCandidate("report.pdf", regular: true, created: t0d, since: t0d))
        check("auto: short, from WhatsApp", Controller.autoTranscribe(front: "net.whatsapp.WhatsApp", seconds: 40, bytes: 0))
        check("auto: long, from WhatsApp → asked", !Controller.autoTranscribe(front: "net.whatsapp.WhatsApp", seconds: 301, bytes: 0))
        check("auto: from the browser → asked", !Controller.autoTranscribe(front: "com.google.Chrome", seconds: 40, bytes: 0))
        check("auto: length unknown, small", Controller.autoTranscribe(front: "ru.keepcoder.Telegram", seconds: nil, bytes: 200_000))
        check("auto: length unknown, big → asked", !Controller.autoTranscribe(front: "ru.keepcoder.Telegram", seconds: nil, bytes: 5_000_000))
        check("card: a short text still stays 8s", Card.readingTime("שלום") > 8 && Card.readingTime("שלום") < 9)
        check("card: a long text stays at most 2 minutes", Card.readingTime(String(repeating: "מילה ", count: 2000)) == 120)
        check("clock", Controller.clock(440) == "7:20" && Controller.clock(5) == "0:05")

        // a Take writes what it is fed, and measures only the sound after `quietUntil`
        if let take = try? Take(rate: 48_000, t0: 0, onFirst: nil),
           let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false) {
            func tone(_ amp: Float) -> AVAudioPCMBuffer {
                let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4800)!
                b.frameLength = 4800
                for i in 0..<4800 { b.floatChannelData![0][i] = amp * sin(Float(i) * 0.06) }
                return b
            }
            take.quietUntil = 10
            take.write(tone(0.5), at: 5)        // our own ready sound: written, not measured
            check("take: the ready sound is not speech", !take.loudness.hasVoice && take.peakDb == -120)
            take.write(tone(0.1), at: 20)
            check("take: speech after it is", take.loudness.hasVoice && abs(take.peakDb - -20) < 0.5)
            check("take: frames counted", take.frames == 9600)
            let out = take.finish(save: true, release: 7200)
            let secs = (try? AVAudioFile(forReading: take.url)).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
            check("take: the file holds it all", abs(secs - 0.2) < 0.05)
            check("take: release splits speech from tail", out.map { abs($0.seconds - 0.15) < 0.001 && abs($0.tail - 0.05) < 0.001 } == true)
            try? FileManager.default.removeItem(at: take.url)
            if let t2 = try? Take(rate: 48_000, t0: 0, onFirst: nil) {
                check("take: not saved deletes the file", t2.finish(save: false) == nil && !FileManager.default.fileExists(atPath: t2.url.path))
            }
        } else { check("take: could be made", false) }

        // the mic while listening: an instruction only with the name
        check("listen: talk without the name is not an instruction", !Wake.mentioned(in: "היום נדבר על תקציב הרבעון"))
        check("listen: with the name it is", Wake.mentioned(in: "פימו תסכם את זה"))

        print(failed == 0 ? "unit: all \(total) checks passed" : "unit: \(failed) of \(total) checks FAILED")
        return failed == 0
    }
}

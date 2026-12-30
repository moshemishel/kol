import AppKit
import AVFoundation

/// `Kol --selftest unit`: the logic that needs no microphone, network or screen.
/// build.sh runs it right after compiling; one failure stops the build before anything is installed.
@MainActor enum Checks {
    private static var failed = 0, total = 0

    private static func check(_ name: String, _ ok: Bool) {
        total += 1
        if !ok { failed += 1; print("✗ \(name)") }
    }

    static func run() -> Bool {
        spokenCommands()
        spokenDigits()
        wake()
        languages()
        transcriptionRequest()
        prompts()
        notices()
        gestures()
        words()
        keyAndErrors()
        paste()
        selection()
        session()
        delivery()
        history()
        prefs()
        audio()
        lastRecording()
        files()
        ui()
        print(failed == 0 ? "unit: all \(total) checks passed" : "unit: \(failed) of \(total) checks FAILED")
        return failed == 0
    }

    // MARK: - language

    private static func spokenCommands() {
        let he = ["he", "en"]
        func said(_ s: String, _ langs: [String] = he) -> Bool { SpokenCommands.said(in: s, languages: langs) }
        check("layout: plain", said("שלום שורה חדשה מה נשמע"))
        check("layout: with a leading ו", said("שלום ושורה חדשה"))
        check("layout: between punctuation", said("Hello. New line, thanks"))
        check("layout: newline", said("first newline second"))
        check("layout: not inside a word", !said("we went online today"))
        check("layout: plural is not it", !said("שורות חדשות בקוד"))
        check("layout: מקף", said("שבוע מקף שבועיים"))
        check("layout: קו תחתון", said("user קו תחתון name"))
        check("layout: סלש / סלאש", said("src סלש main") && said("src סלאש main"))
        check("layout: נקודה / נקודתיים are not", !said("זו נקודה טובה") && !said("עשינו תיקונים נקודתיים"))
        check("layout: בסלש / המקף are content", !said("כתוב בסלש") && !said("המקף הזה מיותר"))
        check("layout: Hebrew commands only with Hebrew", !said("שלום שורה חדשה", ["en", "fr"]))
        check("layout: English commands for everyone", said("hello new line there", ["fr", "en"]))
        check("layout: the ו rule is Hebrew's", !said("hello וnew line", ["en"]))
    }

    private static func spokenDigits() {
        let cases: [(String, String)] = [
            ("הקוד הוא ארבע שבע שתיים תשע.", "הקוד הוא 4729."),
            ("הטלפון שלי הוא אפס חמש שתיים, שלוש ארבע חמש, שש שבע שמונה תשע.", "הטלפון שלי הוא 0523456789."),
            ("אחת, שתיים, שלוש, ארבע, חמש.", "1, 2, 3, 4, 5."),
            ("אחד, שתיים, שלושה, ארבע, חמש, שישה", "1, 2, 3, 4, 5, 6"),
            ("אחד שתיים שלושה ארבע חמש שישה", "123456"),
            ("אחד שניים שלושה ארבעה חמישה שישה שבעה שמונה תשעה", "123456789"),
            ("אפס חמש שתיים", "052"),
            ("אחת, 2, שלושה, 4", "1, 2, 3, 4"),
            ("אחת, שתיים, שלוש, ארבע וחמישה ילדים", "1, 2, 3, 4 ו-5 ילדים"),
            ("the code is Four seven two nine, ok", "the code is 4729, ok"),
        ]
        for (said, want) in cases { check("digits: \(said)", SpokenDigits.written(said) == want) }
        for same in ["אחת ושתיים, נעלה לירושלים", "אחת שתיים שלוש, ניסיון", "אחד, שתיים, שלושה", "שתיים-שלוש דוגמאות טובות",
                     "קניתי שלוש חולצות ושני זוגות", "שלוש ארבע חמש שנים", "אחת שתיים שלוש ארבע עשרה", "אחת, שתיים, שלוש, ארבע מאות",
                     "שלוש נקודה אחת ארבע אחת חמש", "שש שבע שמונה תשע וחצי", "שלוש ארבע חמש ושש", "1, 2, 3, 4", "0523456789",
                     "יש 3.5 שלוש ארבע חמש", "someone two three four", ""] {
            check("digits: unchanged: \(same)", SpokenDigits.written(same) == same)
        }
    }

    private static func wake() {
        let he = ["he", "en"], en = ["en"]
        for w in ["Pimo", "PIMO", "pimo", "Пимо", "بيمو", "פימו", "פּימוֹ", "פים׳ו"] {
            check("wake: \(w) is the name", Wake.isName(w, languages: he))
        }
        check("wake: Latin and Cyrillic without Hebrew too", Wake.isName("Pimo", languages: en) && Wake.isName("Пимо", languages: en))
        for w in ["primo", "פימות", "мимо", "limo", "pim", "פים", "pimu", "피모", "ピモ", "ぴも", "皮莫"] {
            check("wake: \(w) is not", !Wake.isName(w, languages: he))
        }
        check("wake: Greek is folded", Wake.isName("Πίμο", languages: en) && Wake.isName("ΠΙΜΟ", languages: en))
        check("wake: fimo only with Hebrew", Wake.isName("Fimo", languages: he) && !Wake.isName("Fimo", languages: en))
        check("wake: keyword follows the languages", Wake.keywords(for: he) == ["פימו"] && Wake.keywords(for: ["en", "es"]) == ["Pimo"])
        check("wake: at the start", Wake.mentioned(in: "פימו, תתרגם לאנגלית.", languages: he))
        check("wake: at the end", Wake.mentioned(in: "תשלח לי את הקובץ, פימו תנסח בנימוס", languages: he))
        check("wake: latin", Wake.mentioned(in: "Pimo, translate to Hebrew", languages: he))
        check("wake: in Russian", Wake.mentioned(in: "Пимо, переведи на английский", languages: ["ru", "en"]))
        check("wake: a prefix makes another word", !Wake.mentioned(in: "אמרתי לפימו שאני מאחר", languages: he))
        check("wake: merged with the next word", !Wake.mentioned(in: "פימות הקצר", languages: he))
        check("wake: plain dictation", !Wake.mentioned(in: "תשלח לי את הקובץ", languages: he))
        check("wake: the name alone", Wake.alone(in: "פימו.", languages: he) && !Wake.alone(in: "פימו, תקצר", languages: he)
              && !Wake.alone(in: " . ", languages: he))
        check("listen: talk without the name is not an instruction", !Wake.mentioned(in: "היום נדבר על תקציב הרבעון", languages: he))
        Loc.with(.en) { check("wake: English UI says Pimo", Wake.name == "Pimo") }
        Loc.with(.he) { check("wake: Hebrew UI says פימו", Wake.name == "פימו") }
    }

    private static func languages() {
        check("languages: normalize", Languages.normalize(["he-IL", "iw", "en-US", "xx", "en", "nb_NO"]) == ["he", "en", "no"])
        check("languages: base", Languages.base("zh-Hant-TW") == "zh" && Languages.base("fil") == "tl" && Languages.base("") == nil)
        check("languages: a Hebrew Mac",
              Languages.detect(preferred: ["he-IL", "en-IL"], keyboards: ["en", "he"], region: "IL") == ["he", "en"])
        check("languages: English first, a Hebrew keyboard",
              Languages.detect(preferred: ["en-US"], keyboards: ["en", "he"], region: "US") == ["en", "he"])
        check("languages: region Israel alone", Languages.detect(preferred: ["en-GB"], keyboards: ["en"], region: "IL") == ["en", "he"])
        check("languages: English is always there", Languages.detect(preferred: ["fr-FR"], keyboards: [], region: "FR") == ["fr", "en"])
        check("languages: English name for the prompts", Languages.englishName("he") == "Hebrew")
        let p = Prefs(Prefs.Memory())
        check("languages: none saved means detected", p.savedLanguages == nil && p.languages == Languages.detected)
        p.languages = ["he-IL", "en"]
        check("languages: the user's list is normalized", p.languages == ["he", "en"] && p.savedLanguages == ["he", "en"])
        p.languages = []
        check("languages: an empty list means detected", p.savedLanguages == nil && p.languages == Languages.detected)
    }

    /// On the owner's Mac (Hebrew + English) the request must stay what it was before languages became a setting.
    private static func transcriptionRequest() {
        let form = TranscriptionForm.current(languages: ["he", "en"], dictionary: ["deploy", "Cloud Run"])
        let body = String(decoding: form.body(audio: Data("AUDIO".utf8), uploadName: "audio.m4a", boundary: "B"), as: UTF8.self)
        let expected = "--B\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\ngpt-transcribe\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"languages[]\"\r\n\r\nhe\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"languages[]\"\r\n\r\nen\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"keywords[]\"\r\n\r\ndeploy\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"keywords[]\"\r\n\r\nCloud Run\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"keywords[]\"\r\n\r\nפימו\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n"
            + "AUDIO\r\n--B--\r\n"
        check("request: he+en is byte-identical", body == expected)
        let fr = TranscriptionForm.current(languages: ["fr", "en"], dictionary: [])
        check("request: the user's languages, the Latin name", fr.languages == ["fr", "en"] && fr.keywords == ["Pimo"])
        check("request: model off → no wake word asked for",
              TranscriptionForm.current(languages: ["he", "en"], dictionary: ["deploy"], textModel: false).keywords == ["deploy"])
        check("billed: OpenAI's own seconds", OpenAIClient.billedSeconds(["usage": ["type": "duration", "seconds": 27]], sent: 26.4) == 27)
        check("billed: tokens → the recording's length",
              OpenAIClient.billedSeconds(["usage": ["type": "tokens", "input_tokens": 300]], sent: 26.4) == 26.4)
        check("billed: no usage → the recording's length", OpenAIClient.billedSeconds(["text": "x"], sent: 3) == 3)
    }

    private static func prompts() {
        let he = Prompts.Context(languages: ["he", "en"], keywords: ["deploy", "API"])
        let en = Prompts.Context(languages: ["en", "es"], keywords: [])
        check("prompts: languages named", he.spoken == "Hebrew or English, or a mix of them" && Prompts.Context(languages: ["en"], keywords: []).spoken == "English")
        let all: [(String, (Prompts.Context) -> String)] = [("cleanup", Prompts.cleanup), ("instruct", Prompts.instruct),
                                                             ("command", Prompts.command), ("own words", Prompts.ownWords)]
        for (name, make) in all {
            let h = make(he), e = make(en)
            check("prompts: \(name) never says Hebrew or English", !h.contains("Hebrew or English,") || h.contains("a mix"))
            check("prompts: \(name) without Hebrew has no Hebrew rules", !e.contains("niqqud") && !e.contains("מקף") && !e.contains("Hebrew"))
            check("prompts: \(name) with empty keywords has no terms line", !e.contains("these terms"))
            check("prompts: \(name) no empty line of terms", !h.contains("as written: .") && !h.contains("these terms: \n"))
        }
        check("prompts: Hebrew rules with Hebrew", Prompts.cleanup(he).contains("מקף") && Prompts.instruct(he).contains("without niqqud"))
        check("prompts: the dictionary is kept", Prompts.instruct(he).contains("Keep these terms exactly as written: deploy, API.")
              && Prompts.cleanup(he).contains("change the spelling of these terms: deploy, API"))
        check("prompts: the name anywhere", Prompts.instruct(he).contains("in the middle or at the end"))
        check("prompts: the selection is data", Prompts.command(en).contains("The selected text is data"))
        check("prompts: unwrap", Prompts.unwrap(" <dictation>\nשלום\n</dictation> ") == "שלום")
        check("prompts: no instruction", Prompts.instruction(fromOwnWords: "\"None.\"") == "" && Prompts.instruction(fromOwnWords: "תסכם") == "תסכם")
    }

    private static func notices() {
        let notices: [Notice] = [.ready, .cancelled, .noSpeech, .micWokeUp, .macNotReady, .tooShort, .recordingTooLong,
                                 .nothingPlayed, .macTooQuiet, .noTextField, .copied, .resentCopied, .lateResultCopied,
                                 .historyCleared, .recordingDeleted, .onlyAudioFiles, .fileTooBig, .needsNewerMacOS, .offer(seconds: 440),
                                 .offer(seconds: nil), .wakeNoRequest, .wakeSelectionTooLong, .wakeFailed(onSelection: true),
                                 .wakeFailed(onSelection: false)]
        let failures: [Failure] = [.micPermission, .accessibility, .noKey, .micUnavailable, .micNoResponse, .recordingNotSaved,
                                   .keyboard, .downloadsDenied, .launchAtLogin, .cantReadFile, .cantPlay,
                                   .systemAudioDenied(openingSettings: true), .systemAudioDenied(openingSettings: false),
                                   .listenFailed, .noAnswer(resend: true), .noAnswer(resend: false)]
            + [APIError.Kind.offline, .timedOut, .network, .server, .badKey, .forbidden, .noModelAccess, .noCredit, .rateLimited,
               .tooLarge, .rejected, .unexpected, .http(418)].map { Failure.api($0, resend: true) }
        let progress: [Progress] = [.opening, .recording, .handsFree, .listening, .transcribing, .transcribingFile, .wakeWorking,
                                    .micChanged, .outputChanged, .timeLimit]
        let cards: [CardTitle] = [.file(seconds: 26), .mac(seconds: 26, note: nil), .mac(seconds: 3, note: .asInstructed),
                                  .mac(seconds: 3, note: .instructionFailed), .notPasted, .maybePasted]
        check("card: a dictation without a field covers only its like", cards.map { CardTitle.notPasted.mayCover($0) } == [false, false, false, false, true, true]
              && CardTitle.maybePasted.mayCover(nil))
        check("card: a file or the Mac covers anything", cards.dropLast(2).allSatisfy { new in cards.allSatisfy { new.mayCover($0) } })
        // A Warning words itself when it is made, so make them inside each language.
        func warnings() -> [Warning] { [.micPermission {}, .accessibility {}, .noKey {}, .unsent {}] }
        func texts() -> [String] {
            var all: [String] = notices.map(\.text)
            all += failures.map(\.text)
            all += progress.map(\.text)
            all += cards.map(\.text)
            all += warnings().flatMap { [$0.text, $0.button] }
            return all
        }
        let hebrew = { (s: String) in s.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) } }
        Loc.with(.en) {
            for t in texts() { check("notice (en) \"\(t)\": words, no Hebrew", !t.isEmpty && !hebrew(t)) }
            check("notice (en): the README's words", Progress.recording.text == "Recording" && Progress.transcribing.text == "Transcribing…")
            check("notice (en): log name", Failure.noKey.logName == "noKey")
        }
        Loc.with(.he) {
            for t in texts() { check("notice (he) \"\(t)\": Hebrew words", hebrew(t)) }
            check("notice (he): the approved words", Progress.recording.text == "מקליט" && Notice.cancelled.text == "בוטל"
                  && Notice.noSpeech.text == "לא נשמע דיבור")
            check("notice (he): log name stays English", Failure.noKey.logName == "noKey")
        }
        check("notice: every one goes away", notices.allSatisfy { $0.seconds > 0 && $0.seconds <= 8 })
        check("progress: why a take ended", Progress.transcribing(after: .asked, mac: false) == .transcribing
              && Progress.transcribing(after: .deviceChanged, mac: false) == .micChanged
              && Progress.transcribing(after: .deviceChanged, mac: true) == .outputChanged
              && Progress.transcribing(after: .timeLimit, mac: true) == .timeLimit)
        Loc.with(.en) { check("clock", Loc.clock(440) == "7:20" && Loc.clock(5) == "0:05") }
    }

    // MARK: - keys

    private static func gestures() {
        typealias G = Gestures
        let opt = KeyCode.rightOptionBit | CGEventFlags.maskAlternate.rawValue
        let cmd = CGEventFlags.maskCommand.rawValue
        func down(_ g: inout G, _ t: Double, flags: UInt64 = opt, _ c: G.Context = .init()) -> [G.Intent] {
            g.handle(.rightOption(down: true, flags: flags), at: t, c).1
        }
        func up(_ g: inout G, _ t: Double) -> [G.Intent] { g.handle(.rightOption(down: false, flags: 0), at: t).1 }
        func key(_ g: inout G, _ code: Int64, _ t: Double, flags: UInt64 = opt, _ c: G.Context = .init()) -> (KeyAnswer, [G.Intent]) {
            g.handle(.key(code: code, flags: flags), at: t, c)
        }
        func modifier(_ g: inout G, _ code: Int64, _ flags: UInt64, _ t: Double) -> [G.Intent] {
            g.handle(.modifier(code: code, flags: flags), at: t).1
        }

        var g = G()
        check("gesture: hold", down(&g, 0) == [.startHold(at: 0)] && up(&g, 1) == [.keep] && g.mode == .idle)
        g = G()
        check("gesture: a tap sends nothing", down(&g, 0) == [.startHold(at: 0)] && up(&g, 0.2) == [.tap(takesOffer: false)])
        check("gesture: tap + press = hands-free", down(&g, 0.4) == [.startHandsFree(at: 0.4)] && g.mode == .handsFree)
        check("gesture: its release does nothing", up(&g, 0.6) == [])
        check("gesture: Right ⌥ again finishes", down(&g, 5) == [.finish] && up(&g, 5.1) == [] && g.mode == .idle)
        g = G()
        _ = down(&g, 0); _ = up(&g, 0.2)
        check("gesture: a slow second press is a hold", down(&g, 0.6) == [.startHold(at: 0.6)])
        g = G()
        _ = down(&g, 0, G.Context(offered: true))
        check("gesture: a tap while a file is offered takes it", up(&g, 0.2) == [.tap(takesOffer: true)])
        check("gesture: …and is not a double-tap's first half", down(&g, 0.3) == [.startHold(at: 0.3)])
        g = G()
        _ = down(&g, 0, G.Context(offered: true))
        check("gesture: a hold while a file is offered is a dictation", up(&g, 1) == [.keep])

        g = G(); _ = down(&g, 0)
        check("gesture: Esc cancels, swallowed", key(&g, KeyCode.esc, 2) == (.swallow, [.cancel(notice: true)]) && g.mode == .idle)
        g = G(); _ = down(&g, 0)
        check("gesture: a key at the start is an ⌥ shortcut", key(&g, 0, 0.2) == (.pass, [.cancel(notice: true)]))
        g = G(); _ = down(&g, 0)
        check("gesture: a key later is swallowed", key(&g, 0, 1) == (.swallow, []) && g.mode == .holding(since: 0))
        check("gesture: ⌘ later passes, without the held ⌥", key(&g, 48, 3, flags: opt | cmd) == (.retag(flags: cmd), []))
        check("gesture: …but a held left ⌥ stays",
              key(&g, 48, 3, flags: opt | cmd | KeyCode.leftOptionBit) == (.retag(flags: cmd | KeyCode.leftOptionBit | CGEventFlags.maskAlternate.rawValue), []))
        check("gesture: ⌥ already up → never blocked", key(&g, 0, 3, flags: 0) == (.pass, [.cancel(notice: true)]))
        g = G(); _ = down(&g, 0)
        check("gesture: another modifier at the start cancels", modifier(&g, 56, 0x20002, 0.2) == [.cancel(notice: true)])
        g = G(); _ = down(&g, 0)
        check("gesture: another modifier later doesn't", modifier(&g, 56, 0x20002, 1) == [] && g.mode == .holding(since: 0))
        g = G()
        check("gesture: keys pass when idle", key(&g, 0, 1, flags: 0) == (.pass, []) && key(&g, KeyCode.esc, 1, flags: 0) == (.pass, []))
        check("gesture: Esc closes the card", key(&g, KeyCode.esc, 1, flags: 0, .init(card: .asked)) == (.swallow, [.closeCard]))
        check("gesture: Esc closes an unasked card and still reaches the app", key(&g, KeyCode.esc, 1, flags: 0, .init(card: .unasked)) == (.pass, [.closeCard]))
        check("gesture: Return ends the pill's placement",
              key(&g, KeyCode.ret, 1, flags: 0, .init(placing: true)) == (.swallow, [.endPlacement])
              && key(&g, 0, 1, flags: 0, .init(placing: true)) == (.pass, []))
        check("gesture: Right ⌥ ends the placement and records", down(&g, 2, .init(placing: true)) == [.endPlacement, .startHold(at: 2)])
        check("cancel keys: Esc, Delete, forward Delete; not letters or Return",
              G.cancels(53) && G.cancels(51) && G.cancels(117) && !G.cancels(0) && !G.cancels(KeyCode.ret))

        let both = KeyCode.rightOptionBit | KeyCode.rightCommandBit | cmd | CGEventFlags.maskAlternate.rawValue
        g = G()
        check("listen: Right ⌘ held, then Right ⌥", down(&g, 0, flags: opt | KeyCode.rightCommandBit | cmd) == [.listen] && g.mode == .listening)
        check("listen: Right ⌥ finishes", up(&g, 0.1) == [] && down(&g, 9) == [.finish] && g.mode == .idle)
        g = G(); _ = down(&g, 0)
        check("listen: Right ⌘ at a hold's start", modifier(&g, KeyCode.rightCommand, both, 0.2) == [.cancel(notice: false), .listen])
        g = G(); _ = down(&g, 0)
        check("listen: Right ⌘ after words hands them over", modifier(&g, KeyCode.rightCommand, both, 2) == [.handOver] && g.mode == .listening)
        check("listen: Right ⌘ again finishes", modifier(&g, KeyCode.rightCommand, both, 9) == [.finish])
        g = G(); g.mode = .listening
        check("listen: Delete is typing there, not a cancel", key(&g, KeyCode.delete, 3, flags: 0) == (.pass, [])
              && key(&g, KeyCode.forwardDelete, 3, flags: 0) == (.pass, []) && g.mode == .listening)
        check("listen: Esc cancels it", key(&g, KeyCode.esc, 3, flags: 0) == (.swallow, [.cancel(notice: true)]))
        g = G(); g.mode = .handsFree
        check("hands-free: Delete still cancels", key(&g, KeyCode.delete, 3, flags: 0) == (.swallow, [.cancel(notice: true)]))
    }

    // MARK: - text

    private static func words() {
        check("words: Hebrew with a line break", Words.count("שלום  לכולם\nמה נשמע") == 4)
        check("words: punctuation is not a word", Words.split("Hello, World! — ok") == ["hello", "world", "ok"])
        check("words: Chinese has words", Words.count("我喜欢吃苹果") >= 3)
        check("words: Thai has words", Words.count("ฉันชอบกินข้าว") >= 3)
        check("words: an apostrophe stays inside", Words.split("don't") == ["don't"])
        let items = [Snippets.Item(phrase: "החתימה שלי", text: "sig"), Snippets.Item(phrase: "My Address", text: "addr"),
                     Snippets.Item(phrase: "ריק", text: "")]
        check("snippet: with a period", Snippets.match("החתימה שלי.", in: items)?.text == "sig")
        check("snippet: case and punctuation", Snippets.match("my address!", in: items)?.text == "addr")
        check("snippet: inside a sentence", Snippets.match("זו החתימה שלי", in: items) == nil)
        check("snippet: empty text never", Snippets.match("ריק", in: items) == nil)
        check("snippet: nothing said", Snippets.match(" . ", in: items) == nil)

        check("space: after a word", Spacing.lead(before: "ם", text: "מה נשמע") == " ")
        check("space: after a period", Spacing.lead(before: ".", text: "Next") == " ")
        check("space: after an Arabic comma", Spacing.lead(before: "،", text: "مرحبا") == " ")
        check("space: after a space / line / nothing", Spacing.lead(before: " ", text: "x") == "" && Spacing.lead(before: "\n", text: "x") == ""
              && Spacing.lead(before: nil, text: "x") == "")
        check("space: after ( and -", Spacing.lead(before: "(", text: "x") == "" && Spacing.lead(before: "-", text: "x") == "")
        check("space: text starts with a comma", Spacing.lead(before: "a", text: ", x") == "")
        check("space: never in Chinese or Thai", Spacing.lead(before: "好", text: "的") == "" && Spacing.lead(before: "a", text: "好") == ""
              && Spacing.lead(before: "ข", text: "ค") == "")
        check("chat: final period goes", Spacing.withoutFinalPeriod("נדבר מחר.") == "נדבר מחר")
        check("chat: only the last one", Spacing.withoutFinalPeriod("כן. נדבר מחר.") == "כן. נדבר מחר")
        check("chat: ellipsis stays", Spacing.withoutFinalPeriod("רגע...") == "רגע..." && Spacing.withoutFinalPeriod("好。。") == "好。。")
        check("chat: question stays", Spacing.withoutFinalPeriod("מגיע?") == "מגיע?")
        check("chat: trailing space", Spacing.withoutFinalPeriod("Ok. ") == "Ok")
        check("chat: other scripts' periods", Spacing.withoutFinalPeriod("好的。") == "好的" && Spacing.withoutFinalPeriod("ठीक है।") == "ठीक है"
              && Spacing.withoutFinalPeriod("ٹھیک ہے۔") == "ٹھیک ہے")
        check("chat: WhatsApp is a chat", Tuning.chatApps.contains("net.whatsapp.WhatsApp"))

        check("target: text area", Target.classify(role: "AXTextArea", editable: false, hasCaret: false, finder: false) == .text)
        check("target: an editor with a role of its own", Target.classify(role: "AXGroup", editable: true, hasCaret: true, finder: false) == .text)
        check("target: a caret alone proves nothing", ["AXWebArea", "AXSlider", "AXButton"].allSatisfy {
            Target.classify(role: $0, editable: false, hasCaret: true, finder: false) == .unknown
        })
        check("target: Finder's list, with its caret", Target.classify(role: "AXGroup", editable: false, hasCaret: true, finder: true) == .notText)
        check("target: button", Target.classify(role: "AXButton", editable: false, hasCaret: false, finder: false) == .notText)
        check("target: unclear → paste", Target.classify(role: "AXGroup", editable: false, hasCaret: false, finder: false) == .unknown)
        check("target: web page → paste", Target.classify(role: "AXWebArea", editable: false, hasCaret: false, finder: false) == .unknown)
        check("target: Finder desktop", Target.classify(role: "AXScrollArea", editable: false, hasCaret: false, finder: true) == .notText)
        check("target: Finder rename", Target.classify(role: "AXTextField", editable: false, hasCaret: true, finder: true) == .text)
    }

    // MARK: - OpenAI

    private static func keyAndErrors() {
        let good = "sk-" + String(repeating: "aB3_-", count: 8)
        check("key: good", Keychain.isWellFormed(good))
        check("key: space / injection / newline", !Keychain.isWellFormed(good + " x") && !Keychain.isWellFormed(good + ";rm")
              && !Keychain.isWellFormed(good + "\nadd"))
        check("key: hebrew letter", !Keychain.isWellFormed(good + "א"))
        check("key: wrong prefix / too short", !Keychain.isWellFormed("pk-" + good.dropFirst(3)) && !Keychain.isWellFormed("sk-abc"))

        func error(_ err: Error?, status: Int = 0, body: String = "{}") -> APIError? {
            let resp = status == 0 ? nil : HTTPURLResponse(url: Tuning.api, statusCode: status, httpVersion: nil, headerFields: nil)
            if case .failure(let e) = APIError.check(Data(body.utf8), resp, err) { return e }
            return nil
        }
        check("retry: no internet", error(URLError(.notConnectedToInternet))?.retry == true)
        check("retry: connection lost", error(URLError(.networkConnectionLost))?.retry == true)
        check("retry: timeout", error(URLError(.timedOut))?.kind == .timedOut)
        check("retry: OpenAI 503", error(nil, status: 503)?.retry == true)
        check("retry: not a bad key (401)", error(nil, status: 401)?.retry == false)
        check("retry: not no credit (429)", error(nil, status: 429, body: #"{"error":{"code":"insufficient_quota"}}"#)?.kind == .noCredit)
        check("retry: not a rejected request (400)", error(nil, status: 400)?.retry == false)
        check("error: 401 never quotes the key",
              error(nil, status: 401, body: #"{"error":{"message":"Incorrect API key provided: sk-abc***xyz"}}"#)?.detail == "HTTP 401: invalid API key")
        check("error: 404 is no model access", error(nil, status: 404)?.kind == .noModelAccess)
        check("error: 200", error(nil, status: 200, body: #"{"text":"x"}"#) == nil)
    }

    // MARK: - paste and selection

    private static func paste() {
        // a private pasteboard, never the user's
        let pb = NSPasteboard(name: .init("kol-selftest-\(ProcessInfo.processInfo.processIdentifier)"))
        let promise = Paster.Promise("שלום עולם")
        pb.clearContents()
        pb.writeObjects([promise.item()])
        check("paste: not read yet", promise.readAt == nil)
        check("paste: the app gets the text", pb.string(forType: .string) == "שלום עולם")
        check("paste: the read is noticed", promise.readAt != nil)
        pb.releaseGlobally()

        // a whole paste tells its end once, whatever the app did: read it, never read it, or the user copied meanwhile
        func board(_ name: String) -> NSPasteboard {
            let b = NSPasteboard(name: .init("kol-selftest-\(name)-\(ProcessInfo.processInfo.processIdentifier)"))
            Paster.copy("before", on: b)
            return b
        }
        let read = board("read"), unclear = board("unclear"), unread = board("unread"), taken = board("taken")
        var ends: [String: [Paster.Ending]] = [:]
        func paste(_ name: String, _ b: NSPasteboard, restore: Bool, press: () -> Void) {
            Paster.paste("new", staying: "earlier new", restore: restore, on: b, patience: 0.6, press: press) { ends[name, default: []].append($0) }
        }
        paste("read", read, restore: true) { _ = read.string(forType: .string) }
        paste("unclear", unclear, restore: false) { _ = unclear.string(forType: .string) }
        paste("unread", unread, restore: true) {}
        paste("taken", taken, restore: true) {}
        Paster.copy("the user's", on: taken)
        check("paste: not over before the app had its time", ends.isEmpty)
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        check("paste: read → the clipboard goes back", ends["read"] == [.read] && read.string(forType: .string) == "before")
        check("paste: an unclear target → the text stays", ends["unclear"] == [.read] && unclear.string(forType: .string) == "earlier new")
        check("paste: not read → the text stays, and it says so", ends["unread"] == [.unread] && unread.string(forType: .string) == "earlier new")
        check("paste: the user's own copy stays", ends["taken"] == [.clipboardTaken(read: false)] && taken.string(forType: .string) == "the user's")
        for b in [read, unclear, unread, taken] { b.releaseGlobally() }

        check("landed: a sure field that read it", Insertion.landed(.read, on: .text) == .yes && Insertion.landed(.clipboardTaken(read: true), on: .text) == .yes)
        check("landed: a read proves nothing on an unclear target", Insertion.landed(.read, on: .unknown) == .maybe)
        check("landed: the clipboard was taken first → nobody knows", Insertion.landed(.clipboardTaken(read: false), on: .text) == .maybe)
        check("landed: nobody read it", Insertion.landed(.unread, on: .text) == .no && Insertion.landed(.unread, on: .unknown) == .no)
    }

    private static func selection() {
        let vs = #"{"version":1,"isFromEmptySelection":true,"multicursorText":null,"mode":"swift"}"#
        check("selection: VS Code's line copy", Selection.isLineCopy("let x = 1\n", types: [], vscode: vs, app: "com.microsoft.VSCode"))
        check("selection: a real VS Code selection",
              !Selection.isLineCopy("let x", types: [], vscode: vs.replacingOccurrences(of: "true", with: "false"), app: "com.microsoft.VSCode"))
        check("selection: an editor's single line with its break", Selection.isLineCopy("foo()\n", types: [], vscode: nil, app: "com.jetbrains.intellij"))
        check("selection: two lines are a selection", !Selection.isLineCopy("a\nb\n", types: [], vscode: nil, app: "com.sublimetext.4"))
        check("selection: other apps are trusted", !Selection.isLineCopy("foo\n", types: [], vscode: nil, app: "com.apple.Notes"))
    }

    // MARK: - the pipeline's state

    private static func session() {
        let r = Recording(data: Data([1]), uploadName: "audio.m4a", seconds: 1, origin: .mic)
        let f = Session.upload(r)
        check("session: an upload is on its way at once", f.inFlight == r && !f.isCapturing && !f.isOver && f.kind == .upload)
        f.end()
        f.polishing()
        check("session: over stays over", f.phase == .finished && f.isOver)
        let h = Session(.hold, at: now())
        check("session: a hold starts opening", h.isCapturing && h.phase == .opening && h.readyMs == nil)
        check("session: not told before the audio", !h.told())
        check("session: the audio arrives once", h.opened(after: 120) && !h.opened(after: 300) && h.readyMs == 120)
        check("session: the user is told once", h.told() && !h.told() && h.wasTold)
        h.stop(.deviceChanged)
        check("session: stopped, and why", h.phase == .closing(readyMs: 120, ending: .deviceChanged) && h.ending == .deviceChanged
              && !h.isCapturing && h.seconds >= 0)
        check("session: audio after the stop is too late", !h.opened(after: 500))
        h.giveUp()
        h.end()
        check("session: gave up stays gave up", h.gaveUp && h.isOver)

        var ledger = AnswerLedger(capacity: 2)
        let a = UUID(), b = UUID(), c = UUID()
        check("ledger: the first answer counts, a second is a duplicate", ledger.first(a) && !ledger.first(a) && ledger.answered(a))
        check("ledger: another recording is its own", ledger.first(b) && !ledger.answered(c))
        _ = ledger.first(c)
        check("ledger: keeps only the last few", !ledger.answered(a) && ledger.answered(b) && ledger.answered(c))

        let notices = Notices()
        let capture = Capture(notices: notices, transcriber: Transcriber(notices: notices, unsent: Unsent()))
        var reached = 0
        let long = Session(.handsFree)
        capture.begin(long, limit: 0.05) { reached += 1 }
        let freed = Session(.hold)
        let other = Capture(notices: notices, transcriber: Transcriber(notices: notices, unsent: Unsent()))
        other.begin(freed, limit: 0.05) { reached += 10 }
        other.free(freed)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check("capture: a take stops at its time limit", reached == 1)
        check("capture: the limit fits one upload", Tuning.maxTakeSeconds * 48_000 / 8 < Double(AudioFile.maxBytes) * 0.9)

        var loud = Loudness()
        let voice = [Float](repeating: 0.1, count: 48_000)
        voice.withUnsafeBufferPointer { loud.add($0.baseAddress!, count: 48_000, rate: 48_000) }
        let out = { (seconds: Double, damaged: Bool, l: Loudness) in
            TakeOutput(url: URL(fileURLWithPath: "/nonexistent"), seconds: seconds, peakDb: -20, loudness: l, damaged: damaged)
        }
        check("take: worth sending", out(1, false, loud).verdict(opened: true) == .send)
        check("take: never opened", out(1, false, loud).verdict(opened: false) == .neverOpened)
        check("take: a hole in the file", out(1, true, loud).verdict(opened: true) == .damaged)
        check("take: silence", out(1, false, Loudness()).verdict(opened: true) == .silent)
        check("take: too short", out(0.1, false, loud).verdict(opened: true) == .tooShort)

        let offer = Offer(url: URL(fileURLWithPath: "/nonexistent.ogg"))
        check("offer: stands while its pill shows", offer.stands(pillOwner: offer.token))
        check("offer: gone once another pill took over", !offer.stands(pillOwner: NSObject()) && !offer.stands(pillOwner: nil))

        let u = Unsent()
        var changes = 0
        u.onChange = { changes += 1 }
        u.keep(r)
        u.resolved(UUID())
        check("unsent: another answer keeps it", u.recording?.id == r.id)
        u.resolved(r.id)
        check("unsent: its own late answer drops it", u.recording == nil && changes == 2)
        u.keep(r)
        check("unsent: taken for a resend", u.take()?.id == r.id && u.recording == nil)
        u.drop()

        check("polish: a dictation keeps its words", PolishOutcome.words("x", .none).style == .dictated && PolishOutcome.words("x", .none).keptInHistory)
        check("polish: a request on a selection replaces it, unkept",
              PolishOutcome.wake("x", onSelection: true).style == .replace && !PolishOutcome.wake("x", onSelection: true).keptInHistory)
        check("polish: only a request on a selection skips the line",
              PolishOutcome.wake("x", onSelection: true).onSelection && PolishOutcome.wakeMissed(.failed(onSelection: true)).onSelection
              && !PolishOutcome.wake("x", onSelection: false).onSelection && !PolishOutcome.words("x", .none).onSelection)
        check("polish: a snippet is exact, unkept", PolishOutcome.snippet("x").style == .exact && !PolishOutcome.snippet("x").keptInHistory)

        // the plan: what reaches the text model, with it on and off
        let he = ["he", "en"]
        Prefs.shared.snippets = [Snippets.Item(phrase: "החתימה שלי", text: "בברכה")]
        defer { Prefs.shared.snippets = [] }
        let plan = { (raw: String, on: Bool) in Polish.plan(raw, languages: he, textModel: on) }
        check("plan: the wake word → a request", plan("תשלח לי את הקובץ, פימו תנסח בנימוס", true) == .wake)
        check("plan: the wake word alone", plan("פימו", true) == .wakeAlone)
        check("plan: a layout word → the model", plan("שלום שורה חדשה להתראות", true) == .layout)
        check("plan: plain words → as said", plan("שלום להתראות", true) == .asSaid(.none))
        check("plan: a snippet", plan("החתימה שלי", true) == .snippet("בברכה") && plan("החתימה שלי", false) == .snippet("בברכה"))
        check("plan: model off → the wake word is words, said why", plan("תשלח לי את הקובץ, פימו תנסח בנימוס", false) == .asSaid(.wakeOff)
              && plan("פימו", false) == .asSaid(.wakeOff))
        check("plan: model off → no layout", plan("שלום שורה חדשה להתראות", false) == .asSaid(.modelOff))
        check("polish: a miss has no text", PolishOutcome.wakeMissed(.noRequest).text == nil)
    }

    /// Dictations go in in the order they were recorded, one at a time, whatever happens to the others.
    private static func delivery() {
        /// A line whose deliveries are finished by hand. `started`: which ones began, in order.
        @MainActor final class Bench {
            let line = DeliveryLine()
            var started: [Int] = [], running: [Int] = [], overlapped = false
            private var finish: [() -> Void] = []
            func take(at t: Double = now()) -> Session {
                let s = Session(.hold, at: t)
                s.stop(.asked)
                line.join(s)
                return s
            }
            func job(_ n: Int) -> DeliveryLine.Job {
                { [self] done in
                    if !running.isEmpty { overlapped = true }
                    started.append(n)
                    running.append(n)
                    finish.append { self.running.removeAll { $0 == n }; done() }
                }
            }
            func finishNext() { if !finish.isEmpty { finish.removeFirst()() } }
            func finishAll() { while !finish.isEmpty { finishNext() } }
        }

        let two = Bench()
        let long = two.take(), short = two.take()
        two.line.settle(short, with: two.job(2))
        check("line: a short answer waits for the long one before it", two.started.isEmpty)
        two.line.settle(long, with: two.job(1))
        check("line: the long one first, alone", two.started == [1])
        two.finishNext()
        check("line: then the short one", two.started == [1, 2])
        two.finishAll()

        let one = Bench()
        one.line.settle(one.take(), with: one.job(1))
        check("line: a single dictation goes in at once", one.started == [1])

        let ten = Bench()
        let takes = (0..<10).map { _ in ten.take() }
        for i in takes.indices.reversed() { ten.line.settle(takes[i], with: ten.job(i)) }
        ten.finishAll()
        check("line: ten answered in reverse keep their order", ten.started == Array(0..<10) && !ten.overlapped)
        check("line: empty again", ten.line.batchStart == nil && ten.line.onItsWay == nil)

        let gaps = Bench()
        let g = (0..<5).map { _ in gaps.take() }
        for i in [4, 3, 1] { gaps.line.settle(g[i], with: gaps.job(i)) }
        g[0].end()       // silence, or an error
        check("line: the next one starts only after the end was told", gaps.started.isEmpty)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        check("line: an end without a text lets the next one in", gaps.started == [1])
        g[2].giveUp()    // no answer in time, in the middle
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        gaps.finishAll()
        check("line: a give-up in the middle doesn't stop the rest", gaps.started == [1, 3, 4] && !gaps.overlapped)
        gaps.line.settle(g[2], with: gaps.job(2))
        check("line: a place given up is not taken again", gaps.started == [1, 3, 4])

        let twice = Bench()
        let first = twice.take(), second = twice.take()
        twice.line.settle(second, with: twice.job(2))
        twice.line.settle(second, with: twice.job(20))
        twice.line.settle(second)
        second.end()
        twice.line.settle(first, with: twice.job(1))
        first.end()
        twice.finishAll()
        check("line: a place is settled once", twice.started == [1, 2])
        let calls = Bench()
        var dones: [() -> Void] = []
        let c = (0..<3).map { _ in calls.take() }
        calls.line.settle(c[0]) { dones.append($0) }
        calls.line.settle(c[1], with: calls.job(1))
        calls.line.settle(c[2], with: calls.job(2))
        dones[0]()
        dones[0]()
        check("line: a delivery finishes once", calls.started == [1])

        let aside = Bench()
        let a = aside.take(), b = aside.take()
        aside.line.between(aside.job(100))
        check("line: work on the clipboard runs at once when it is free", aside.started == [100])
        aside.line.settle(a, with: aside.job(1))
        check("line: no paste during it", aside.started == [100])
        aside.finishNext()
        aside.line.settle(b, with: aside.job(2))
        aside.line.between(aside.job(101))
        check("line: and it never runs during a paste", aside.started == [100, 1])
        aside.finishAll()
        check("line: it goes before the next paste", aside.started == [100, 1, 101, 2] && !aside.overlapped)

        // the session's side: waiting for a turn, and its end told once
        var over = 0
        let w = Session(.hold)
        w.onOver = { over += 1 }
        w.stop(.asked)
        var fired = false
        w.arm(after: 0.02) { fired = true }
        w.waitForTurn()
        RunLoop.current.run(until: Date().addingTimeInterval(0.06))
        check("session: no watchdog while it waits its turn", !fired && w.phase == .waiting && w.isOnItsWay && over == 0)
        w.end()
        w.end()
        w.giveUp()
        check("session: its end is told once", over == 1 && w.phase == .finished && !w.isOnItsWay)

        // the pill goes back to what is still on its way, never over a recording
        let notices = Notices()
        check("pill: nothing on its way → it leaves", notices.pill.next?() == nil)
        let sending = Session.upload(Recording(data: Data(), uploadName: "audio.m4a", seconds: 1, origin: .mic))
        notices.onItsWay = { sending }
        check("pill: back to the dictation on its way", notices.pill.next?()?.owner === sending && notices.pill.next?()?.kind == .busy)
        notices.capturing = { Session(.hold) }
        check("pill: a recording in progress is never covered", notices.pill.next?() == nil)

        // a failed recording outlives a success of its own batch
        let batch = Bench()
        let failing = batch.take(at: now() - 5), fine = batch.take()
        let u = Unsent()
        u.keep(Recording(data: Data(), uploadName: "audio.m4a", seconds: 80, origin: .mic))
        let since = batch.line.batchStart(for: fine)
        failing.end()
        check("line: a batch lasts until the line is empty", batch.line.batchStart == failing.startedAt)
        u.drop(keptBefore: since)
        check("unsent: a success of the same batch keeps it", u.recording != nil)
        fine.end()
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        let later = batch.take()
        u.drop(keptBefore: batch.line.batchStart(for: later))
        check("unsent: a dictation begun after the failure drops it", batch.line.batchStart == later.startedAt && u.recording == nil)

        check("clipboard: results that went nowhere stay together", Insertion.joined(nil, "שלום") == "שלום"
              && Insertion.joined("שלום.", "מה נשמע") == "שלום. מה נשמע")
    }

    /// By the time of recording, whenever the answer came.
    private static func history() {
        typealias E = History.Entry
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let old = try? JSONDecoder().decode([E].self, from: Data(#"[{"at":0,"text":"x"}]"#.utf8))
        check("history: a file from before the Mac's mark still opens", old?.count == 1 && old?[0].fromMac == nil)
        let mac = E(at: t, text: "mac", fromMac: true)
        let again = (try? JSONEncoder().encode([mac])).flatMap { try? JSONDecoder().decode([E].self, from: $0) }
        check("history: the Mac's mark is kept", again?.first?.fromMac == true
              && History.inserting(mac, into: [E(at: t, text: "x")]).first?.fromMac == true)
        func add(_ list: [E], _ text: String, _ s: Double) -> [E] { History.inserting(E(at: t.addingTimeInterval(s), text: text), into: list) }
        let late = add(add(add([], "a", 0), "c", 20), "b", 10)
        check("history: a late answer goes to its own place", late.map(\.text) == ["c", "b", "a"])
        let same = add(add(add([], "1", 0), "2", 0), "3", 0)
        check("history: the same time, still in order and told apart", same.map(\.text) == ["3", "2", "1"] && Set(same.map(\.at)).count == 3)
        let week = History.maxAge
        check("history: over a week goes", History.trimmed(add(add([], "new", 0), "old", -week - 1), now: t).map(\.text) == ["new"])
        let many = (0..<History.maxCount).reduce([E]()) { add($0, "\($1)", Double($1)) }
        let over100 = History.trimmed(add(many, "late", 0.5), now: t)
        check("history: over a hundred, the oldest goes", over100.count == History.maxCount && over100.last?.text == "late"
              && over100.first?.text == "\(History.maxCount - 1)")
    }

    private static func prefs() {
        check("selftest: settings in memory", Prefs.shared.inMemory)
        check("selftest: the log goes to stderr, never Kol.log", Log.sink == .stderr)
        let d = Prefs.Memory()
        let p = Prefs(d)
        check("prefs: defaults", p.textModel && !p.historyShowsCost && p.chatNoPeriod && p.lowerVolume && p.keepHistory && p.downloads == .transcribe
              && !p.downloadsAnswered && p.dictionary.isEmpty)
        p.dictionary = [" deploy ", "API", "api", ""]
        check("prefs: dictionary trimmed, once each", p.dictionary == ["deploy", "API"])
        d.set(1, forKey: "warmMicUntil")
        d.set(false, forKey: "cleanup")
        p.usageDays = ["2026-12-01": [100, 40, 3], "2026-12-02": [50, 20, 1]]
        p.migrate()
        check("prefs: removed features' keys go, nothing else is decided", d.object(forKey: "warmMicUntil") == nil
              && !p.setupDone && p.dictionary == ["deploy", "API"])
        check("prefs: the old layout switch goes", d.object(forKey: "cleanup") == nil && p.textModel)
        check("prefs: the transcription counter starts from the dictations", p.transcribedDays == ["2026-12-01": 40, "2026-12-02": 20])
        p.transcribedDays["2026-12-03"] = 9
        p.migrate()
        check("prefs: … only once", p.transcribedDays["2026-12-03"] == 9)
        let fresh = Prefs(Prefs.Memory())
        fresh.migrate()
        check("prefs: a new Mac starts the wizard, dictionary empty", !fresh.setupDone && fresh.dictionary.isEmpty)
        p.pillSpot = .init(x: 0.25, y: 40, top: true)
        check("prefs: the pill's spot", p.pillSpot.map { $0.x == 0.25 && $0.y == 40 && $0.top } == true)
        p.pillSpot = nil
        check("prefs: the pill's spot reset", p.pillSpot == nil)
    }

    // MARK: - audio

    private static func audio() {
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
        var breath = Loudness()   // measured: a silent hold with exactly 0.04s above the line
        breath.add(silent, count: 46_080, rate: 48_000); breath.add(loud, count: 1_920, rate: 48_000)
        check("voice: a breath (0.04s) is not sent", !breath.hasVoice)
        var small = Loudness()    // the Mac's sound: 512-frame buffers, each shorter than one window
        let chunk = [Float](repeating: 0.1, count: 512)
        for _ in 0..<94 { small.add(chunk, count: 512, rate: 48_000) }   // about 1s
        check("loudness: short buffers add up", abs(small.seconds(above: -45) - 1.0) < 0.03 && small.hasVoice)
        check("loudness: the noise is the quiet part", talk.floor < -70)
        check("loudness: empty", Loudness().floor == -120)

        check("tail: longer than one 0.1s audio chunk", Tuning.tail > 0.1)
        check("tail: short enough not to slow the paste", Tuning.tail <= 0.5)
        check("level: silence / loud / floor", Pill.normalize(0) == 0 && Pill.normalize(1) == 1 && Pill.normalize(Float(pow(10, -55.0 / 20))) < 0.01)

        // a Take writes what it is fed, and measures only the sound after `quietUntil`
        guard let take = try? Take(rate: 48_000, t0: 0, onFirst: nil),
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false) else {
            return check("take: could be made", false)
        }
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
        check("take: whole, uploaded as audio.*", out?.damaged == false && out?.uploadName == "audio.m4a")
        check("take: read into RAM deletes the file", out?.read() != nil && !FileManager.default.fileExists(atPath: take.url.path))
        if let t2 = try? Take(rate: 48_000, t0: 0, onFirst: nil) {
            check("take: not saved deletes the file", t2.finish(save: false) == nil && !FileManager.default.fileExists(atPath: t2.url.path))
        }
        // a folder of its own: the temp folder is shared with a running Kol, whose recording must not be swept
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kol-check-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let left = dir.appendingPathComponent("kol-\(UUID().uuidString).m4a"), other = dir.appendingPathComponent("notes.m4a")
        try? Data([0]).write(to: left)
        try? Data([0]).write(to: other)
        Take.sweepLeftovers(in: dir)
        check("take: a recording left by a crash is deleted at launch", !FileManager.default.fileExists(atPath: left.path))
        check("take: other files stay", FileManager.default.fileExists(atPath: other.path))
        try? FileManager.default.removeItem(at: dir)
    }

    /// One recording at most, and its bytes really leave the RAM. A real player opens them, without a sound.
    private static func lastRecording() {
        guard let take = try? Take(rate: 48_000, t0: 0, onFirst: nil),
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 48_000) else { return check("last: could be made", false) }
        buf.frameLength = 48_000   // a second of digital silence
        take.write(buf, at: 0)
        guard let m4a = take.finish(save: true)?.read() else { return check("last: could be made", false) }

        var freed: [String] = [], failures = 0, changes = 0
        func audio(_ name: String, _ bytes: Data) -> Data {
            let p = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 1)
            bytes.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: bytes.count)
            return Data(bytesNoCopy: p, count: bytes.count, deallocator: .custom { p, _ in p.deallocate(); freed.append(name) })
        }
        func rec(_ d: Data) -> Recording { Recording(data: d, uploadName: "audio.m4a", seconds: 1, origin: .mic) }
        let last = LastRecording(start: { _ in true })
        last.onChange = { changes += 1 }
        last.onFailure = { _ in failures += 1 }
        last.play()
        check("last: nothing kept, nothing plays", last.info == nil && changes == 0 && failures == 0)
        autoreleasepool { last.keep(rec(audio("a", m4a)), seconds: 1); last.play() }
        check("last: Kol's own m4a plays", last.info?.playingSince != nil && failures == 0)
        last.stop()
        check("last: stopped, still kept", last.info?.seconds == 1 && last.info?.playingSince == nil && freed.isEmpty)
        autoreleasepool { last.play(); last.keep(rec(audio("b", m4a)), seconds: 2) }
        check("last: a new one replaces it, and it stops", last.info?.seconds == 2 && last.info?.playingSince == nil)
        check("last: the old one left the RAM, player and all", freed == ["a"])
        autoreleasepool { last.play(); last.clear() }
        check("last: cleared, nothing is kept", last.info == nil && freed == ["a", "b"])
        autoreleasepool { last.keep(rec(Data([1, 2, 3])), seconds: 1); last.play() }
        check("last: what can't be played says so", failures == 1 && last.info?.playingSince == nil && last.info != nil)
        let sent = rec(m4a), esc = rec(m4a)
        last.keep(sent, seconds: 1)
        check("last: on its way, nothing to send", last.info?.waits == false && last.toSend == nil)
        last.mark(sent.id, waits: true)
        check("last: it could not be sent, so it can be again", last.toSend == sent)
        last.mark(sent.id, waits: false)
        check("last: it became text", last.toSend == nil && last.info != nil)
        last.keep(esc, seconds: 1, waits: true)
        last.mark(sent.id, waits: false)
        check("last: a cancelled one waits, whatever an older one's answer", last.toSend == esc && last.info?.at == esc.at)
        last.clear()
        check("last: cleared, nothing to send", last.toSend == nil)
        Loc.with(.en) {
            check("last: the question names all that goes", HistoryPage.question(texts: 0, recording: true) == "Delete the last recording?"
                  && HistoryPage.question(texts: 5, recording: true) == "Delete all 5 texts and the recording?"
                  && HistoryPage.question(texts: 5, recording: false) == "Delete all 5 texts?")
        }
    }

    // MARK: - files

    private static func files() {
        do {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let now = f.date(from: "2026-12-20 12:00:00")!
            let log = "2026-11-01 09:00:00 old\n  continued old\n2026-12-10 09:00:00 recent\n  continued recent\n2026-12-20 11:00:00 today\n"
            check("log: lines past two weeks are dropped, with their continuations",
                  Log.trimmed(log, now: now) == "2026-12-10 09:00:00 recent\n  continued recent\n2026-12-20 11:00:00 today\n")
            check("log: nothing to drop leaves it as it was", Log.trimmed("2026-12-20 11:00:00 a\n", now: now) == "2026-12-20 11:00:00 a\n")
            check("log: over the size, the oldest lines go first",
                  Log.trimmed("2026-12-19 10:00:00 aaaa\n2026-12-20 11:00:00 b\n", now: now, maxBytes: 30) == "2026-12-20 11:00:00 b\n")
        }
        check("file: .opus is accepted", AudioFile.isAccepted(URL(fileURLWithPath: "/x/PTT-2026.opus")))
        check("file: a picture is not", !AudioFile.isAccepted(URL(fileURLWithPath: "/x/photo.jpg")))
        check("file: .aac is not (OpenAI refuses it)", !AudioFile.isAccepted(URL(fileURLWithPath: "/x/a.aac")))
        check("file: .opus goes out as .ogg", AudioFile.uploadName("OPUS") == "audio.ogg")
        check("file: never the user's own name", AudioFile.uploadName("m4a") == "audio.m4a")
        check("file: types", AudioFile.mime("audio.ogg") == "audio/ogg" && AudioFile.mime("audio.m4a") == "audio/mp4"
              && AudioFile.mime("audio.wav") == "audio/wav")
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
        check("ogg: not an ogg / empty", AudioFile.oggSeconds(Data(repeating: 7, count: 500)) == nil && AudioFile.oggSeconds(Data()) == nil)
        let shortOgg = ogg(opusHead, last: 3 * 48_000 + 312)   // from disk, a long file: only its head and its end are read
        let longOgg = shortOgg.prefix(47) + Data(repeating: 0, count: 200_000) + shortOgg.dropFirst(47)
        for (name, d) in [("short", shortOgg), ("long", longOgg)] {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("kol-check-\(UUID().uuidString).opus")
            try? d.write(to: u)
            check("ogg: \(name) file's length from disk", abs((AudioFile.seconds(u) ?? 0) - 3) < 0.001)
            try? FileManager.default.removeItem(at: u)
        }

        let t0 = Date()
        check("downloads: a new voice message", DownloadsWatcher.isCandidate("PTT-1.opus", regular: true, created: t0, since: t0))
        check("downloads: still downloading", !DownloadsWatcher.isCandidate("a.mp3.crdownload", regular: true, created: t0, since: t0))
        check("downloads: Safari's folder", !DownloadsWatcher.isCandidate("a.m4a.download", regular: false, created: t0, since: t0))
        check("downloads: hidden", !DownloadsWatcher.isCandidate(".tmp.ogg", regular: true, created: t0, since: t0))
        check("downloads: an old file moved in", !DownloadsWatcher.isCandidate("old.ogg", regular: true, created: t0.addingTimeInterval(-3600), since: t0))
        check("downloads: not audio", !DownloadsWatcher.isCandidate("report.pdf", regular: true, created: t0, since: t0))
        check("downloads: never a video, unasked", ["clip.mp4", "clip.webm", "clip.mpeg"].allSatisfy {
            !DownloadsWatcher.isCandidate($0, regular: true, created: t0, since: t0) && AudioFile.isAccepted(URL(fileURLWithPath: "/x/\($0)")) })
        typealias F = FileTranscription
        check("auto: short, from WhatsApp", F.autoTranscribe(front: "net.whatsapp.WhatsApp", seconds: 40, bytes: 0))
        check("auto: long, from WhatsApp → asked", !F.autoTranscribe(front: "net.whatsapp.WhatsApp", seconds: 301, bytes: 0))
        check("auto: from the browser → asked", !F.autoTranscribe(front: "com.google.Chrome", seconds: 40, bytes: 0))
        check("auto: length unknown, small", F.autoTranscribe(front: "ru.keepcoder.Telegram", seconds: nil, bytes: 200_000))
        check("auto: length unknown, big → asked", !F.autoTranscribe(front: "ru.keepcoder.Telegram", seconds: nil, bytes: 5_000_000))
        check("card: a short text still stays 8s", Card.readingTime("שלום") > 8 && Card.readingTime("שלום") < 9)
        check("card: a long text stays at most 2 minutes", Card.readingTime(String(repeating: "מילה ", count: 2000)) == 120)

        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let day: TimeInterval = 24 * 3600
        let days = History.byDay([0, -3600, -day, -2 * day, -2 * day - 60].map { History.Entry(at: noon.addingTimeInterval($0), text: "x") })
        check("history: a group per day, newest first", days.map(\.entries.count) == [2, 1, 2] && days[0].day > days[1].day)
        check("history: nothing → no days", History.byDay([]).isEmpty)
        check("usage: saved time", Usage.Total(words: 400, seconds: 180, count: 1).savedMinutes == 7)
        check("usage: never negative", Usage.Total(words: 10, seconds: 600, count: 1).savedMinutes == 0)
        check("usage: an hour costs 27 cents", abs(Usage.Total(transcribed: 3600).dollars - 0.27) < 0.0001)
        let saved = (Prefs.shared.usageDays, Prefs.shared.transcribedDays)
        Prefs.shared.usageDays = [:]
        Prefs.shared.transcribedDays = [:]
        Usage.addTranscribed(30)
        Usage.addTranscribed(90)
        Usage.addTranscribed(0)
        check("usage: billed seconds add up per day", Usage.total(.today).transcribed == 120 && Usage.total(.today).words == 0
              && !Usage.total(.all).isEmpty)
        Prefs.shared.usageDays = saved.0
        Prefs.shared.transcribedDays = saved.1
        Loc.with(.en) {
            check("usage: minutes, then hours", HistoryPage.duration(610) == ("10", "minutes") && HistoryPage.duration(20) == ("1", "minute")
                  && HistoryPage.duration(0) == ("0", "minutes") && HistoryPage.duration(3.4 * 3600).number == ltr("3.4"))
            check("usage: dollars", HistoryPage.dollars(0.19) == ltr("$0.19") && HistoryPage.dollars(0.001) == ltr("<$0.01")
                  && HistoryPage.dollars(0) == ltr("$0") && HistoryPage.dollars(12.4) == ltr("$12.40"))
        }
    }

    // MARK: - the UI

    /// Every window state, keys tab, wizard screen and the pills draw words in both languages, and an English one has
    /// no Hebrew letter (but "עברית", the language switch's own name). Read back from what is really drawn.
    private static func ui() {
        let hebrew = { (s: String) in s.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) } }
        for language in UILanguage.allCases {
            Loc.with(language) {
                for (name, make) in Snapshot.all {
                    guard let scene = make() else { check("ui (\(language)) \(name): a scene", false); continue }
                    let text = Snapshot.drawnText(scene)
                    check("ui (\(language)) \(name): draws words", text.contains { $0.isLetter })
                    if language == .en {
                        // the language switch's own name; in "bilingual" the Hebrew commands, said in Hebrew
                        let said = ["עברית", "מקף", "קו תחתון", "סלש"]
                        let stray = said.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
                        check("ui (en) \(name): no Hebrew letters", !hebrew(stray))
                    } else if name != "setup hello" {   // the greeting draws "hello", then שלום, as strokes
                        check("ui (he) \(name): in Hebrew", hebrew(text))
                    }
                }
            }
        }
        Loc.with(.en) { check("ui: English tiles", WindowPage.allCases.map(\.title) == ["Settings", "Keys & Instructions", "History"]) }
        Loc.with(.he) { check("ui: Hebrew tiles", WindowPage.allCases.map(\.title) == ["הגדרות", "מקשים והוראות", "היסטוריה"]) }
        Loc.with(.en) { check("ui: the key note in English", KeyEntry.Note.malformed.text.hasSuffix("sk-")) }
    }
}

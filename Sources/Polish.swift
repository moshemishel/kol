import Foundation

/// What a dictation's words become before they go in.
enum PolishOutcome {
    /// The words as said, or with the spoken layout done.
    case words(String, Layout)
    /// A saved phrase, said alone: its saved text.
    case snippet(String)
    /// The wake word's request, done: on the selected text (it replaces it), or on what was said.
    case wake(String, onSelection: Bool)
    /// The wake word, but nothing came of it: nothing goes in.
    case wakeMissed(Miss)

    enum Layout: String {
        case none = "as said", done = "layout", failed = "layout failed", timedOut = "layout timed out"
        case modelOff = "text model off"
        /// The wake word was said, but the text model is off: the words go in as said, and the pill says why.
        case wakeOff = "wake word, text model off"
    }
    enum Miss: Equatable { case noRequest, selectionTooLong, failed(onSelection: Bool) }

    /// The text to put in, if any.
    var text: String? {
        switch self {
        case .words(let t, _), .snippet(let t), .wake(let t, _): t
        case .wakeMissed: nil
        }
    }

    /// For the log.
    var label: String {
        switch self {
        case .words(_, let l): l.rawValue
        case .snippet: "snippet"
        case .wake(_, let sel): sel ? "wake on selection" : "wake"
        case .wakeMissed(let m): "wake missed: \(m)"
        }
    }
}

/// The text model's part of a dictation. The wake word anywhere → the whole dictation is a request (on the selection
/// if there is one); else a saved snippet; else the words, with spoken layout only when a layout command was said
/// (the transcriber already punctuates: the model is not called otherwise). With the text model off (a setting),
/// nothing here reaches it: snippets still work, everything else goes in as said.
/// Digits read out in a row are written as digits (SpokenDigits, local) in the words, never in a snippet or a request's result.
@MainActor enum Polish {
    /// What a dictation's words call for — decided before anything is sent.
    enum Plan: Equatable {
        case wake, wakeAlone, snippet(String), layout
        case asSaid(PolishOutcome.Layout)
    }

    static func plan(_ raw: String, languages: [String], textModel: Bool) -> Plan {
        let wake = Wake.mentioned(in: raw, languages: languages)
        if wake, textModel { return Wake.alone(in: raw, languages: languages) ? .wakeAlone : .wake }
        if let s = Snippets.match(raw) { return .snippet(s.text) }
        if wake { return .asSaid(.wakeOff) }
        guard textModel else { return .asSaid(.modelOff) }
        return SpokenCommands.said(in: raw, languages: languages) ? .layout : .asSaid(.none)
    }

    typealias SelectionReader = (_ found: @escaping (String?) -> Void) -> Void

    /// selection: reads what is selected; nil for a resend from Kol's own window — what is selected there is not what
    /// the user meant.
    /// working: the wake word was heard, the model is on it (the pill says so). done on main.
    static func run(_ raw: String, key: String, selection: SelectionReader?, working: () -> Void,
                    done: @escaping (PolishOutcome) -> Void) {
        let ctx = Prompts.Context.current
        switch plan(raw, languages: ctx.languages, textModel: Prefs.shared.textModel) {
        case .wakeAlone: return done(.wakeMissed(.noRequest))
        case .snippet(let text): return done(.snippet(text))
        case .asSaid(let why): return done(.words(SpokenDigits.written(raw), why))
        case .layout: return layout(raw, ctx, key, done)
        case .wake:
            working()
            guard let selection else { return instruct(raw, ctx, key, done) }
            return selection { selected in   // the keys are up by now: a ⌘C can't mix with them
                guard let selected else { return instruct(raw, ctx, key, done) }
                guard selected.count <= Tuning.commandMaxChars else { return done(.wakeMissed(.selectionTooLong)) }
                OpenAIClient.chat(system: Prompts.command(ctx), user: Prompts.selection(selected, instruction: raw),
                                  timeout: Tuning.commandTimeout, label: "command", key: key) { reply in
                    if case .text(let t) = reply { done(.wake(t, onSelection: true)) }
                    else { done(.wakeMissed(.failed(onSelection: true))) }
                }
            }
        }
    }

    private static func layout(_ raw: String, _ ctx: Prompts.Context, _ key: String, _ done: @escaping (PolishOutcome) -> Void) {
        OpenAIClient.chat(system: Prompts.cleanup(ctx), user: Prompts.transcript(raw), timeout: Tuning.cleanupTimeout,
                          label: "cleanup", key: key) { reply in
            switch reply {
            case .text(let t): done(.words(SpokenDigits.written(t), .done))
            case .failed: done(.words(SpokenDigits.written(raw), .failed))       // the words as said: never lost to a slow model
            case .timedOut: done(.words(SpokenDigits.written(raw), .timedOut))
            }
        }
    }

    private static func instruct(_ raw: String, _ ctx: Prompts.Context, _ key: String, _ done: @escaping (PolishOutcome) -> Void) {
        OpenAIClient.chat(system: Prompts.instruct(ctx), user: Prompts.dictation(raw), timeout: Tuning.commandTimeout,
                          label: "instruct", key: key) { reply in
            if case .text(let t) = reply { done(.wake(t, onSelection: false)) }
            else { done(.wakeMissed(.failed(onSelection: false))) }
        }
    }
}

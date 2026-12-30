import CoreGraphics

/// What the keys mean. Pure: a key event and the time go in; what to do with the event and the user's intents come
/// out. The event tap asks it about every event and answers at once (swallow or pass); the intents run afterwards on
/// main, never inside the tap. It keeps its own idea of the recording so it can answer in the tap; the coordinator
/// sets `mode` whenever a recording starts or ends for another reason (an error, a time limit).
///
///   Right ⌥ held           → a dictation; released before 0.5s it is a tap (nothing sent). A tap that began while a
///                            file was offered takes it, and doesn't start a double-tap
///   tap, then Right ⌥      → hands-free; Right ⌥ again finishes
///   Right ⌥ + Right ⌘      → listening to the Mac (either order); Right ⌥ (or Right ⌘ again) finishes.
///                            During a hold with words, Right ⌘ hands what was said over as the listening's instruction.
///   Esc / Delete           → cancel, swallowed (while listening to the Mac only Esc: Delete is typing elsewhere)
///   another key in a hold  → in its first 0.5s it is an ⌥ shortcut: cancel. Later it is a slip: swallowed, so it
///                            neither cancels nor types — except ⌘ shortcuts, which pass without the held ⌥.
struct Gestures {
    enum Mode: Equatable { case idle, holding(since: Double), handsFree, listening }

    enum Intent: Equatable {
        case startHold(at: Double)
        case startHandsFree(at: Double)
        case keep                    // a hold released: send it
        case finish                  // Right ⌥ again, in hands-free or listening: send it
        case cancel(notice: Bool)    // notice: a cancel the user may not have meant says so
        case tap(takesOffer: Bool)   // a short press: nothing is sent; takesOffer: a file was offered at its press
        case listen
        case handOver                // a hold becomes the instruction for the listening that starts now
        case endPlacement            // the pill was being dragged: ↩ / Esc / Right ⌥ drop it
        case closeCard
    }

    /// Read from the screen at the moment of the event.
    /// asked: a card the user waits for, so Esc is its own. unasked: it came up while they may be typing (a dictation that
    /// was probably pasted): Esc closes it and still reaches the app.
    enum CardOnScreen { case none, asked, unasked }
    struct Context { var placing = false; var card = CardOnScreen.none; var offered = false }

    var mode = Mode.idle
    private var lastTapUp = -Double.infinity
    private var offeredAtPress = false   // the press was made while a file was offered

    mutating func handle(_ event: KeyEvent, at t: Double, _ context: Context = Context()) -> (KeyAnswer, [Intent]) {
        switch event {
        case .rightOption(let down, let flags):
            return (.pass, down ? rightOptionDown(flags, at: t, context) : rightOptionUp(at: t))
        case .modifier(let code, let flags):
            return (.pass, modifier(code, flags, at: t))
        case .key(let code, let flags):
            return key(code, flags, at: t, context)
        }
    }

    static func cancels(_ code: Int64) -> Bool {
        code == KeyCode.esc || code == KeyCode.delete || code == KeyCode.forwardDelete
    }

    // MARK: - the rules

    private mutating func rightOptionDown(_ flags: UInt64, at t: Double, _ c: Context) -> [Intent] {
        var out: [Intent] = c.placing ? [.endPlacement] : []
        switch mode {
        case .handsFree, .listening:
            mode = .idle
            return out + [.finish]
        case .holding:
            return out   // a second down without an up: the up was missed; the hold goes on
        case .idle:
            break
        }
        if flags & KeyCode.rightCommandBit != 0 {   // Right ⌘ held, then Right ⌥
            mode = .listening
            return out + [.listen]
        }
        if t - lastTapUp < Tuning.doubleTapWindow {
            lastTapUp = -.infinity
            mode = .handsFree
            out.append(.startHandsFree(at: t))
        } else {
            mode = .holding(since: t)
            offeredAtPress = c.offered
            out.append(.startHold(at: t))
        }
        return out
    }

    private mutating func rightOptionUp(at t: Double) -> [Intent] {
        guard case .holding(let since) = mode else { return [] }
        mode = .idle
        if t - since < Tuning.tapMax {
            lastTapUp = offeredAtPress ? -.infinity : t   // a tap that takes the offer is not a double-tap's first half
            return [.tap(takesOffer: offeredAtPress)]
        }
        return [.keep]
    }

    private mutating func modifier(_ code: Int64, _ flags: UInt64, at t: Double) -> [Intent] {
        let combo = code == KeyCode.rightCommand && flags & KeyCode.rightCommandBit != 0 && flags & KeyCode.rightOptionBit != 0
        switch mode {
        case .listening where combo:
            mode = .idle
            return [.finish]
        case .holding(let since) where combo:
            mode = .listening
            // what was said so far is the instruction; at the very start it is only the start of the combo
            return t - since >= Tuning.tapMax ? [.handOver] : [.cancel(notice: false), .listen]
        case .idle where combo:
            mode = .listening
            return [.listen]
        case .holding(let since) where t - since < Tuning.tapMax:   // another modifier at the start: a shortcut
            mode = .idle
            return [.cancel(notice: true)]
        default:
            return []
        }
    }

    private mutating func key(_ code: Int64, _ flags: UInt64, at t: Double, _ c: Context) -> (KeyAnswer, [Intent]) {
        if c.placing {
            return [KeyCode.esc, KeyCode.ret, KeyCode.enter].contains(code) ? (.swallow, [.endPlacement]) : (.pass, [])
        }
        if mode == .idle {
            guard code == KeyCode.esc, c.card != .none else { return (.pass, []) }
            return (c.card == .asked ? .swallow : .pass, [.closeCard])
        }
        // listening runs for minutes while the user types elsewhere: there Delete is typing, and only Esc cancels
        if mode == .listening ? code == KeyCode.esc : Self.cancels(code) {
            mode = .idle
            return (.swallow, [.cancel(notice: true)])
        }
        guard case .holding(let since) = mode else { return (.pass, []) }
        if flags & KeyCode.rightOptionBit == 0 || t - since < Tuning.tapMax {
            mode = .idle   // ⌥ already up means its release was missed: never leave the keyboard blocked
            return (.pass, [.cancel(notice: true)])
        }
        guard flags & CGEventFlags.maskCommand.rawValue != 0 else { return (.swallow, []) }
        var raw = flags & ~KeyCode.rightOptionBit                   // ⌘⇥ stays ⌘⇥, not ⌘⌥⇥
        if raw & KeyCode.leftOptionBit == 0 { raw &= ~CGEventFlags.maskAlternate.rawValue }
        return (.retag(flags: raw), [])
    }
}

import Cocoa

/// A dictation's text on its way into the app in front — and where it stays when there is nowhere for it: on the
/// clipboard and in the card. Never two at a time: the delivery line calls it.
@MainActor final class Insertion {
    private let notices: Notices
    /// What dictations that went nowhere left on the clipboard, and when: the next one is added to it.
    private var left: (text: String, at: Double)?

    init(notices: Notices) { self.notices = notices }

    /// A new batch of dictations forgets what an older one left, unless it was left while this one was being recorded:
    /// for the user those two came one after another.
    func newBatch(from startedAt: Double) { if let left, left.at < startedAt { self.left = nil } }

    /// A text field under the caret → paste (with a space in front when needed). Surely no text field → the card, and
    /// the clipboard for the user's own ⌘V. The field is read on its own queue, never on main (it runs the key tap).
    func insert(_ text: String, _ outcome: PolishOutcome, _ done: @escaping () -> Void) {
        let front = Target.front()
        Target.queue.async {
            let target = Target.inspect(front)
            DispatchQueue.main.async { self.put(text, outcome, into: target, done) }
        }
    }

    private func put(_ result: String, _ outcome: PolishOutcome, into t: Target.Info, _ done: @escaping () -> Void) {
        let style = outcome.style
        var text = result
        if style == .dictated, Prefs.shared.chatNoPeriod, Tuning.chatApps.contains(t.app) { text = Spacing.withoutFinalPeriod(text) }
        if case .words(_, .wakeOff) = outcome { notices.show(.wakeOff) }
        if t.kind == .notText {
            klog("target: \(t.kind.rawValue) (\(t.role)) — shown and copied instead of pasted")
            notices.notPasted(leave(text))
            return done()
        }
        let lead = style == .replace ? "" : Spacing.lead(before: t.before, text: text)
        klog("target: \(t.kind.rawValue) (\(t.role))\(lead.isEmpty ? "" : " +space")")
        // An unclear target may drop the ⌘V, so the text stays on the clipboard too — unless an earlier one that went
        // nowhere is there already: that one goes back.
        let waiting = waitingThere
        let staying = Self.joined(waiting, text), restore = t.kind == .text || waiting != nil
        Paster.paste(lead + text, staying: staying, restore: restore) { [self] ending in
            switch Self.landed(ending, on: t.kind) {
            case .yes: break
            case .maybe: notices.maybePasted(text, copied: ending == .read && !restore)
            case .no:
                left = (staying, now())
                notices.notPasted(staying)
            }
            done()
        }
    }

    enum Landed { case yes, maybe, no }

    /// Whether the text went in, as far as anyone can tell. A read proves it only in a sure text field: a web page may
    /// read the clipboard and drop it.
    nonisolated static func landed(_ ending: Paster.Ending, on kind: Target.Kind) -> Landed {
        switch ending {
        case .unread: .no
        case .read, .clipboardTaken(read: true): kind == .text ? .yes : .maybe
        case .clipboardTaken(read: false): .maybe
        }
    }

    // MARK: - nothing is lost on the clipboard

    /// The text stays on the clipboard for the user's own ⌘V. Several in a row that went nowhere stay together, in
    /// order: each alone would push the one before it off the clipboard before the user could paste it.
    /// Returns all that is there now.
    @discardableResult func leave(_ text: String) -> String {
        let all = Self.joined(waitingThere, text)
        Paster.copy(all)
        left = (all, now())
        return all
    }

    /// What was left on the clipboard, if it is still there (the user may have copied something else since).
    private var waitingThere: String? {
        guard let left, left.text == Paster.current else { return nil }
        return left.text
    }

    nonisolated static func joined(_ earlier: String?, _ text: String) -> String {
        guard let earlier else { return text }
        return earlier + Spacing.lead(before: earlier.last, text: text) + text
    }
}

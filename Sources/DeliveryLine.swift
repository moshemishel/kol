import Foundation

/// Dictations go in in the order they were recorded, not the order their answers come back (2026-12-28: a short take
/// was pasted before the long one recorded just before it). Transcribing stays parallel; only the delivery waits.
///
/// A dictation joins when its take is released. Its place is settled once: with a delivery when its words are ready, or
/// with nothing when its session is over without one (silence, an error, no answer in time) — the session itself says
/// so, so no way of ending can leave the ones behind it stuck. One job at a time: a paste borrows the clipboard, and the
/// next dictation may touch it only after the clipboard went back. (A file's text or a click on Copy doesn't wait here.)
@MainActor final class DeliveryLine {
    /// It calls `done` when it is finished with the clipboard and the app in front.
    typealias Job = (_ done: @escaping () -> Void) -> Void

    private struct Place { let session: Session; var job: Job? }   // no job: its words are still on their way
    private var places: [Place] = []
    private var asides: [Job] = []
    private var running = false

    /// When the first recording of this batch began: dictations are one batch until the line is empty. nil: it is empty.
    private(set) var batchStart: Double?

    /// When the batch this dictation belongs to began. Asked while it still has its place.
    func batchStart(for s: Session) -> Double { min(s.startedAt, batchStart ?? s.startedAt) }

    /// The newest dictation with the transcriber, the text model, or waiting for its turn: the pill goes back to it.
    var onItsWay: Session? { places.last { $0.session.isOnItsWay }?.session }

    func join(_ s: Session) {
        if batchStart == nil { batchStart = s.startedAt }
        places.append(Place(session: s))
        // a moment later: whoever ended it shows its message first, and the next delivery's message stays on the pill
        s.onOver = { [weak self, weak s] in DispatchQueue.main.async { if let s { self?.settle(s) } } }
    }

    /// job nil: nothing will come. Only the first time counts.
    func settle(_ s: Session, with job: Job? = nil) {
        guard let i = places.firstIndex(where: { $0.session === s && $0.job == nil }) else { return }
        if let job { places[i].job = job } else { places.remove(at: i) }
        advance()
    }

    /// Work on the clipboard that has no place in the order (reading the selection, a late answer's copy): as soon as
    /// nothing else is at it.
    func between(_ job: @escaping Job) {
        asides.append(job)
        advance()
    }

    private func advance() {
        guard !running else { return }
        if !asides.isEmpty { return run(asides.removeFirst()) }
        if let job = places.first?.job {
            places.removeFirst()
            return run(job)
        }
        if places.isEmpty { batchStart = nil }
    }

    private func run(_ job: Job) {
        running = true
        var finished = false
        job { [weak self] in
            guard let self, !finished else { return }
            finished = true
            running = false
            advance()
        }
    }
}

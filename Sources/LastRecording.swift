import AVFoundation

/// The last dictation's audio, to listen to again: one at most, the next one replaces it. In RAM only — the user's
/// voice is never on disk once it was read — so it is gone when Kol quits. Kept also when its transcription fails, and
/// when it was cancelled (an Esc by mistake after two minutes of talking): then it can still be sent from the history page.
/// Its bytes are held here and by the player made for them, and both are let go together.
@MainActor final class LastRecording: NSObject, AVAudioPlayerDelegate {
    /// What the history page shows of it; never the audio itself.
    struct Info: Equatable {
        let at: Date
        let seconds: Double
        var waits = false               // it has no text and none is on its way: cancelled, or it could not be sent
        var playingSince: Date? = nil   // nil: not playing
    }

    private(set) var info: Info? { didSet { if info != oldValue { onChange() } } }
    /// It came, went, started or stopped playing (the window's page follows).
    var onChange: () -> Void = {}
    /// It could not be played. detail: for the log.
    var onFailure: (_ detail: String) -> Void = { _ in }

    private var recording: Recording?
    private var player: AVAudioPlayer?   // only while it plays
    private let start: (AVAudioPlayer) -> Bool

    /// start: the checks open a real player without a sound.
    init(start: @escaping (AVAudioPlayer) -> Bool = { $0.play() }) { self.start = start }

    /// seconds: the length of the audio itself, tail included (the progress runs along it).
    /// waits: it was cancelled, so it is not on its way to the transcriber.
    func keep(_ rec: Recording, seconds: Double, waits: Bool = false) {
        stop()
        recording = rec
        info = Info(at: rec.at, seconds: seconds, waits: waits)
    }

    /// Where a recording stands with the transcriber (Transcriber.onWaits); any other than the one kept here is ignored.
    func mark(_ id: UUID, waits: Bool) { if recording?.id == id { info?.waits = waits } }

    /// The one to send, if it has no text yet. It stays here too, to listen to.
    var toSend: Recording? { info?.waits == true ? recording : nil }

    func clear() {
        stop()
        recording = nil
        info = nil
    }

    /// From the beginning, always: there is no pause.
    func play() {
        guard let data = recording?.data, player == nil else { return }
        do {
            let p = try AVAudioPlayer(data: data)
            guard start(p) else { return onFailure("the player did not start") }
            p.delegate = self
            player = p
            info?.playingSince = Date()
        } catch {
            onFailure("the player did not open: \((error as NSError).domain) \((error as NSError).code)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        info?.playingSince = nil
    }

    /// The end, or audio that could not be decoded on the way. A player already replaced says nothing here.
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) {
        nonisolated(unsafe) let p = p   // only compared, on main
        DispatchQueue.main.async { [weak self] in
            guard let self, player === p else { return }
            stop()
            if !ok { onFailure("the audio could not be decoded") }
        }
    }
}

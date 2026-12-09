import Cocoa

/// An audio file's words — Finder › Open With, Services, or a new file in Downloads. A file is read, not typed:
/// its text goes to the card (Reader), never pasted, never polished, not in the history or the word counter.
/// Never the recording in progress: a dictation can start while a file is on its way.
@MainActor final class FileTranscription {
    private let notices: Notices, transcriber: Transcriber, reader: Reader, capture: Capture
    private var offer: Offer?

    init(capture: Capture, notices: Notices, transcriber: Transcriber, reader: Reader) {
        self.capture = capture
        self.notices = notices
        self.transcriber = transcriber
        self.reader = reader
    }

    /// auto: Kol noticed the file itself (a copy button instead of a copy). trash: bin it once it is text.
    /// The file is read off the main thread: it can be 25 MB, and main also runs the key tap.
    func transcribe(_ url: URL, auto: Bool = false, trash: Bool = false) {
        guard AudioFile.isAccepted(url) else { return notices.show(.onlyAudioFiles) }
        DispatchQueue.global(qos: .userInitiated).async {
            let size = AudioFile.size(url)
            let data = size > 0 && size <= AudioFile.maxBytes ? try? Data(contentsOf: url) : nil
            let secs = data == nil ? nil : AudioFile.seconds(url)
            DispatchQueue.main.async { self.loaded(url, size: size, data: data, seconds: secs, auto: auto, trash: trash) }
        }
    }

    private func loaded(_ url: URL, size: Int, data: Data?, seconds: Double?, auto: Bool, trash: Bool) {
        guard size <= AudioFile.maxBytes else { return notices.show(.fileTooBig) }
        guard let data else { return notices.fail(.cantReadFile, detail: "cannot read the audio file (\(size) bytes)") }
        let ext = url.pathExtension.lowercased()
        let rec = Recording(data: data, uploadName: AudioFile.uploadName(ext), seconds: seconds ?? Double(data.count) / 4_000,   // unknown: ~32 kbps
                            origin: .file(auto: auto, trash: trash ? url : nil))
        klog(String(format: "file: .%@, %d KB, %@%@", ext, data.count / 1024,
                    seconds.map { String(format: "%.1fs", $0) } ?? "length unknown", auto ? ", noticed by Kol" : ""))
        let s = transcriber.upload(rec)
        notices.progress(.transcribingFile, for: s)
        send(rec, s)
    }

    /// The words, into the card.
    func send(_ rec: Recording, _ s: Session) {
        transcriber.send(rec, for: s) { [weak self] raw, stt, _ in self?.reader.show(raw, of: rec, s, stt: stt) }
    }

    // MARK: - a new audio file in Downloads

    func newDownload(_ url: URL) {
        guard Prefs.shared.downloads != .off else { return }
        let front = Target.front()?.bundle ?? ""
        DispatchQueue.global(qos: .utility).async {
            let size = AudioFile.size(url), secs = AudioFile.seconds(url)
            DispatchQueue.main.async { self.arrived(url, size: size, seconds: secs, front: front) }
        }
    }

    private func arrived(_ url: URL, size: Int, seconds: Double?, front: String) {
        guard size <= AudioFile.maxBytes else { return klog("downloads: a new audio file over 25 MB — not offered") }
        let trash = Prefs.shared.downloads == .trash
        if Self.autoTranscribe(front: front, seconds: seconds, bytes: size) { return transcribe(url, auto: true, trash: trash) }
        guard capture.session == nil else { return klog("downloads: a new audio file during a dictation — not offered") }
        let o = Offer(url: url)
        offer = o
        klog("downloads: a new audio file — offered")
        notices.show(.offer(seconds: seconds), owner: o.token)
    }

    /// Saved from a chat app, and short: a voice message to read now. Anything else waits for a tap.
    static func autoTranscribe(front: String, seconds: Double?, bytes: Int) -> Bool {
        guard Tuning.chatApps.contains(front) else { return false }
        if let seconds { return seconds <= Tuning.autoMaxSeconds }
        return bytes <= Tuning.autoMaxBytes
    }

    /// A file is offered right now: its message is still the pill's. Anything else in the pill (a dictation, a
    /// notice, the offer's own time running out) ends the offer.
    var isOffering: Bool { offer?.stands(pillOwner: notices.pillOwner) ?? false }

    /// A short tap of Right ⌥ that began while the file was offered: it is transcribed.
    func takeOffer() {
        guard let o = offer else { return }
        offer = nil
        notices.hide()
        transcribe(o.url, trash: Prefs.shared.downloads == .trash)
    }
}

/// A new audio file, offered in the pill. It stands while the pill shows its message: the message's owner is the
/// offer's token, and whatever takes the pill next — or the message's own end — takes the offer away with it.
struct Offer {
    let url: URL
    let token = NSObject()

    func stands(pillOwner: AnyObject?) -> Bool { pillOwner === token }
}

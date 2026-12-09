import Cocoa

/// A text to be read, not typed — an audio file's words, or what the Mac played — shown in the card. It is never
/// pasted, never in the history or the word counter. Copied at once, unless Kol noticed the file by itself (then the
/// card has a copy button and the clipboard is left alone); a file the user chose to bin goes to the Trash once it is text.
@MainActor final class Reader {
    private let notices: Notices

    init(notices: Notices) { self.notices = notices }

    /// note: what was done to the text (the Mac's sound, with an instruction).
    func show(_ text: String, of rec: Recording, _ s: Session, stt: Double, note: CardTitle.Note? = nil) {
        let (auto, trash) = rec.origin.delivery
        s.end()
        notices.hide(owner: s)
        if !auto { Paster.copy(text) }
        if let trash {
            do { try FileManager.default.trashItem(at: trash, resultingItemURL: nil) } catch {
                let e = error as NSError   // never its description: it can quote the file's name
                klog("could not move the transcribed file to the Trash (\(e.domain) \(e.code))")
            }
        }
        notices.clearFailure()
        klog(String(format: "%@ %.1fs | stt %.2fs | %d chars%@", rec.origin.isMac ? "mac sound" : "file", rec.seconds, stt,
                    text.count, trash == nil ? "" : " | moved to the Trash"))
        notices.read(text, title: CardTitle(fromMac: rec.origin.isMac, seconds: rec.seconds, note: note), copied: !auto)
    }
}

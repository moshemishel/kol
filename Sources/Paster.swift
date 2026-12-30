import Cocoa

/// Puts text into the app in front: ⌘V from a promise on the clipboard, then the user's clipboard goes back.
@MainActor enum Paster {
    /// A copy of everything on the clipboard, to put back later.
    static func save(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).compactMap { item in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy.types.isEmpty ? nil : copy
        }
    }

    /// How a paste ended. read: an app took the text — which doesn't prove it went in (a web page may read it and drop
    /// it). unread: nobody did. clipboardTaken: something else was copied meanwhile (read: after an app took the text).
    enum Ending: Equatable { case read, unread, clipboardTaken(read: Bool) }

    /// restore: false → the text stays on the clipboard after it was read too, for when the ⌘V may land nowhere.
    /// staying: what the clipboard keeps whenever the text stays there (this text, after others that went nowhere).
    /// done: runs once, when the clipboard is no longer ours — the next paste may start.
    ///
    /// The user's clipboard goes back only AFTER the app has read our text. A fixed 0.35 s was too short for a busy
    /// browser tab (2026-11-30): it read the clipboard after the restore and pasted the user's older copy instead of
    /// the new dictation. Nothing read within 3 s → the ⌘V landed nowhere: the text stays on the clipboard.
    /// pb, press, patience: a pasteboard of its own, no key and a short wait, for the checks.
    static func paste(_ text: String, staying: String, restore: Bool, on pb: NSPasteboard = .general,
                      patience: TimeInterval = 3, press: @MainActor () -> Void = { post(KeyCode.v) }, done: @escaping (Ending) -> Void) {
        let saved = save(pb)
        let promise = Promise(text)
        pb.clearContents()
        pb.writeObjects([promise.item()])
        let cc = pb.changeCount
        let sent = Date()
        press()
        func check() {
            guard pb.changeCount == cc else {   // the user copied something meanwhile: keep theirs
                klog("paste: the clipboard changed meanwhile — left as it is")
                return done(.clipboardTaken(read: promise.readAt != nil))
            }
            let waited = Date().timeIntervalSince(sent)
            if let read = promise.readAt {
                // a moment after the read, for an app that asks twice; never sooner than 0.35 s
                guard Date().timeIntervalSince(read) >= 0.25, waited >= 0.35 else { return again() }
                klog(String(format: "paste: read after %.2fs — %@", read.timeIntervalSince(sent),
                            restore ? "clipboard restored" : "the result stays on the clipboard too"))
                if restore {
                    pb.clearContents()
                    if !saved.isEmpty { pb.writeObjects(saved) }
                } else {
                    copy(staying, on: pb)
                }
                done(.read)
            } else if waited >= patience {
                klog("paste: not read in time — the result stays on the clipboard")
                copy(staying, on: pb)   // real data instead of the promise, so it outlives us
                done(.unread)
            } else {
                again()
            }
        }
        func again() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { check() } }
        again()
    }

    /// A normal copy: it stays on the clipboard for the user's own ⌘V.
    static func copy(_ text: String, on pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    /// The text on the clipboard now. Never asked during a paste: it would read our own promise, as if an app had.
    static var current: String? { NSPasteboard.general.string(forType: .string) }

    /// ⌘ + a key (V, C) by physical key code, so it works under the Hebrew layout too. Tagged, so our tap ignores it.
    static func post(_ key: Int64) {
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: KeyCode.syntheticMarker)
            e.post(tap: .cghidEventTap)
        }
    }

    /// A clipboard item whose text is handed over only when an app asks for it — and remembers when that was.
    final class Promise: NSObject, NSPasteboardItemDataProvider {
        let text: String
        private(set) var readAt: Date?
        init(_ text: String) { self.text = text }

        func item() -> NSPasteboardItem {
            let item = NSPasteboardItem()
            item.setDataProvider(self, forTypes: [.string])
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))   // clipboard managers skip it
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            return item
        }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            if readAt == nil { readAt = Date() }
            item.setString(text, forType: type)
        }

        func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}
    }
}

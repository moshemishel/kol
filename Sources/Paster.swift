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

    /// The text being pasted right now. The clipboard holds a promise of it, so we learn when the app reads it.
    private static var pending: Promise?

    /// restore: false → the text stays on the clipboard (a normal copy), for when the ⌘V may land nowhere.
    ///
    /// The user's clipboard goes back only AFTER the app has read our text. A fixed 0.35 s was too short for a busy
    /// browser tab (2026-11-30): it read the clipboard after the restore and pasted the user's older copy instead of
    /// the new dictation. Nothing read within 3 s → the ⌘V landed nowhere: the text stays on the clipboard.
    static func paste(_ text: String, restore: Bool = true) {
        let pb = NSPasteboard.general
        guard restore else { copy(text); return post(KeyCode.v) }
        let saved = save(pb)
        let promise = Promise(text)
        pending = promise
        pb.clearContents()
        pb.writeObjects([promise.item()])
        let cc = pb.changeCount
        let sent = Date()
        post(KeyCode.v)
        func check() {
            guard pb.changeCount == cc else { pending = nil; return }   // the user copied something meanwhile: keep theirs
            let waited = Date().timeIntervalSince(sent)
            if let read = promise.readAt {
                // a moment after the read, for an app that asks twice; never sooner than 0.35 s
                guard Date().timeIntervalSince(read) >= 0.25, waited >= 0.35 else { return again() }
                klog(String(format: "paste: read after %.2fs — clipboard restored", read.timeIntervalSince(sent)))
                pb.clearContents()
                if !saved.isEmpty { pb.writeObjects(saved) }
                pending = nil
            } else if waited >= 3 {
                klog("paste: not read in 3s — the result stays on the clipboard")
                copy(text)   // real data instead of the promise, so it outlives us
                pending = nil
            } else {
                again()
            }
        }
        func again() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { check() } }
        again()
    }

    /// A normal copy: it stays on the clipboard for the user's own ⌘V.
    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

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

import Cocoa

/// The selected text, for a wake-word request on it. Accessibility first; an app that doesn't say gets a quick ⌘C,
/// and the user's clipboard goes back right after. nil = nothing selected.
@MainActor enum Selection {
    static func read(done: @escaping (String?) -> Void) {
        let front = Target.front()
        Target.queue.async {
            let answer = Target.selected(front)
            DispatchQueue.main.async {
                switch answer {
                case .text(let t): done(t)
                case .none: done(nil)
                case .unknown: copy(app: front?.bundle ?? "", done)
                }
            }
        }
    }

    private static func copy(app: String, _ done: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let saved = Paster.save(pb)
        let before = pb.changeCount
        Paster.post(KeyCode.c)
        var waited = 0
        func check() {
            if pb.changeCount == before, waited < 12 {   // up to ~0.35 s for the app to copy
                waited += 1
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { check() }
            }
            guard pb.changeCount != before else { return done(nil) }   // nothing was copied: nothing selected
            let t = pb.string(forType: .string)
            let lineCopy = isLineCopy(t ?? "", types: pb.types ?? [], vscode: pb.string(forType: vscodeType), app: app)
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
            if lineCopy { klog("selection: the editor copied the current line — nothing was selected") }
            done(!lineCopy && t?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? t : nil)
        }
        check()
    }

    private static let vscodeType = NSPasteboard.PasteboardType("vscode-editor-data")

    /// Code editors copy the whole current line when nothing is selected — that is not a selection.
    /// VS Code and its forks say so on the clipboard; the others are known by name: one line, ending in a line break.
    nonisolated static func isLineCopy(_ text: String, types: [NSPasteboard.PasteboardType], vscode: String?, app: String) -> Bool {
        if let vscode, vscode.contains("\"isFromEmptySelection\":true") { return true }
        let lineEditors = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.sublimetext.", "com.jetbrains.",
                           "dev.zed.Zed", "com.google.android.studio", "com.exafunction.windsurf"]
        guard lineEditors.contains(where: { app.hasPrefix($0) }) else { return false }
        return text.hasSuffix("\n") && !text.dropLast().contains("\n")
    }
}

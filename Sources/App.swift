import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: Controller?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me && $0.activationPolicy != .prohibited }   // a --selftest render isn't a Kol
        if !others.isEmpty { NSApp.terminate(nil); return }   // one Kol at a time: two would both paste
        Log.setup()
        NSApp.mainMenu = AppDelegate.editingMenu()
        let c = Controller()
        controller = c
        NSApp.servicesProvider = Services(c)
        NSUpdateDynamicServices()
        c.launch()
        pendingFiles.forEach { c.transcribeFile($0) }
        pendingFiles = []
    }

    /// Finder › Open With › Kol, or a file dropped on Kol.app.
    private var pendingFiles: [URL] = []
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let c = controller else { pendingFiles += urls; return }   // opened before the launch finished
        urls.forEach { c.transcribeFile($0) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.ducker.restore(immediately: true)   // quitting mid-dictation must not leave the Mac quiet
    }

    /// Never shown (no Dock icon, no menu bar of our own), but text fields only get ⌘V / ⌘C / ⌘A / ⌘Z,
    /// windows ⌘W and the app ⌘Q through a main menu.
    private static func editingMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu(title: "Kol")
        app.addItem(withTitle: "Quit Kol", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = app
        main.addItem(appItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        return main
    }
}

/// Finder › right-click on an audio file › Services (or Quick Actions) › "תמלול עם Kol" (Info.plist NSServices).
final class Services: NSObject {
    private weak var controller: Controller?
    init(_ c: Controller) { controller = c }

    @objc func transcribeFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        DispatchQueue.main.async { [weak self] in urls.forEach { self?.controller?.transcribeFile($0) } }
    }
}

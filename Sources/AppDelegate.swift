import Cocoa

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: Coordinator?
    private var pendingFiles: [URL] = []   // opened before the launch finished

    func applicationDidFinishLaunching(_ notification: Notification) {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me && $0.activationPolicy != .prohibited }   // a --selftest render isn't a Kol
        if !others.isEmpty { NSApp.terminate(nil); return }   // one Kol at a time: two would both paste
        Log.setup()
        NSApp.mainMenu = Self.mainMenu()
        NotificationCenter.default.addObserver(forName: Loc.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.mainMenu = AppDelegate.mainMenu() }
        }
        let c = Coordinator()
        coordinator = c
        NSApp.servicesProvider = Services(c)
        NSUpdateDynamicServices()
        c.launch()
        pendingFiles.forEach(c.transcribeFile)
        pendingFiles = []
    }

    /// Finder › Open With › Kol, or a file dropped on Kol.app.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let c = coordinator else { pendingFiles += urls; return }
        urls.forEach(c.transcribeFile)
    }

    func applicationWillTerminate(_ notification: Notification) { coordinator?.willTerminate() }

    /// Never shown (no Dock icon, no menu bar of our own), but text fields only get ⌘V / ⌘C / ⌘A / ⌘Z,
    /// windows ⌘W and the app ⌘Q through a main menu.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu(title: "Kol")
        app.addItem(withTitle: tr("Quit Kol", "יציאה מ־Kol"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = app
        main.addItem(appItem)
        let edit = NSMenu(title: tr("Edit", "עריכה"))
        edit.addItem(withTitle: tr("Undo", "ביטול"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: tr("Cut", "גזירה"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Copy", "העתקה"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Paste", "הדבקה"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Select All", "בחירת הכל"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: tr("Close", "סגירה"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        return main
    }
}

/// Finder › right-click on an audio file › Services (or Quick Actions) › "Transcribe with Kol" (Info.plist NSServices).
@MainActor final class Services: NSObject {
    private weak var coordinator: Coordinator?
    init(_ c: Coordinator) { coordinator = c }

    @objc func transcribeFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        DispatchQueue.main.async { [weak self] in urls.forEach { self?.coordinator?.transcribeFile($0) } }
    }
}

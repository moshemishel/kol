import SwiftUI

/// Kol's window, opened by a click on the menu bar icon (there is no menu): three tiles on top — Settings,
/// Keys & Instructions, History — and the page under them. Whatever needs attention (a permission, the key, an unsent
/// recording, an error) is an orange bar above every page. It opens on the page seen last.
enum WindowPage: String, CaseIterable {
    case settings, keys, history

    var title: String {
        switch self {
        case .settings: tr("Settings", "הגדרות")
        case .keys: tr("Keys & Instructions", "מקשים והוראות")
        case .history: tr("History", "היסטוריה")
        }
    }

    var icon: String {
        switch self { case .settings: "gearshape"; case .keys: "keyboard"; case .history: "clock" }
    }
}

/// What the window shows, and the one way its pages act on the app (`Controls`). Without controls (the snapshots)
/// nothing is read from the app: the fields are set by hand.
@MainActor final class WindowModel: ObservableObject {
    private weak var controls: Controls?
    let key: KeyEntry

    @Published var page: WindowPage {
        didSet {
            Prefs.shared.windowPage = page.rawValue
            if page == .history { loadHistory() }   // what was said since the window opened
            else { stopLastRecording() }            // its stop button is on the page that was left
            onPage?(page)
        }
    }
    @Published var warning: Warning?
    @Published var history: [History.Entry] = []
    @Published var lastRecording: LastRecording.Info?
    @Published var launchAtLogin = false {
        didSet {
            guard let c = controls, launchAtLogin != c.launchAtLogin else { return }
            c.setLaunchAtLogin(launchAtLogin)
            DispatchQueue.main.async { self.launchAtLogin = c.launchAtLogin }   // it may have failed, or wait for approval
        }
    }
    var onPage: ((WindowPage) -> Void)?

    init(controls: Controls?, key: KeyEntry) {
        self.controls = controls
        self.key = key
        page = Prefs.shared.windowPage.flatMap(WindowPage.init) ?? .settings
        key.onSaved = { [weak self] in self?.controls?.keySaved() }
    }

    /// Everything that can change while the window is closed. Safe while a snippet is being typed.
    func refresh() {
        guard let c = controls else { return }
        warning = c.warning()
        loadHistory()
        lastRecording = c.lastRecording
        if launchAtLogin != c.launchAtLogin { launchAtLogin = c.launchAtLogin }
    }

    // MARK: - what the pages do

    func copy(_ e: History.Entry) { controls?.copyFromHistory(e.text) }

    func clearHistory() {
        controls?.clearHistory()
        history = []
        lastRecording = nil
    }

    func playLastRecording() { controls?.playLastRecording() }
    func stopLastRecording() { controls?.stopLastRecording() }
    func sendLastRecording() { controls?.sendLastRecording() }

    var stats: MicDictation.Stats? { controls?.stats }
    func downloadsChanged() { controls?.downloadsChanged() }
    func movePill() { controls?.movePill() }
    func resetPill() { controls?.resetPill() }

    /// Voice snippets left completely empty go when the window closes.
    func dropEmptySnippets() {
        let blank = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let kept = Prefs.shared.snippets.filter { !(blank($0.phrase) && blank($0.text)) }
        if kept != Prefs.shared.snippets { Prefs.shared.snippets = kept }
    }

    private func loadHistory() {
        guard let c = controls else { return }
        history = c.historyEntries
    }
}

/// The tiles, the warning bar, and the page.
struct MainView: View {
    static let width: CGFloat = 480
    static let pageHeight: CGFloat = 640

    @ObservedObject var model: WindowModel
    /// The snapshot renders a whole long page.
    var height = MainView.pageHeight

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(WindowPage.allCases, id: \.self) { tile($0) }
            }
            .padding(.vertical, 6)
            Divider()
            if let w = model.warning { WarningBar(warning: w) }
            switch model.page {
            case .settings: SettingsPage(model: model, height: height)
            case .keys: KeysPage()
            case .history: HistoryPage(model: model, height: height)
            }
        }
        .frame(width: MainView.width)
        .kolWindow()
    }

    private func tile(_ p: WindowPage) -> some View {
        let on = model.page == p
        return Button { model.page = p } label: {
            VStack(spacing: 2) {
                Image(systemName: p.icon).font(.system(size: 17)).foregroundStyle(on ? Brand.accent : .secondary)
                    .frame(height: 22)   // the keyboard is shorter than the others: the titles stay on one line
                Text(p.title).font(.system(size: 11))
            }
            .foregroundStyle(on ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor))
            .padding(.horizontal, 8)
            .frame(minWidth: 84, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color(nsColor: .labelColor).opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The one thing to fix now, and its button. A failure can also be dismissed.
private struct WarningBar: View {
    let warning: Warning

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(warning.text).lineLimit(2).help(warning.detail ?? "")
            Spacer()
            Button(warning.button, action: warning.act).controlSize(.small)
            if let dismiss = warning.dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help(tr("Hide", "הסתרה"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// The window itself: made on first use, kept (hidden) when closed.
@MainActor final class MainWindow: NSObject, NSWindowDelegate {
    let model: WindowModel
    private var window: NSWindow?
    private var languageObserver: NSObjectProtocol?

    init(controls: Controls) {
        model = WindowModel(controls: controls, key: KeyEntry())
        super.init()
        model.onPage = { [weak self] p in self?.window?.title = p.title }
        languageObserver = NotificationCenter.default.addObserver(forName: Loc.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.window?.title = self.model.page.title } }
        }
    }

    /// page nil: the page seen last.
    func show(page: WindowPage? = nil) {
        model.key.reload()
        model.refresh()
        if let page { model.page = page }
        if window == nil {
            let host = NSHostingController(rootView: MainView(model: model))
            host.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        window?.title = model.page.title
        NSApp.activate(ignoringOtherApps: true)   // a menu bar app must come forward first
        window?.makeKeyAndOrderFront(nil)
    }

    var isFront: Bool { window?.isVisible == true && NSApp.isActive && window?.isKeyWindow == true }
    var isOpen: Bool { window?.isVisible == true }
    func close() { window?.performClose(nil) }

    /// Something the warning bar or the history shows changed.
    func refresh() { if isOpen { model.refresh() } }

    func windowWillClose(_ notification: Notification) {
        model.key.closeEditing()
        model.dropEmptySnippets()
        model.stopLastRecording()   // its stop button goes with the window
        DispatchQueue.main.async { NSApp.hide(nil) }   // the focus goes back to the app you were in
    }
}

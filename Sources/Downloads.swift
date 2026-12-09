import Foundation

/// The Downloads folder: says when a new audio file has finished arriving there (a voice message saved from a
/// chat app, a recording downloaded in the browser). Only the top level, only files that appeared while Kol runs.
/// It lists names and reads sizes; it never opens, moves or renames anything itself. Main only; the listing, which
/// can be slow, runs on a background queue.
@MainActor final class DownloadsWatcher {
    var onNew: ((URL) -> Void)?
    var onDenied: (() -> Void)?

    private let dir: URL
    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var since = Date()
    private var scan: DispatchWorkItem?
    private var starting = false

    init(dir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")) { self.dir = dir }

    /// The first listing is what asks macOS for access (once). It may wait for the user's answer: not on the main thread.
    func start() {
        guard source == nil, !starting else { return }
        starting = true
        let dir = dir
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let names = Self.list(dir)
            DispatchQueue.main.async {
                guard let self else { return }
                self.starting = false
                guard let names else { klog("downloads: no access to the folder"); self.onDenied?(); return }
                self.watch(names)
            }
        }
    }

    func stop() {
        source?.cancel()
        source = nil
        scan?.cancel()
    }

    private func watch(_ names: Set<String>) {
        guard source == nil else { return }
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return klog("downloads: cannot watch the folder (errno \(errno))") }
        known = names
        since = Date()
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        s.setEventHandler { [weak self, weak s] in
            guard let self, let s else { return }
            if s.data.contains(.delete) || s.data.contains(.rename) {   // the folder itself went away or was renamed
                self.stop()
                return DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() }
            }
            self.scheduleScan()
        }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
        klog("downloads: watching for new audio files")
    }

    nonisolated private static func list(_ dir: URL) -> Set<String>? {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path)).map(Set.init)
    }

    /// A save is several changes in a row (create, write, rename): look once they calm down.
    private func scheduleScan() {
        scan?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.rescan() }
        scan = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    /// The listing runs off the main thread (a full Downloads folder can hold thousands of files); the rest on main.
    private func rescan() {
        let dir = dir
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let names = Self.list(dir) else { return }
            DispatchQueue.main.async { self?.found(names) }
        }
    }

    private func found(_ names: Set<String>) {
        guard source != nil else { return }   // stopped meanwhile
        let fresh = names.subtracting(known)
        known = names
        for name in fresh {
            let url = dir.appendingPathComponent(name)
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .creationDateKey])
            guard Self.isCandidate(name, regular: v?.isRegularFile ?? false, created: v?.creationDate, since: since) else { continue }
            settle(url, last: -1, tries: 0)
        }
    }

    /// A new sound-only file (never a video), made after Kol started watching. Not a folder (Safari's ".download"), not hidden, and not a
    /// download still in progress (".crdownload", ".part": not audio extensions, so they never pass).
    nonisolated static func isCandidate(_ name: String, regular: Bool, created: Date?, since: Date) -> Bool {
        guard regular, !name.hasPrefix("."), AudioFile.isVoiceMessage(URL(fileURLWithPath: name)) else { return false }
        guard let created else { return false }
        return created >= since.addingTimeInterval(-2)   // a file moved in from elsewhere keeps its old date
    }

    /// Finished = the same size twice, 0.4s apart. Gives up after 10s.
    private func settle(_ url: URL, last: Int, tries: Int) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? -1
        if size < 0 { return }                 // gone already
        if size > 0, size == last { onNew?(url); return }
        guard tries < 25 else { return klog("downloads: a new file never finished arriving") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.settle(url, last: size, tries: tries + 1) }
    }
}

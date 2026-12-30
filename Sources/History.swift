import Foundation

/// The last week of texts, at most 100: dictations, and what the Mac played. The final text, the time and whether it
/// came from the Mac; no audio, no app names.
/// Stored in ~/Library/Application Support/Kol/ — the folder is readable by this user only (700)
/// and excluded from backups, so a backup can never keep entries past their week. Main only; the file is written
/// on a queue of its own.
@MainActor final class History {
    struct Entry: Codable {
        var at: Date
        let text: String
        var fromMac: Bool? = nil   // optional: files written before it was kept (2026-12-28) don't have it
    }

    static let maxAge: TimeInterval = 7 * 24 * 3600
    static let maxCount = 100

    private(set) var entries: [Entry] = []   // newest first
    /// An entry came or went (the window's page follows).
    var onChange: () -> Void = {}
    private let url: URL
    private let q = DispatchQueue(label: "kol.history")   // file I/O off the main thread

    init() {
        let fm = FileManager.default
        var dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kol", isDirectory: true)
        url = dir.appendingPathComponent("history.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? dir.setResourceValues(rv)
        load()
        prune()
    }

    /// at: when it was recorded. An answer that comes late still goes to its own place.
    func add(_ text: String, at: Date, fromMac: Bool = false) {
        guard Prefs.shared.keepHistory else { return }
        entries = History.inserting(Entry(at: at, text: text, fromMac: fromMac ? true : nil), into: entries)
        trim()
        save()
        onChange()
    }

    /// In its place by time, newest first. A time is also the entry's identity (the page's rows), and the file keeps whole
    /// seconds: of two with the same time, the one added later gets a hair more.
    nonisolated static func inserting(_ e: Entry, into entries: [Entry]) -> [Entry] {
        var e = e
        while entries.contains(where: { $0.at == e.at }) { e.at += 0.001 }
        var out = entries
        out.insert(e, at: entries.firstIndex { $0.at < e.at } ?? entries.count)
        return out
    }

    /// Entries grouped by calendar day, in the order they come (newest day first).
    nonisolated static func byDay(_ entries: [Entry], calendar: Calendar = .current) -> [(day: Date, entries: [Entry])] {
        var out: [(day: Date, entries: [Entry])] = []
        for e in entries {
            let day = calendar.startOfDay(for: e.at)
            if out.last?.day == day { out[out.count - 1].entries.append(e) } else { out.append((day, [e])) }
        }
        return out
    }

    func clear() {
        entries = []
        save()
        onChange()
        klog("history cleared")
    }

    /// Drops entries older than a week; writes only if something changed.
    func prune() {
        let before = entries.count
        trim()
        if entries.count != before { save(); onChange() }
    }

    private func trim() {
        entries = History.trimmed(entries, now: Date())
    }

    /// The last week, and the newest of it when there are more than a hundred.
    static func trimmed(_ entries: [Entry], now: Date) -> [Entry] {
        let cutoff = now.addingTimeInterval(-History.maxAge)
        return Array(entries.filter { $0.at > cutoff }.prefix(History.maxCount))
    }

    private func load() {
        guard let d = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let saved = (try? dec.decode([Entry].self, from: d)) ?? []
        entries = saved.reversed().reduce([]) { History.inserting($1, into: $0) }   // two in one second: told apart again
    }

    private func save() {
        let snapshot = entries
        let url = url
        q.async {
            if snapshot.isEmpty { try? FileManager.default.removeItem(at: url); return }
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            do {
                try enc.encode(snapshot).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                klog("history save failed: \((error as NSError).domain) \((error as NSError).code)")
            }
        }
    }
}

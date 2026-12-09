import Foundation

/// The last week of dictations, at most 100: the final text and the time. No audio, no app names.
/// Stored in ~/Library/Application Support/Kol/ — the folder is readable by this user only (700)
/// and excluded from backups, so a backup can never keep entries past their week. Main only; the file is written
/// on a queue of its own.
@MainActor final class History {
    struct Entry: Codable { let at: Date; let text: String }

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

    func add(_ text: String) {
        guard Prefs.shared.keepHistory else { return }
        entries.insert(Entry(at: Date(), text: text), at: 0)
        trim()
        save()
        onChange()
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
        let cutoff = Date().addingTimeInterval(-History.maxAge)
        entries = Array(entries.filter { $0.at > cutoff }.prefix(History.maxCount))
    }

    private func load() {
        guard let d = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        entries = (try? dec.decode([Entry].self, from: d)) ?? []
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

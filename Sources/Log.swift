import Foundation

/// Timings and error details only — never transcript text, file names or the key.
/// The app writes ~/Library/Logs/Kol.log (owner-only); a `--selftest` run writes to stderr and never opens that file.
/// The log keeps two weeks at most, and 500 KB at most: trimmed at launch and once a day while Kol runs.
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Kol.log")

    enum Sink { case file, stderr }
    /// Set once, before the first line: `main.swift` picks `.stderr` for any `--selftest`.
    static var sink = Sink.file

    static let keepDays = 14
    static let maxBytes = 512_000

    private static let q = DispatchQueue(label: "kol.log")
    private static var lastTrim = Date.distantPast        // confined to `q`
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func setup() {
        guard sink == .file else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // The rotated copy of earlier versions: its lines are past their time anyway.
        try? fm.removeItem(at: url.deletingPathExtension().appendingPathExtension("old.log"))
        q.async { trimFile(now: Date()) }
    }

    static func write(_ s: String) {
        let sink = sink
        q.async {
            let now = Date()
            let line = Data("\(stamp.string(from: now)) \(s)\n".utf8)
            switch sink {
            case .stderr: FileHandle.standardError.write(line)
            case .file:
                if now.timeIntervalSince(lastTrim) > 24 * 3600 { trimFile(now: now) }
                guard let h = try? FileHandle(forWritingTo: url) else { return }
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: line)
            }
        }
    }

    /// On `q`. Rewrites the file only when something is dropped.
    private static func trimFile(now: Date) {
        lastTrim = now
        guard let data = try? Data(contentsOf: url) else { return }
        let text = String(decoding: data, as: UTF8.self)
        let kept = trimmed(text, now: now)
        if kept != text { try? Data(kept.utf8).write(to: url, options: .atomic) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Drops lines older than `keepDays`, then the oldest lines until it fits in `maxBytes`.
    /// A line without its own time (a continuation) shares the fate of the line before it.
    static func trimmed(_ text: String, now: Date, maxBytes: Int = maxBytes) -> String {
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 24 * 3600)
        var keep = false
        var lines: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
            if let t = stamp.date(from: String(line.prefix(19))) { keep = t >= cutoff }
            if keep { lines.append(line) }
        }
        var bytes = lines.reduce(0) { $0 + $1.utf8.count + 1 }
        var first = 0
        while bytes > maxBytes, first < lines.count { bytes -= lines[first].utf8.count + 1; first += 1 }
        return lines[first...].map { $0 + "\n" }.joined()
    }
}

func klog(_ s: String) { Log.write(s) }

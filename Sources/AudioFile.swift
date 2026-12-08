import AVFoundation

/// An audio file from outside Kol: a saved voice message, any recording. What the transcriber accepts,
/// what it is called on the way out, and how long it is.
enum AudioFile {
    /// OpenAI's list, plus .opus and .oga (both Ogg files under another name, sent as .ogg).
    static let accepted: Set<String> = ["ogg", "oga", "opus", "mp3", "mpeg", "mpga", "m4a", "mp4", "wav", "flac", "webm"]
    static let maxBytes = 25 * 1024 * 1024   // OpenAI's upload limit

    static func isAccepted(_ url: URL) -> Bool { accepted.contains(url.pathExtension.lowercased()) }

    static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }

    /// The name sent to OpenAI. Never the file's own name: it may hold a contact's name.
    static func uploadName(_ ext: String) -> String {
        let e = ext.lowercased()
        return "audio." + (e == "opus" || e == "oga" ? "ogg" : e)
    }

    /// The type of the upload, from its name. Kol's own recordings are m4a, or wav if the encoder refused.
    static func mime(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "wav": "audio/wav"
        case "ogg": "audio/ogg"
        case "mp3", "mpeg", "mpga": "audio/mpeg"
        case "flac": "audio/flac"
        case "webm": "audio/webm"
        default: "audio/mp4"
        }
    }

    /// Seconds, or nil when unknown. Ogg is read by hand (AVFoundation can't open it): only its first header and
    /// its last 64 KB, where the last page is.
    static func seconds(_ url: URL) -> Double? {
        let ext = url.pathExtension.lowercased()
        if ext == "ogg" || ext == "oga" || ext == "opus" {
            guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? h.close() }
            let head = (try? h.read(upToCount: 512)) ?? Data()
            guard let end = try? h.seekToEnd() else { return nil }
            guard end > 512 + 65_536 else { try? h.seek(toOffset: 0); return oggSeconds((try? h.readToEnd()) ?? Data()) }
            try? h.seek(toOffset: end - 65_536)
            return oggSeconds(head + ((try? h.readToEnd()) ?? Data()))
        }
        guard let f = try? AVAudioFile(forReading: url), f.processingFormat.sampleRate > 0 else { return nil }
        return Double(f.length) / f.processingFormat.sampleRate
    }

    /// The last page's position (in samples) over the stream's rate. Opus always counts at 48 kHz and starts
    /// with a few samples to skip; Vorbis says its rate in its first header.
    static func oggSeconds(_ d: Data) -> Double? {
        let b = [UInt8](d)
        func le(_ at: Int, _ n: Int) -> UInt64 {
            (0..<n).reduce(UInt64(0)) { $0 | UInt64(b[at + $1]) << (8 * UInt64($1)) }
        }
        func find(_ s: String, within: Int) -> Int? {
            let p = [UInt8](s.utf8)
            guard b.count >= p.count else { return nil }
            return (0...min(within, b.count - p.count)).first { i in (0..<p.count).allSatisfy { b[i + $0] == p[$0] } }
        }
        var rate = 0.0, skip = 0.0
        if let i = find("OpusHead", within: 512), i + 12 <= b.count {
            rate = 48_000
            skip = Double(le(i + 10, 2))
        } else if let i = find("\u{01}vorbis", within: 512), i + 16 <= b.count {
            rate = Double(le(i + 12, 4))
        }
        guard rate > 0, b.count >= 27 else { return nil }
        var i = b.count - 27
        while i >= 0 {
            if b[i] == 0x4F, b[i + 1] == 0x67, b[i + 2] == 0x67, b[i + 3] == 0x53 {   // "OggS"
                let pos = le(i + 6, 8)
                if pos != UInt64.max { return max(0, (Double(pos) - skip) / rate) }   // all ones: no position on this page
            }
            i -= 1
        }
        return nil
    }
}

import AVFoundation

/// An audio file from outside Kol: a saved voice message, any recording. What the transcriber accepts,
/// what it is called on the way out, and how long it is.
enum AudioFile {
    /// OpenAI's list, plus .opus and .oga (both Ogg files under another name, sent as .ogg).
    static let accepted: Set<String> = ["ogg", "oga", "opus", "mp3", "mpeg", "mpga", "m4a", "mp4", "wav", "flac", "webm"]
    static let maxBytes = 25 * 1024 * 1024   // OpenAI's upload limit

    static func isAccepted(_ url: URL) -> Bool { accepted.contains(url.pathExtension.lowercased()) }

    /// What the Downloads watcher takes by itself: sound-only types. .mp4, .webm and .mpeg are usually videos, and a
    /// saved video is never uploaded unasked (Open With and Services still take them: there the user chose the file).
    static let voiceMessage: Set<String> = ["ogg", "oga", "opus", "mp3", "mpga", "m4a", "wav", "flac"]
    static func isVoiceMessage(_ url: URL) -> Bool { voiceMessage.contains(url.pathExtension.lowercased()) }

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
    static func oggSeconds(_ data: Data) -> Double? {
        let b = Data(data)   // indices from 0
        func le(_ at: Int, _ n: Int) -> UInt64 {
            (0..<n).reduce(UInt64(0)) { $0 | UInt64(b[at + $1]) << (8 * UInt64($1)) }
        }
        func header(_ tag: String) -> Int? { b.range(of: Data(tag.utf8), in: 0..<min(512, b.count))?.lowerBound }

        var rate = 0.0, skip = 0.0
        if let i = header("OpusHead"), i + 12 <= b.count {
            rate = 48_000
            skip = Double(le(i + 10, 2))
        } else if let i = header("\u{01}vorbis"), i + 16 <= b.count {
            rate = Double(le(i + 12, 4))
        }
        guard rate > 0 else { return nil }
        var end = b.count
        while let page = b.range(of: Data("OggS".utf8), options: .backwards, in: 0..<end) {
            let i = page.lowerBound
            if i + 14 <= b.count, case let pos = le(i + 6, 8), pos != UInt64.max {   // all ones: no position on this page
                return max(0, (Double(pos) - skip) / rate)
            }
            end = i
        }
        return nil
    }
}

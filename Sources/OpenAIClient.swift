import Foundation

/// The transport to OpenAI: the transcription upload, the text model, the key check. What to ask is in Prompts and
/// TranscriptionForm; how failures read is in Notices. Every `done` runs on main.
enum OpenAIClient {
    /// One shared session: the HTTPS connection is reused between requests (saves the TLS handshake).
    /// Ephemeral: no cache, no cookies, nothing written to disk.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600   // a long file; a dictation's own watchdog gives up much sooner
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// Big bodies (a file can be 25 MB) are built here, never on main: the main thread also runs the keyboard tap.
    private static let work = DispatchQueue(label: "kol.openai", qos: .userInitiated)

    @MainActor private static var lastWarm = 0.0

    /// Opens the connection while the user is still talking, so the upload starts on a warm one.
    /// No key is sent; the 401 that comes back is expected and ignored.
    @MainActor static func warmUp() {
        guard now() - lastWarm > 20 else { return }
        lastWarm = now()
        var r = URLRequest(url: Tuning.api.appendingPathComponent("models"))
        r.httpMethod = "HEAD"
        r.timeoutInterval = 5
        session.dataTask(with: r).resume()
    }

    /// Does this key work, and may it use the transcription model? Free: it reads the model's info.
    static func checkKey(_ key: String, done: @escaping (APIError?) -> Void) {
        var r = URLRequest(url: Tuning.api.appendingPathComponent("models/\(Tuning.sttModel)"))
        r.timeoutInterval = 10
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        session.dataTask(with: r) { data, resp, err in
            let e: APIError? = if case .failure(let f) = APIError.check(data, resp, err) { f } else { nil }
            DispatchQueue.main.async { done(e) }
        }.resume()
    }

    // MARK: - speech to text

    /// Every transcription OpenAI answered, with the seconds it billed — whoever asked for it. Called on main. Set once,
    /// at launch, by the coordinator (Usage counts them); a `--selftest` run leaves it empty, so its requests never
    /// reach the user's counts.
    nonisolated(unsafe) static var billed: (Double) -> Void = { _ in }

    /// The seconds OpenAI billed, as its answer says ("usage": {"type": "duration", "seconds": …}); a model that bills
    /// in tokens doesn't say: the recording's own length.
    static func billedSeconds(_ answer: [String: Any], sent seconds: Double) -> Double {
        guard let u = answer["usage"] as? [String: Any], u["type"] as? String == "duration",
              let s = (u["seconds"] as? NSNumber)?.doubleValue, s > 0 else { return seconds }
        return s
    }

    /// audio: the recording's bytes (RAM). uploadName: "audio.m4a" / "audio.ogg" — it gives OpenAI the type, and is
    /// never the user's own file name. seconds: its length: a long file may take OpenAI longer than 30s to answer.
    static func transcribe(_ audio: Data, uploadName: String, seconds: Double, form: TranscriptionForm, key: String,
                           done: @escaping (Result<String, APIError>) -> Void) {
        work.async {
            let boundary = "kol-\(UUID().uuidString)"
            let body = form.body(audio: audio, uploadName: uploadName, boundary: boundary)
            var r = URLRequest(url: Tuning.api.appendingPathComponent("audio/transcriptions"))
            r.httpMethod = "POST"
            r.timeoutInterval = Tuning.uploadTimeout(seconds)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            session.uploadTask(with: r, from: body) { data, resp, err in
                let answer = APIError.check(data, resp, err)
                let result = answer.flatMap { j -> Result<String, APIError> in
                    guard let t = j["text"] as? String else {
                        return .failure(APIError(kind: .unexpected, detail: "no 'text' in the response"))
                    }
                    return .success(t)
                }
                let paid: Double? = if case .success(let j) = answer { billedSeconds(j, sent: seconds) } else { nil }
                DispatchQueue.main.async {
                    if let paid { billed(paid) }   // answered: billed, even when the text is not what we expected
                    done(result)
                }
            }.resume()
        }
    }

    // MARK: - the text model

    enum Reply { case text(String), failed, timedOut }

    /// One system + user message to the text model, no reasoning. Slower than `timeout` → `.timedOut` (and the request
    /// is cancelled). label: for the log. Main only: the timeout and the answer meet there.
    @MainActor static func chat(system: String, user: String, timeout: TimeInterval, label: String, key: String,
                     done: @escaping (Reply) -> Void) {
        var finished = false
        var r = URLRequest(url: Tuning.api.appendingPathComponent("chat/completions"))
        r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": Tuning.textModel,
            "reasoning_effort": "none",
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let task = session.dataTask(with: r) { data, resp, err in
            let result = APIError.check(data, resp, err)
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                switch result {
                case .success(let j):
                    let msg = (j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
                    let text = Prompts.unwrap((msg?["content"] as? String) ?? "")
                    if text.isEmpty { klog("\(label) returned no text"); done(.failed) } else { done(.text(text)) }
                case .failure(let e):
                    klog("\(label) failed: \(e.detail)")
                    done(.failed)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            guard !finished else { return }
            finished = true
            task.cancel()
            done(.timedOut)
        }
        task.resume()
    }
}

/// What the transcription request says besides the audio. The languages are a hint, never one forced language
/// (a sentence may mix them); the keywords are spelled as written: the personal dictionary, then the wake word.
struct TranscriptionForm: Equatable {
    var model = Tuning.sttModel
    var languages: [String]
    var keywords: [String]

    /// From the user's languages and dictionary, now (never frozen at the first use).
    /// Without the text model the wake word is plain words: it isn't asked for.
    static func current(languages: [String] = Prefs.shared.languages, dictionary: [String] = Prefs.shared.dictionary,
                        textModel: Bool = Prefs.shared.textModel) -> TranscriptionForm {
        TranscriptionForm(languages: languages, keywords: dictionary + (textModel ? Wake.keywords(for: languages) : []))
    }

    /// The multipart body: model, languages[], keywords[], then the file.
    func body(audio: Data, uploadName: String, boundary: String) -> Data {
        var body = Data()
        body.reserveCapacity(audio.count + 4096)   // a file can be 25 MB: grow once, not step by step
        func add(_ s: String) { body.append(contentsOf: Array(s.utf8)) }
        func field(_ name: String, _ value: String) {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        field("model", model)
        languages.forEach { field("languages[]", $0) }
        keywords.forEach { field("keywords[]", $0) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(uploadName)\"\r\nContent-Type: \(AudioFile.mime(uploadName))\r\n\r\n")
        body.append(audio)
        add("\r\n--\(boundary)--\r\n")
        return body
    }
}

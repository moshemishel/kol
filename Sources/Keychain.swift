import Foundation

/// The OpenAI key, in the login Keychain (service "kol-openai", account "kol"). Never printed, logged or shown.
///
/// Read and written through /usr/bin/security: the item was created by that tool, so it reads it back without a
/// password prompt. One read per launch — a missing key is remembered too, so a window refresh never starts a
/// process; saving a key updates what is remembered, and a remembered "missing" is read again when Kol comes to the
/// front (a key added from Terminal while Kol runs). The key lives in RAM only.
enum Keychain {
    static let service = "kol-openai"
    private static let account = "kol"

    private enum Known { case unread, missing, key(String) }
    private static var known = Known.unread
    private static let lock = NSLock()

    /// The key, or nil. The first call reads the Keychain (blocking, ~20 ms): warm it off the main thread at launch.
    static func apiKey() -> String? {
        lock.lock(); defer { lock.unlock() }
        switch known {
        case .key(let k): return k
        case .missing: return nil
        case .unread:
            let k = read()
            known = k.map(Known.key) ?? .missing
            return k
        }
    }

    static var hasKey: Bool { apiKey() != nil }

    /// Reads the Keychain again if the key was missing. True: a key is there now. Blocking: call it off the main thread.
    static func recheckIfMissing() -> Bool {
        lock.lock()
        guard case .missing = known else { lock.unlock(); return false }
        lock.unlock()
        guard let k = read() else { return false }
        lock.lock(); known = .key(k); lock.unlock()
        return true
    }

    /// Only the characters an OpenAI key is made of — so it is safe to hand to `security`.
    static func isWellFormed(_ k: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return k.hasPrefix("sk-") && (20...400).contains(k.count) && k.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// The key goes in through `security`'s stdin, never its arguments (those are visible to other processes).
    /// True only when reading it back gives the same key: the only proof it was really saved.
    static func save(_ key: String) -> Bool {
        guard isWellFormed(key) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["-i"]
        let input = Pipe()
        p.standardInput = input
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        input.fileHandleForWriting.write(Data("add-generic-password -U -a \(account) -s \(service) -w \(key)\n".utf8))
        try? input.fileHandleForWriting.close()
        p.waitUntilExit()
        let saved = read()
        lock.lock(); known = saved.map(Known.key) ?? .missing; lock.unlock()
        return saved == key
    }

    private static func read() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", service, "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let k = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? nil : k
    }
}

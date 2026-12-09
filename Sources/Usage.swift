import Foundation

/// How much was dictated and transcribed — counts only, never what. Kept per day on this Mac (about a year), for the
/// history page. Two counters: the words of dictations (and the time they saved), and every second billed for
/// transcription — dictations, files and listening to the Mac alike — with what it cost.
enum Usage {
    static let typingWPM = 40.0          // the comparison: typing at 40 words a minute
    static let keptDays = 400

    struct Total: Equatable {
        var words = 0, seconds = 0.0, count = 0
        /// Seconds of audio billed for transcription.
        var transcribed = 0.0
        /// Typing these words would have taken words/40 minutes; speaking them took `seconds`.
        var savedMinutes: Int { max(0, Int((Double(words) / Usage.typingWPM * 60 - seconds) / 60)) }
        /// At OpenAI's price per minute (`Tuning.sttDollarsPerMinute`).
        var dollars: Double { transcribed / 60 * Tuning.sttDollarsPerMinute }
        var isEmpty: Bool { words == 0 && transcribed == 0 }
    }

    enum Period: CaseIterable { case today, week, month, all }

    /// A dictation went in.
    static func add(words: Int, seconds: Double, at date: Date = Date()) {
        guard words > 0 else { return }
        var all = Prefs.shared.usageDays
        var d = all[day(date)] ?? [0, 0, 0]
        d[0] += Double(words); d[1] += seconds; d[2] += 1
        all[day(date)] = d
        Prefs.shared.usageDays = recent(all, now: date)
    }

    /// OpenAI answered a transcription and billed these seconds.
    static func addTranscribed(_ seconds: Double, at date: Date = Date()) {
        guard seconds > 0 else { return }
        var all = Prefs.shared.transcribedDays
        all[day(date), default: 0] += seconds
        Prefs.shared.transcribedDays = recent(all, now: date)
    }

    static func total(_ p: Period, now: Date = Date()) -> Total {
        let cal = Calendar.current
        let start: Date? = switch p {
        case .today: cal.startOfDay(for: now)
        case .week: cal.dateInterval(of: .weekOfYear, for: now)?.start   // the week starts as set in the Mac's region
        case .month: cal.dateInterval(of: .month, for: now)?.start
        case .all: nil
        }
        let from = start.map(day) ?? ""
        var t = Prefs.shared.usageDays.filter { $0.key >= from }.reduce(into: Total()) { t, e in
            t.words += Int(e.value[0]); t.seconds += e.value[1]; t.count += Int(e.value[2])
        }
        t.transcribed = Prefs.shared.transcribedDays.filter { $0.key >= from }.values.reduce(0, +)
        return t
    }

    private static func recent<V>(_ days: [String: V], now: Date) -> [String: V] {
        let oldest = day(Calendar.current.date(byAdding: .day, value: -keptDays, to: now) ?? now)
        return days.filter { $0.key >= oldest }
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func day(_ d: Date) -> String { dayFormat.string(from: d) }
}

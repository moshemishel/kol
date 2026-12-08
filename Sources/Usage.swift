import Foundation

/// How much you dictated — counts only, never what. Kept per day on this Mac (about a year), for the menu.
enum Usage {
    static let typingWPM = 40.0          // the comparison: typing at 40 words a minute
    private static let key = "usage"     // ["2026-11-24": [words, seconds spoken, dictations]]

    struct Total {
        var words = 0, seconds = 0.0, count = 0
        /// Typing these words would have taken words/40 minutes; speaking them took `seconds`.
        var savedMinutes: Int { max(0, Int((Double(words) / Usage.typingWPM * 60 - seconds) / 60)) }
    }

    enum Period: CaseIterable { case today, week, month, all }

    static func add(words: Int, seconds: Double, at date: Date = Date()) {
        guard words > 0 else { return }
        var all = load()
        var d = all[day(date)] ?? [0, 0, 0]
        d[0] += Double(words); d[1] += seconds; d[2] += 1
        all[day(date)] = d
        let oldest = day(Calendar.current.date(byAdding: .day, value: -400, to: date) ?? date)
        UserDefaults.standard.set(all.filter { $0.key >= oldest }, forKey: key)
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
        return load().filter { $0.key >= from }.reduce(into: Total()) { t, e in
            t.words += Int(e.value[0]); t.seconds += e.value[1]; t.count += Int(e.value[2])
        }
    }

    static func words(in text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    private static func load() -> [String: [Double]] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]])?.filter { $0.value.count == 3 } ?? [:]
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func day(_ d: Date) -> String { dayFormat.string(from: d) }
}

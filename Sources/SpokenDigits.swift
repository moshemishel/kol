import Foundation

/// Digits read out one after the other are written as digits: "ארבע שבע שתיים תשע" → "4729". Local, no text model.
/// Only a run counts: four in a row, or three with a zero among them (a phone prefix). Fewer stay as said ("אחת ושתיים",
/// "שתיים שלוש דוגמאות"). Amounts, dates and addresses are the transcriber's own: it already writes them as numbers.
/// Masculine and feminine count alike, also mixed in one run: people read digits out both ways.
enum SpokenDigits {
    // Not "שנים" (also "years": "שלוש ארבע חמש שנים"), nor "שני" / "שתי", which always count something.
    private static let words: [String: Int] = [
        "אפס": 0, "אחת": 1, "אחד": 1, "שתיים": 2, "שתים": 2, "שניים": 2, "שלוש": 3, "שלושה": 3, "ארבע": 4, "ארבעה": 4,
        "חמש": 5, "חמישה": 5, "חמשה": 5, "שש": 6, "שישה": 6, "ששה": 6, "שבע": 7, "שבעה": 7, "שמונה": 8, "תשע": 9, "תשעה": 9,
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    /// After a run: its last word is part of a bigger number ("ארבע עשרה", "שבע מאות", "שמונה וחצי").
    private static let bigger: Set<String> = [
        "עשר", "עשרה", "מאות", "אלף", "אלפים", "מיליון", "מיליארד", "נקודה", "וחצי", "ורבע",
        "hundred", "thousand", "million", "billion", "point",
    ]
    private static let point: Set<String> = ["נקודה", "point"]

    /// A digit word, or a digit the transcriber already wrote (not a piece of 3.5, 12:30 or 5%).
    private static let digit: String = {
        let any = words.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        return "(?:(?<![\\p{L}\\p{M}\\p{N}])(?:\(any))(?![\\p{L}\\p{M}\\p{N}])"
            + "|(?<![\\p{L}\\p{N}])(?<![0-9][.:/,])[0-9](?![\\p{L}\\p{N}%]|[.:/,][0-9]))"
    }()
    private static let gap = "[ \\t]*[,\\-־–]?[ \\t]*"
    // *+ : a run is taken whole or not at all, never cut short to make the rest fit
    private static let run = try! NSRegularExpression(pattern: "\(digit)(?:\(gap)\(digit))*+", options: .caseInsensitive)
    private static let one = try! NSRegularExpression(pattern: digit, options: .caseInsensitive)

    static func written(_ text: String) -> String {
        let s = text as NSString
        var out = text
        for m in run.matches(in: text, range: NSRange(location: 0, length: s.length)).reversed() {
            guard let (range, digits) = rewrite(m.range, in: s) else { continue }
            out = (out as NSString).replacingCharacters(in: range, with: digits)
        }
        return out
    }

    private static func rewrite(_ range: NSRange, in s: NSString) -> (NSRange, String)? {
        let found = one.matches(in: s as String, range: range).map(\.range)
        let said = found.map { s.substring(with: $0).lowercased() }
        var values = said.compactMap { words[$0] ?? Int($0) }
        guard values.count == found.count, said.contains(where: { words[$0] != nil }) else { return nil }

        let gaps = zip(found, found.dropFirst()).map { a, b in
            s.substring(with: NSRange(location: NSMaxRange(a), length: b.location - NSMaxRange(a)))
        }
        // a comma after every digit: a list, and it stays one. Otherwise the commas are pauses in one number.
        let isList = gaps.allSatisfy { $0.contains(",") }

        let after = s.substring(from: NSMaxRange(range)), before = s.substring(to: range.location)
        let next = firstWord(after)
        if let next, bigger.contains(next.word) { return nil }
        if let last = before.split(whereSeparator: \.isWhitespace).last, point.contains(last.lowercased()) { return nil }

        // "אחת, שתיים, שלוש וארבע": the last of a list
        var end = NSMaxRange(range), tail = ""
        if let next, next.word.hasPrefix("ו"), let v = words[String(next.word.dropFirst())] {
            guard isList else { return nil }
            if let then = firstWord((after as NSString).substring(from: next.end)), bigger.contains(then.word) { return nil }
            end += next.end
            tail = (after as NSString).substring(to: next.start) + "ו-\(v)"
            values.append(v)
        }
        guard values.count >= 4 || (values.count == 3 && values.contains(0)) else { return nil }

        let digits = values.prefix(found.count).map(String.init)
        var text = digits[0]
        for (g, d) in zip(gaps, digits.dropFirst()) { text += (isList ? g : "") + d }
        return (NSRange(location: range.location, length: end - range.location), text + tail)
    }

    /// The word right after a run, with only spaces or a comma before it.
    private static let nextWord = try! NSRegularExpression(pattern: "^[ \\t]*,?[ \\t]*([\\p{L}\\p{M}]+)")
    private static func firstWord(_ s: String) -> (word: String, start: Int, end: Int)? {
        guard let r = nextWord.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))?.range(at: 1) else { return nil }
        return ((s as NSString).substring(with: r).lowercased(), r.location, NSMaxRange(r))
    }
}

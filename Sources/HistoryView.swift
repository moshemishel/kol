import SwiftUI

/// "היסטוריה", the settings window's third page: how much you dictated (four counts), then the last week's
/// dictations by day — a copy button on the row under the mouse — and clearing it all, confirmed in place (never an alert).
/// A click on a row copies it.
struct HistoryView: View {
    @ObservedObject var model: SettingsModel
    var height: CGFloat = 640
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 0) {
                    ForEach(Array(Self.periods.enumerated()), id: \.offset) { i, p in
                        if i > 0 { Divider().frame(height: 34) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(iso(Usage.total(p.1).words.formatted()))
                                .font(.system(size: 17, weight: .semibold)).monospacedDigit()
                            Text("מילים · \(p.0)").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                    }
                }
                .padding(.vertical, 2)
            } footer: {
                if let s = saved { Text(s).foregroundStyle(.secondary) }
            }

            if model.history.isEmpty {
                Section {
                    Text(History.enabled ? "עוד אין הכתבות" : "שמירת ההיסטוריה כבויה. אפשר להדליק אותה בהגדרות, תחת „כללי”.")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(History.byDay(model.history), id: \.day) { day in
                    Section(Self.dayTitle(day.day)) {
                        ForEach(day.entries, id: \.at) { e in
                            Row(entry: e) { model.controller?.copyFromHistory(e.text) }
                        }
                    }
                }
                Section {
                    HStack(spacing: 10) {
                        Spacer()
                        if confirming {
                            Text("למחוק את כל \(iso(String(model.history.count))) ההכתבות?")
                            Button("כן, למחוק", role: .destructive) { model.clearHistory(); confirming = false }.foregroundStyle(.red)
                            Button("ביטול") { confirming = false }
                        } else {
                            Button("מחיקת כל ההיסטוריה", role: .destructive) { confirming = true }.foregroundStyle(.red)
                        }
                        Spacer()
                    }
                } footer: {
                    Text("רק הטקסט והשעה, מהשבוע האחרון, ורק במחשב הזה.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: height)
        .environment(\.layoutDirection, .rightToLeft)
    }

    static let periods: [(String, Usage.Period)] = [("היום", .today), ("השבוע", .week), ("החודש", .month), ("מההתחלה", .all)]

    /// "לעומת הקלדה של 40 מילים בדקה, חסכת השבוע כ־2.2 שעות." — nothing before there is something to say.
    private var saved: String? {
        let m = Usage.total(.week).savedMinutes
        guard m > 0 else { return nil }
        let t = m >= 120 ? "\(iso(String(format: "%.1f", Double(m) / 60))) שעות" : "\(iso(String(m))) דקות"
        return "לעומת הקלדה של \(iso(String(Int(Usage.typingWPM)))) מילים בדקה, חסכת השבוע כ־\(t)."
    }

    private func iso(_ s: String) -> String { "\u{2066}\(s)\u{2069}" }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "היום" }
        if cal.isDateInYesterday(day) { return "אתמול" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "he_IL")
        f.dateFormat = "EEEE, d.M"
        return f.string(from: day)
    }

    /// [time]  [text, two lines at most]  [העתקה — only under the mouse]
    private struct Row: View {
        let entry: History.Entry
        let copy: () -> Void
        @State private var hover = false

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Row.time.string(from: entry.at)).monospacedDigit().foregroundStyle(.secondary)
                Text("\u{2068}\(entry.text)\u{2069}").lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Button("העתקה", action: copy).controlSize(.small).opacity(hover ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: copy)          // a click anywhere on the row copies, as the menu did
            .onHover { hover = $0 }
            .help(String(entry.text.prefix(600)))
        }

        static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
    }
}

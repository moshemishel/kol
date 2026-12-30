import SwiftUI

/// "History", a page of Kol's window: how much was dictated (this week big, with the time it saved; today, this month
/// and all time beside it) — or, on the card's switch, how long was transcribed and what it cost — then the last
/// recording, to listen to (and to transcribe, if it was cancelled or could not be sent), and the last week's texts by
/// day (dictations, and what the Mac played) — a click on a row copies it — and clearing it all, confirmed in place
/// (never an alert).
struct HistoryPage: View {
    @ObservedObject var model: WindowModel
    var height: CGFloat = MainView.pageHeight
    /// The counts change as transcriptions come in, and the card's switch is a setting.
    @ObservedObject private var prefs = Prefs.shared
    @State private var confirming = false

    var body: some View {
        Form {
            if !Usage.total(.all).isEmpty { Section { summary } }   // a first day: no row of zeros

            if let r = model.lastRecording {
                Section { LastRow(recording: r, play: model.playLastRecording, stop: model.stopLastRecording,
                                  send: model.sendLastRecording) }
            }

            if model.history.isEmpty {
                Section { empty }
            } else {
                ForEach(Array(History.byDay(model.history).enumerated()), id: \.element.day) { i, day in
                    Section {
                        ForEach(day.entries, id: \.at) { e in
                            Row(entry: e) { model.copy(e) }
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(Self.dayTitle(day.day))
                            Spacer()
                            // once, over the first day: what a click does
                            if i == 0 {
                                Text(tr("Click a row to copy it", "לחיצה על שורה מעתיקה אותה"))
                                    .font(.caption).fontWeight(.regular).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !model.history.isEmpty || model.lastRecording != nil { Section { } footer: { clearing } }
        }
        .formStyle(.grouped)
        .frame(width: MainView.width, height: height)
    }

    // MARK: - the counts

    /// This week first and big; today, this month and all time small beside it. Words (with the time they saved), or
    /// the time transcribed (with what it cost) — the switch on top.
    private var summary: some View {
        let cost = prefs.historyShowsCost
        let week = Usage.total(.week)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tr("This week", "השבוע")).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Picker(tr("Show", "הצגה"), selection: $prefs.historyShowsCost) {
                    Text(tr("Words", "מילים")).tag(false)
                    Text(tr("Time and cost", "זמן ועלות")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    if cost { weekCost(week) } else { weekWords(week) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider().frame(height: 76)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    ForEach([Usage.Period.today, .month, .all], id: \.self) { period in
                        let t = Usage.total(period)
                        GridRow {
                            Text(Self.periodName(period)).foregroundStyle(.secondary)
                            if cost {
                                Text(Self.shortDuration(t.transcribed)).monospacedDigit().fontWeight(.medium)
                                    .gridColumnAlignment(.trailing)
                                Text(Self.dollars(t.dollars)).monospacedDigit().foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                            } else {
                                Text(Loc.number(t.words)).monospacedDigit().fontWeight(.medium)
                                    .gridColumnAlignment(.trailing)
                            }
                        }
                    }
                }
                .font(.callout)
                .fixedSize()
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func weekWords(_ week: Usage.Total) -> some View {
        big(Loc.number(week.words), week.words == 1 ? tr("word", "מילה") : tr("words", "מילים"))
        if let s = saved(week.savedMinutes) {
            Label(s, systemImage: "clock.arrow.circlepath")
                .font(.callout.weight(.medium)).foregroundStyle(Brand.accentText)
            caption(tr("compared with typing at \(Loc.number(Int(Usage.typingWPM))) words a minute",
                       "לעומת הקלדה של \(Loc.number(Int(Usage.typingWPM))) מילים בדקה"))
        }
    }

    @ViewBuilder private func weekCost(_ week: Usage.Total) -> some View {
        let length = Self.duration(week.transcribed)
        big(length.number, length.unit)
        Label(tr("Estimated cost: \(Self.dollars(week.dollars))", "עלות משוערת: \(Self.dollars(week.dollars))"),
              systemImage: "dollarsign.circle")
            .font(.callout.weight(.medium)).foregroundStyle(Brand.accentText)
        caption(tr("All transcriptions, voice messages too", "כל התמלולים, גם הודעות קוליות"))
        caption(tr("\(Self.price) a minute, OpenAI's price in \(Self.priceMonth)",
                   "\(Self.price) לדקה, מחיר \(ltr("OpenAI")) מ\(Self.priceMonth)"))
    }

    private func big(_ number: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(number).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(unit).font(.callout).foregroundStyle(.secondary)
        }
    }

    /// In Hebrew a right-to-left mark first: a line that opens with a price must still read from the right.
    private func caption(_ s: String) -> some View {
        Text((Loc.isRTL ? "\u{200F}" : "") + s).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private static func periodName(_ period: Usage.Period) -> String {
        switch period {
        case .today: tr("Today", "היום")
        case .week: tr("This week", "השבוע")
        case .month: tr("This month", "החודש")
        case .all: tr("All time", "מההתחלה")
        }
    }

    /// "About 2.2 hours saved" — nothing until there is.
    private func saved(_ m: Int) -> String? {
        guard m > 0 else { return nil }
        if m >= 120 {
            let h = Self.decimal(Double(m) / 60)
            return tr("About \(h) hours saved", "נחסכו כ־\(h) שעות")
        }
        return m == 1 ? tr("About a minute saved", "נחסכה כדקה")
                      : tr("About \(Loc.number(m)) minutes saved", "נחסכו כ־\(Loc.number(m)) דקות")
    }

    // MARK: - time and money, worded

    /// Whole minutes up to two hours, then hours with one decimal. Any sound at all is at least a minute.
    static func duration(_ seconds: Double) -> (number: String, unit: String) {
        let m = seconds > 0 ? max(1, Int((seconds / 60).rounded())) : 0
        if m >= 120 { return (decimal(Double(m) / 60), tr("hours", "שעות")) }
        return (Loc.number(m), m == 1 ? tr("minute", "דקה") : tr("minutes", "דקות"))
    }

    /// The same, for the small table: "42 min", "3.4 h".
    static func shortDuration(_ seconds: Double) -> String {
        let d = duration(seconds)
        return d.unit == tr("hours", "שעות") ? tr("\(d.number) h", "\(d.number) שע׳") : tr("\(d.number) min", "\(d.number) דק׳")
    }

    /// Dollars, to the cent; a few seconds' worth is "<$0.01", never a misleading "$0.00".
    static func dollars(_ d: Double) -> String {
        let s = d <= 0 ? "$0" : d < 0.005 ? "<$0.01" : "$" + String(format: "%.2f", d)
        return ltr(s)
    }

    private static var price: String { ltr("$" + String(Tuning.sttDollarsPerMinute)) }

    /// When the price was read, in the UI's language.
    private static var priceMonth: String {
        let f = DateFormatter()
        f.locale = Loc.locale
        f.setLocalizedDateFormatFromTemplate(Loc.isRTL ? "MMMMyyyy" : "MMMyyyy")   // "דצמבר 2026", "Dec 2026"
        return Calendar.current.date(from: Tuning.sttPriceAsOf).map(f.string) ?? ""
    }

    private static func decimal(_ x: Double) -> String {
        ltr(x.formatted(.number.precision(.fractionLength(1)).locale(Loc.locale)))
    }

    // MARK: - empty, clearing

    @ViewBuilder private var empty: some View {
        let on = Prefs.shared.keepHistory
        VStack(spacing: 6) {
            Image(systemName: on ? "text.bubble" : "clock.badge.xmark")
                .font(.system(size: 26)).foregroundStyle(.tertiary).padding(.bottom, 4)
            Text(on ? tr("No dictations yet", "עוד אין הכתבות") : tr("History is off", "שמירת ההיסטוריה כבויה"))
                .font(.headline)
            Text(on ? tr("Hold \(KeyName.rightOption) and speak. Each dictation shows up here, and a click copies it.",
                         "מחזיקים את \(KeyName.rightOption) ומדברים. כל הכתבה תופיע כאן, ולחיצה עליה תעתיק אותה.")
                    : tr("It can be turned on in Settings, under “General”.", "אפשר להדליק אותה בהגדרות, תחת „כללי”."))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    /// What is kept, and clearing it, confirmed in place.
    private var clearing: some View {
        let texts = !model.history.isEmpty, recording = model.lastRecording != nil
        return VStack(spacing: 8) {
            VStack(spacing: 2) {
                if texts {
                    Text(tr("Dictations and what the Mac played: only the text and the time, from the last week, and only on this Mac.",
                            "הכתבות ומה שהמחשב השמיע: רק הטקסט והשעה, מהשבוע האחרון, ורק במחשב הזה."))
                }
                if recording {
                    Text(tr("The last recording, even a cancelled one: in memory only, until the next one or until Kol quits.",
                            "ההקלטה האחרונה, גם אם בוטלה: בזיכרון בלבד, עד ההקלטה הבאה או עד היציאה מ־\(ltr("Kol"))."))
                }
            }
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if confirming {
                    Text(Self.question(texts: model.history.count, recording: recording))
                    Button(tr("Yes, delete", "כן, למחוק"), role: .destructive) { model.clearHistory(); confirming = false }
                        .foregroundStyle(.red)
                    Button(tr("Cancel", "ביטול")) { confirming = false }
                } else {
                    Button(texts ? tr("Clear all history", "מחיקת כל ההיסטוריה") : tr("Delete the recording", "מחיקת ההקלטה"), role: .destructive) { confirming = true }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity)
    }

    /// What a yes deletes, all of it.
    static func question(texts n: Int, recording: Bool) -> String {
        switch (n, recording) {
        case (0, _): tr("Delete the last recording?", "למחוק את ההקלטה האחרונה?")
        case (1, false): tr("Delete the one text?", "למחוק את הטקסט?")
        case (1, true): tr("Delete the text and the recording?", "למחוק את הטקסט ואת ההקלטה?")
        case (_, false): tr("Delete all \(Loc.number(n)) texts?", "למחוק את כל \(Loc.number(n)) הטקסטים?")
        case (_, true): tr("Delete all \(Loc.number(n)) texts and the recording?", "למחוק את כל \(Loc.number(n)) הטקסטים ואת ההקלטה?")
        }
    }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return tr("Today", "היום") }
        if cal.isDateInYesterday(day) { return tr("Yesterday", "אתמול") }
        let f = DateFormatter()
        f.locale = Loc.locale
        if Loc.isRTL { f.dateFormat = "EEEE, d.M" } else { f.setLocalizedDateFormatFromTemplate("EEEEMMMd") }
        return f.string(from: day)
    }

    /// [play / stop]  [title; under it when it was recorded, or the progress while it plays]  [transcribe, if it has no text]  [length]
    private struct LastRow: View {
        let recording: LastRecording.Info
        let play: () -> Void, stop: () -> Void, send: () -> Void

        var body: some View {
            let since = recording.playingSince
            let action = since == nil ? tr("Play the last recording", "השמעת ההקלטה האחרונה") : tr("Stop playing", "עצירת ההשמעה")
            HStack(spacing: 12) {
                Button(action: since == nil ? play : stop) {
                    Image(systemName: since == nil ? "play.circle.fill" : "stop.circle.fill")
                        .font(.system(size: 26)).foregroundStyle(Brand.accent)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(action)
                .accessibilityLabel(action)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Last recording", "ההקלטה האחרונה"))
                    Group {
                        if let since {
                            // the clock tells how far it got: the player itself is never asked
                            TimelineView(.periodic(from: since, by: 0.1)) { t in
                                ProgressView(value: min(1, max(0, t.date.timeIntervalSince(since) / max(recording.seconds, 0.1))))
                            }
                            .accessibilityHidden(true)
                        } else {
                            Text(verbatim: "\(HistoryPage.dayTitle(recording.at)) · \(ltr(Row.time.string(from: recording.at)))"
                                 + (recording.waits ? " · " + tr("not transcribed", "לא תומללה") : ""))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 16)   // the row keeps its height when it starts playing
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if recording.waits {
                    Button(tr("Transcribe", "תמלול"), action: send)
                        .help(tr("The text is copied, and kept in the history", "הטקסט יועתק ויישמר בהיסטוריה"))
                }
                Text(Loc.clock(recording.seconds)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    .accessibilityLabel(tr("Length \(Loc.clock(recording.seconds))", "אורך \(Loc.clock(recording.seconds))"))
            }
            .padding(.vertical, 2)
        }
    }

    /// [time]  [from the Mac: its icon]  [text, two lines at most]  [copy icon under the mouse; "Copied" for a moment after a click]
    /// The whole row is the button.
    private struct Row: View {
        let entry: History.Entry
        let copy: () -> Void
        @State private var hover = false
        @State private var copied = false

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Row.time.string(from: entry.at)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                if entry.fromMac == true {
                    let source = tr("From the Mac", "מהמחשב")
                    Image(systemName: "desktopcomputer").font(.callout).foregroundStyle(.secondary)
                        .help(source).accessibilityLabel(source)
                }
                // each entry in its own direction (a first-strong isolate): Hebrew and English rows side by side;
                // only its start: 20 minutes of speech are not laid out for two lines
                Text("\u{2068}\(entry.text.prefix(300))\u{2069}").lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if copied {
                        Label(tr("Copied", "הועתק"), systemImage: "checkmark").foregroundStyle(Brand.accentText)
                    } else {
                        Image(systemName: "doc.on.doc").foregroundStyle(.secondary).opacity(hover ? 1 : 0)
                    }
                }
                .font(.callout)
                .frame(minWidth: 20, alignment: .trailing)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.06 : 0)))
            .padding(.horizontal, -6)
            .contentShape(Rectangle())
            .onTapGesture {
                copy()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .onHover { hover = $0 }
            .help(String(entry.text.prefix(600)))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(tr("Copies the text", "מעתיק את הטקסט"))
        }

        static let time: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "HH:mm"
            return f
        }()
    }
}

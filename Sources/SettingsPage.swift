import SwiftUI

/// "Settings", a page of Kol's window: every setting, in a System-Settings-style form. It ends with General (quitting
/// is its last row) and Diagnostics. The wake word's instructions are not repeated here: they are on Keys & Instructions.
struct SettingsPage: View {
    @ObservedObject var model: WindowModel
    @ObservedObject private var prefs = Prefs.shared
    var height: CGFloat = MainView.pageHeight

    var body: some View {
        Form {
            keySection
            dictationSection
            languagesSection
            dictionarySection
            snippetsSection
            voiceMessagesSection
            Section(tr("Microphone and sound", "מיקרופון ושמע")) {
                setting(tr("Lower the sound while dictating", "הנמכת שמע בזמן הכתבה"),
                        tr("Music and videos go down to 30% and come back when you're done",
                           "מוזיקה וסרטונים יורדים ל־30% וחוזרים בסיום"), $prefs.lowerVolume)
            }
            generalSection
            diagnosticsSection
        }
        .formStyle(.grouped)
        .frame(width: MainView.width, height: height)
    }

    private func setting(_ title: String, _ caption: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    /// Under a section, on the UI's leading side even when it fits on one line.
    private func footer(_ s: String) -> some View {
        Text(s).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - the key

    private var keySection: some View {
        Section {
            KeyField(key: model.key)
        } header: {
            Text(tr("OpenAI key", "מפתח \(ltr("OpenAI"))"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                footer(tr("Kept in this Mac's Keychain and sent only to OpenAI. Transcription is billed to your OpenAI account.",
                          "נשמר ב־Keychain של המחשב ונשלח רק ל־OpenAI. התמלול מחויב בחשבון ה־OpenAI של המפתח."))
                Link(tr("Where do I get a key?", "איפה משיגים מפתח?"), destination: Links.apiKeys).font(.callout)
            }
        }
    }

    // MARK: - dictation

    private var dictationSection: some View {
        Section(tr("Dictation", "הכתבה")) {
            setting(tr("\(Wake.name) and spoken commands", "\(Wake.name) ופקודות קוליות"),
                    tr("Requests with “\(Wake.name)”, new lines and symbols, through OpenAI's text model. Off: recordings are only transcribed.",
                       "בקשות עם „\(Wake.name)”, שורה חדשה וסימנים, דרך מודל השפה של \(ltr("OpenAI")). כבוי: ההקלטות רק מתומללות."),
                    $prefs.textModel)
            setting(tr("No period at the end of chat messages", "בלי נקודה בסוף הודעות צ׳אט"),
                    tr("In WhatsApp, Telegram, Messages, Slack and the like", "ב־WhatsApp, Telegram, Messages, Slack ודומיהן"),
                    $prefs.chatNoPeriod)
            setting(tr("A sound when you can talk", "צליל כשאפשר לדבר"),
                    tr("A short sound the moment the mic really records", "צליל קצר ברגע שהמיקרופון באמת מקליט"),
                    $prefs.readySound)
        }
    }

    // MARK: - languages and words

    private var languagesSection: some View {
        Section {
            LanguagesEditor(languages: $prefs.languages)
        } header: {
            Text(tr("Languages you speak", "שפות הדיבור"))
        } footer: {
            footer(tr("Transcription expects these languages. Mixing them in one sentence is fine.",
                      "התמלול מצפה לשפות האלה. אפשר לערבב אותן באותו משפט."))
        }
    }

    @State private var newWord = ""

    private var dictionarySection: some View {
        Section {
            ForEach(prefs.dictionary, id: \.self) { word in
                HStack {
                    Text(ltrIfLatin(word))
                    Spacer()
                    Button { prefs.dictionary.removeAll { $0 == word } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(tr("Remove", "הסרה"))
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(Brand.accent)
                TextField(tr("New word", "מילה חדשה"), text: $newWord,
                          prompt: Text(tr("Add a word, spelled the way you want it", "מילה להוספה, בכתיב הנכון")))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .onSubmit(addWord)
                Button(tr("Add", "הוספה"), action: addWord)
                    .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("Personal dictionary", "מילון אישי"))
                Text(tr("A word the transcription keeps getting wrong? Add it here, spelled right, and it will be written that way. For names, brands and work terms, like “Siobhan”, not “Shivaun”.",
                        "מילה שהתמלול כותב לא נכון? מוסיפים אותה כאן בכתיב הנכון, והתמלול יכתוב אותה כך. מתאים לשמות, למותגים ולמונחים מהעבודה, למשל \(ltr("Figma")) ולא „פיגמה”."))
                    .font(.callout).fontWeight(.regular).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            footer(tr("The list goes to OpenAI with each recording.", "הרשימה נשלחת ל־\(ltr("OpenAI")) עם כל הקלטה."))
        }
    }

    private func addWord() {
        let w = newWord.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        prefs.dictionary.append(w)
        newWord = ""
    }

    /// A Latin word in a Hebrew list keeps its order.
    private func ltrIfLatin(_ s: String) -> String {
        s.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) } ? s : ltr(s)
    }

    private var snippetsSection: some View {
        Section {
            ForEach($prefs.snippets) { $item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField(tr("When you say", "כשאומרים"), text: $item.phrase,
                                  prompt: Text(tr("e.g. my signature", "למשל: החתימה שלי")))
                        Button { prefs.snippets.removeAll { $0.id == item.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help(tr("Delete the snippet", "מחיקת הקיצור"))
                    }
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $item.text)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .scrollIndicators(.never)
                            .frame(height: 52)
                        if item.text.isEmpty {
                            Text(tr("The text to paste", "הטקסט שיודבק"))
                                .foregroundStyle(.tertiary).padding(.horizontal, 5).allowsHitTesting(false)
                        }
                    }
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }
                .padding(.vertical, 2)
            }
            Button(tr("Add a snippet", "הוספת קיצור")) { prefs.snippets.append(Snippets.Item(phrase: "", text: "")) }
        } header: {
            Text(tr("Voice snippets", "קיצורים קוליים"))
        } footer: {
            footer(tr("Say only the phrase, with no other words, and the text saved here is pasted. The text stays on this Mac and is never sent to OpenAI.",
                      "אומרים רק את הביטוי, בלי מילים נוספות, ומודבק הטקסט שנשמר כאן. הטקסט נשמר רק במחשב הזה ולא נשלח ל־OpenAI."))
        }
    }

    // MARK: - voice messages

    private var voiceMessagesSection: some View {
        Section {
            Picker(tr("A voice message saved to Downloads", "הודעה קולית שנשמרת בהורדות"), selection: $prefs.downloads) {
                Text(tr("Don't transcribe", "לא לתמלל")).tag(Prefs.Downloads.off)
                Text(tr("Transcribe", "לתמלל")).tag(Prefs.Downloads.transcribe)
                Text(tr("Transcribe, then move to the Trash", "לתמלל ולהעביר לפח")).tag(Prefs.Downloads.trash)
            }
            .onChange(of: prefs.downloads) { model.downloadsChanged() }
        } header: {
            Text(tr("Voice messages", "הודעות קוליות"))
        } footer: {
            footer(tr("A voice message saved from a chat app to Downloads is transcribed automatically, if it's up to 5 minutes long. Any other audio file that lands there: a short tap of \(KeyName.rightOption) transcribes it. The text doesn't go into the history.",
                      "הודעה קולית ששומרים מאפליקציית צ׳אט לתיקיית ההורדות מתומללת אוטומטית, אם היא עד 5 דקות. כל קובץ שמע אחר שמגיע לשם: לחיצה קצרה על \(KeyName.rightOption) מתמללת אותו. הטקסט לא נכנס להיסטוריה."))
        }
    }

    // MARK: - general

    private var generalSection: some View {
        Section(tr("General", "כללי")) {
            HStack {
                Text(tr("App language", "שפת האפליקציה"))
                Spacer()
                UILanguageSwitch().labelsHidden()
            }
            setting(tr("Keep a week of history", "שמירת היסטוריה לשבוע"),
                    tr("Up to 100 recent dictations, only on this Mac", "עד 100 הכתבות אחרונות, רק במחשב הזה"),
                    $prefs.keepHistory)
            setting(tr("Open at login", "פתיחה עם הדלקת המחשב"), nil, $model.launchAtLogin)
            HStack {
                Text(tr("Pill position", "מיקום הכדור"))
                Spacer()
                if prefs.pillSpot != nil {
                    Button(tr("Put it back", "החזרה למקום הרגיל")) { model.resetPill() }
                }
                Button(tr("Move…", "הזזה…")) { model.movePill() }
            }
            HStack {
                Text(tr("Quit Kol", "יציאה מ־\(ltr("Kol"))"))
                Spacer()
                Button(tr("Quit", "יציאה")) { NSApp.terminate(nil) }
            }
        }
    }

    // MARK: - diagnostics

    private var diagnosticsSection: some View {
        let stats = model.stats
        return Section {
            LabeledContent(tr("Last processing", "עיבוד אחרון"),
                           value: stats?.latency.map { seconds($0, digits: 1) } ?? tr("No dictations yet", "עוד לא היו הכתבות"))
            if let ms = stats?.micReadyMs {
                LabeledContent(tr("Mic opening", "פתיחת המיקרופון"), value: seconds(Double(ms) / 1000, digits: 2))
            }
            HStack {
                Text(tr("The log", "הלוג"))
                Spacer()
                Button(tr("Open", "פתיחה")) { NSWorkspace.shared.open(Log.url) }
            }
        } header: {
            Text(tr("Diagnostics", "אבחון"))
        } footer: {
            footer(tr("The log holds timings and errors, never what was said.", "בלוג יש זמנים ושגיאות, אף פעם לא מה שנאמר."))
        }
    }

    private func seconds(_ s: Double, digits: Int) -> String {
        let n = ltr(s.formatted(.number.precision(.fractionLength(digits)).locale(Loc.locale)))
        return tr("\(n) seconds", "\(n) שניות")
    }
}

enum Links {
    static let apiKeys = URL(string: "https://platform.openai.com/api-keys")!
    static let billing = URL(string: "https://platform.openai.com/settings/organization/billing/overview")!
}

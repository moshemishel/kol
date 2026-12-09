import SwiftUI

/// The languages the user speaks, as the wizard and the settings edit them: the list (each removable while another
/// one remains), and a searchable list of every language the transcriber handles, to add one.
struct LanguagesEditor: View {
    @Binding var languages: [String]
    @State private var adding = false
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(languages, id: \.self) { code in
                HStack {
                    Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Brand.accent)
                    Text(Languages.name(code))
                    Spacer()
                    Button { languages.removeAll { $0 == code } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .disabled(languages.count == 1)   // never empty: the transcriber needs one
                        .help(tr("Remove", "הסרה"))
                }
            }
            if adding { picker } else {
                Button(tr("Add a language…", "הוספת שפה…")) { adding = true }
                    .buttonStyle(.link)
                    .padding(.top, 2)
            }
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(tr("Search", "חיפוש"), text: $search, prompt: Text(tr("Search languages", "חיפוש שפה")))
                    .textFieldStyle(.roundedBorder)
                Button(tr("Done", "סיום")) { adding = false; search = "" }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(candidates, id: \.self) { code in
                        Button {
                            languages.append(code)
                            search = ""
                        } label: {
                            Text(Languages.name(code))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 132)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
        }
    }

    /// Not yet in the list, matching the search by its name in the UI's language, in English, or its code.
    private var candidates: [String] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return Languages.supported.subtracting(languages)
            .filter { code in
                q.isEmpty || [Languages.name(code), Languages.englishName(code), code]
                    .contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
            .sorted { Languages.name($0).localizedStandardCompare(Languages.name($1)) == .orderedAscending }
    }
}

/// English / עברית: the UI language, each written in itself so either reader finds theirs.
struct UILanguageSwitch: View {
    var body: some View {
        Picker(tr("App language", "שפת האפליקציה"), selection: Binding(get: { Loc.language }, set: { Loc.choose($0) })) {
            ForEach(UILanguage.allCases) { Text($0.nativeName).tag($0) }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }
}

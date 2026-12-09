import SwiftUI

/// The OpenAI key field, in the settings and in the wizard: what was typed, the check with OpenAI, the saving.
/// A key is saved only after OpenAI accepted it, only in the Keychain, and never shown again.
@MainActor final class KeyEntry: ObservableObject {
    /// What the last try said. Worded when shown, so a language switch counts at once.
    enum Note: Equatable {
        case malformed, rejected(APIError.Kind), notSaved, saved

        var ok: Bool { self == .saved }
        var text: String {
            switch self {
            case .malformed: tr("That doesn't look like an OpenAI key. A key starts with sk-",
                                "זה לא נראה כמו מפתח של \(ltr("OpenAI")). מפתח מתחיל ב־\(ltr("sk-"))")
            case .rejected(let kind): APIError.message(kind)
            case .notSaved: tr("Couldn't save it in the Keychain", "השמירה ב־\(ltr("Keychain")) נכשלה")
            case .saved: tr("The key was checked and saved", "המפתח נבדק ונשמר")
            }
        }
    }

    @Published private(set) var saved: Bool
    @Published var editing: Bool
    @Published var draft = ""
    @Published private(set) var checking = false
    @Published var note: Note?
    var onSaved: (() -> Void)?

    /// saved: whether a key is in the Keychain (the snapshots pass it, so nothing is read).
    init(saved: Bool) {
        self.saved = saved
        editing = !saved
    }

    /// The Keychain is read once per launch (Keychain.swift), so this is cheap after the first time.
    convenience init() { self.init(saved: Keychain.hasKey) }

    func reload() {
        saved = Keychain.hasKey
        if !saved { editing = true }
    }

    func startEditing() { editing = true; note = nil }
    func cancelEditing() { editing = false; draft = ""; note = nil }
    /// The window closed: what was typed goes.
    func closeEditing() { if saved { cancelEditing() } else { draft = "" } }

    func save() {
        let k = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Keychain.isWellFormed(k) else { note = .malformed; return }
        checking = true
        note = nil
        OpenAIClient.checkKey(k) { [weak self] err in
            if let err {
                klog("api key check failed: \(err.detail.prefix { $0 != ":" })")   // the status only, never the key
                self?.finish(.rejected(err.kind))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {   // `security` is a process: not on the main thread
                let ok = Keychain.save(k)
                DispatchQueue.main.async { self?.finish(ok ? .saved : .notSaved) }
            }
        }
    }

    private func finish(_ outcome: Note) {
        checking = false
        note = outcome
        guard outcome == .saved else {
            if outcome == .notSaved { klog("api key: saving to the Keychain failed") }
            return
        }
        klog("api key saved")
        draft = ""
        editing = false
        saved = true
        onSaved?()
    }
}

/// The key field, the same in the settings and in the wizard: paste, check and save; once saved, a tick and Replace.
struct KeyField: View {
    @ObservedObject var key: KeyEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if key.editing {
                HStack(spacing: 8) {
                    SecureField(tr("Key", "מפתח"), text: $key.draft, prompt: Text(ltr("sk-…")))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .onSubmit { key.save() }
                        .disabled(key.checking)
                    Button(key.checking ? tr("Checking…", "בודק…") : tr("Check and save", "בדיקה ושמירה")) { key.save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(key.draft.isEmpty || key.checking)
                    if key.saved {
                        Button(tr("Cancel", "ביטול")) { key.cancelEditing() }.keyboardShortcut(.cancelAction)
                    }
                }
            } else {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(tr("Key saved", "מפתח שמור"))
                    Spacer()
                    Button(tr("Replace", "החלפה")) { key.startEditing() }
                }
            }
            if let n = key.note {
                Text(n.text).font(.callout).foregroundStyle(n.ok ? Color.green : Brand.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

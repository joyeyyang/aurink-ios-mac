import Foundation

/// The user's keyword list: load/save as JSON, plus the Typeless-style
/// "learn from the user's own corrections" hook.
///
/// Deliberately separate from SettingsStore so slice-f lands on its own; the
/// settings UI can bind to this store later. Same persistence pattern as
/// HistoryStore (whole-file JSON, written on every mutation).
final class KeywordStore {

    private(set) var entries: [KeywordEntry]
    private let fileURL: URL
    private(set) var persistenceError: String?

    init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([KeywordEntry].self, from: data) {
            self.entries = decoded
        } else {
            self.entries = []
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            persistenceError = nil
        } catch { persistenceError = error.localizedDescription }
    }

    @discardableResult
    func add(text: String, aliases: [String] = []) -> KeywordEntry? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard !entries.contains(where: { $0.text == trimmed }) else { return nil }
        let entry = KeywordEntry(text: trimmed, aliases: aliases)
        entries.append(entry)
        save()
        return entry
    }

    func update(_ entry: KeywordEntry) {
        guard let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var e = entry
        e.refresh()
        entries[i] = e
        save()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    /// The user just fixed dictation output: they replaced `original` with
    /// `corrected`. When `corrected` is a keyword (or one of its aliases),
    /// record `original` as a learned error for that keyword. Returns the
    /// updated entry when something was learned.
    ///
    /// This is the offline equivalent of Typeless's auto-added dictionary
    /// entries: observed ASR errors are the best alias source there is.
    @discardableResult
    func learnFromEdit(original: String, corrected: String) -> KeywordEntry? {
        let o = original.trimmingCharacters(in: .whitespaces)
        let c = corrected.trimmingCharacters(in: .whitespaces)
        guard !o.isEmpty, !c.isEmpty, o != c else { return nil }
        guard let i = entries.firstIndex(where: {
            $0.text == c || $0.aliases.contains(c)
        }) else { return nil }
        guard entries[i].text != o, !entries[i].learnedErrors.contains(o),
              !entries[i].aliases.contains(o) else { return nil }
        entries[i].learnedErrors.append(o)
        save()
        return entries[i]
    }
}

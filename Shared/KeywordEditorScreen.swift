import SwiftUI

/// Edit the keyword list, each keyword's aliases (known mis-hearings, user-editable) and
/// see what was learned from undo. Works on the shared KeywordStore the pipeline uses.
struct KeywordEditorScreen: View {
    @State private var entries: [KeywordEntry] = KeywordLayer.store.entries
    @State private var newKeyword = ""
    @Environment(\.dismiss) private var dismiss

    private func reload() { entries = KeywordLayer.store.entries }

    var body: some View {
        NavigationStack {
            List {
                Section("新增關鍵字") {
                    HStack {
                        TextField("人名、產品名", text: $newKeyword)
                        Button("加入") {
                            if KeywordLayer.store.add(text: newKeyword) != nil { newKeyword = "" }
                            reload()
                        }.disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("關鍵字") {
                    ForEach(entries) { e in
                        KeywordRow(entry: e, onChange: reload)
                    }
                    .onDelete { idx in
                        for i in idx { KeywordLayer.store.remove(entries[i].id) }
                        reload()
                    }
                }
            }
            .navigationTitle("關鍵字與別名")
            .toolbar { ToolbarItem { Button("完成") { dismiss() } } }
        }
    }
}

private struct KeywordRow: View {
    let entry: KeywordEntry
    let onChange: () -> Void
    @State private var aliasText: String

    init(entry: KeywordEntry, onChange: @escaping () -> Void) {
        self.entry = entry
        self.onChange = onChange
        _aliasText = State(initialValue: entry.aliases.joined(separator: "、"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.text).font(.headline)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { entry.isEnabled },
                    set: { v in var e = entry; e.isEnabled = v; KeywordLayer.store.update(e); onChange() }
                )).labelsHidden()
            }
            TextField("別名(常被聽錯的寫法,用、分隔)", text: $aliasText)
                .font(.footnote)
                .onSubmit {
                    var e = entry
                    e.aliases = aliasText.components(separatedBy: CharacterSet(charactersIn: "、,，\n"))
                        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    KeywordLayer.store.update(e)
                    onChange()
                }
            if !entry.learnedErrors.isEmpty {
                Text("學到的誤聽:" + entry.learnedErrors.joined(separator: "、"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

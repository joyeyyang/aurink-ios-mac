import SwiftUI

/// Edit the keyword list, each keyword's aliases (known mis-hearings, user-editable) and
/// see what was learned from undo. Works on the shared KeywordStore the pipeline uses.
///
/// Uses the same ink-on-paper idiom as the model manager and the settings screen - it is a
/// sheet of the same app, not a system form. (It used to be a stock `List` with green system
/// toggles, which read as a different product.)
struct KeywordEditorScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [KeywordEntry] = KeywordLayer.store.entries
    @State private var newKeyword = ""
    @State private var confirmDelete: KeywordEntry?

    private func reload() { entries = KeywordLayer.store.entries }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("關鍵字與別名").font(AFont.serif(22))
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(.plain)
                    .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
            }
            .padding(.top, 24).padding(.bottom, 6)
            Text("被聽錯的名字寫在這裡,校正會用發音比對。只存在這台裝置上。")
                .font(AFont.sans(11, .light)).foregroundStyle(Palette.grey).padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("新增關鍵字") {
                        HStack(spacing: 12) {
                            TextField("人名、產品名", text: $newKeyword)
                                .textFieldStyle(.plain)
                                .font(AFont.sans(13.5))
                                .foregroundStyle(Palette.ink)
                                .onSubmit(commitNew)
                            Button("加入", action: commitNew).buttonStyle(.plain)
                                .font(AFont.mono(10.5, .bold)).tracking(1.5)
                                .foregroundStyle(canAdd ? Palette.ink : Palette.ghost)
                                .disabled(!canAdd)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
                    }
                    section("關鍵字") {
                        if entries.isEmpty {
                            Text("還沒有關鍵字。加一個,之後聽錯也能一鍵還原。")
                                .font(AFont.sans(13)).foregroundStyle(Palette.grey)
                                .padding(.vertical, 14)
                        }
                        ForEach(entries) { entry in
                            KeywordRow(entry: entry, onReload: reload, onDelete: { confirmDelete = entry })
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 22)
        .background(Palette.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
        .confirmationDialog("刪除這個關鍵字?", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }
        ), titleVisibility: .visible) {
            Button("刪除", role: .destructive) {
                if let e = confirmDelete { KeywordLayer.store.remove(e.id) }
                confirmDelete = nil
                reload()
            }
            Button("取消", role: .cancel) { confirmDelete = nil }
        }
    }

    private var canAdd: Bool { !newKeyword.trimmingCharacters(in: .whitespaces).isEmpty }

    private func commitNew() {
        guard canAdd else { return }
        if KeywordLayer.store.add(text: newKeyword) != nil { newKeyword = "" }
        reload()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MonoCaption(text: title, tracking: 3.2).padding(.top, 22).padding(.bottom, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { InkRule() }
            content()
        }
    }
}

/// One keyword: canonical spelling, the switch, the alias line and what undo taught it.
private struct KeywordRow: View {
    let entry: KeywordEntry
    let onReload: () -> Void
    let onDelete: () -> Void

    @State private var aliasText: String
    @State private var enabled: Bool

    init(entry: KeywordEntry, onReload: @escaping () -> Void, onDelete: @escaping () -> Void) {
        self.entry = entry
        self.onReload = onReload
        self.onDelete = onDelete
        _aliasText = State(initialValue: entry.aliases.joined(separator: "、"))
        _enabled = State(initialValue: entry.isEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(entry.text).font(AFont.sans(13.5, .medium)).foregroundStyle(Palette.ink)
                if entry.risk == .highRisk {
                    MonoCaption(text: "易混淆", tracking: 1.5).padding(.horizontal, 4)
                        .overlay(Rectangle().stroke(Palette.hairline, lineWidth: 1))
                }
                if entry.risk == .singleCharacter {
                    MonoCaption(text: "單字", tracking: 1.5)
                }
                Spacer(minLength: 8)
                Button { onDelete() } label: {
                    Text("刪除").font(AFont.mono(10.5)).tracking(1.5).foregroundStyle(Palette.grey)
                        .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                InkSwitch(isOn: Binding(
                    get: { enabled },
                    set: { v in
                        enabled = v
                        var e = entry; e.isEnabled = v
                        KeywordLayer.store.update(e)
                        onReload()
                    }
                ))
            }
            HStack(spacing: 8) {
                MonoCaption(text: "別名", tracking: 2)
                TextField("常被聽錯的寫法,用、分隔", text: $aliasText)
                    .textFieldStyle(.plain)
                    .font(AFont.sans(12.5))
                    .foregroundStyle(Palette.ink)
                    .onSubmit(commitAliases)
                Button("儲存", action: commitAliases).buttonStyle(.plain)
                    .font(AFont.mono(10)).tracking(1.5).foregroundStyle(Palette.grey)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .overlay(Rectangle().stroke(Palette.hairline, lineWidth: 1))

            if !entry.learnedErrors.isEmpty {
                MonoCaption(text: "學到的誤聽 " + entry.learnedErrors.joined(separator: "、"), tracking: 1)
            }
        }
        .opacity(enabled ? 1 : 0.45)
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { InkRule(color: Palette.ghost) }
    }

    private func commitAliases() {
        var e = entry
        e.aliases = aliasText.components(separatedBy: CharacterSet(charactersIn: "、,，\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        KeywordLayer.store.update(e)
        aliasText = e.aliases.joined(separator: "、")
        onReload()
    }
}

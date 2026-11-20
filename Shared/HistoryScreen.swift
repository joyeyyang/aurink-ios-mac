import SwiftUI

/// 03 歷史: searchable list grouped by day, with 會議 / 待辦 tags. Backed by HistoryStore.
struct HistoryScreen: View {
    @State private var query = ""
    @State private var store = HistoryStore.shared
    @State private var confirmClear = false

    private var groups: [HistoryGroup] { store.groups(matching: query) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                    TextField("搜尋 \(store.records.count) 筆紀錄…", text: $query)
                        .font(AFont.mono(12)).textFieldStyle(.plain)
                }
                .padding(.bottom, 10)
                .overlay(alignment: .bottom) { InkRule() }
                .padding(.top, 16)

                if groups.isEmpty {
                    VStack(spacing: 14) {
                        Text("墨").font(AFont.serif(64)).foregroundStyle(Palette.ghost)
                        Text(query.isEmpty ? "還沒有紀錄。\n說第一句,它會出現在這裡。" : "找不到符合的紀錄。")
                            .font(AFont.sans(12)).tracking(1.8).multilineTextAlignment(.center)
                            .foregroundStyle(Palette.grey)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 70)
                }
                ForEach(groups) { day in
                    MonoCaption(text: day.title, tracking: 3.2).padding(.top, 22).padding(.bottom, 4)
                    ForEach(day.records) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Text(Self.timeFmt.string(from: item.date)).font(AFont.mono(10)).foregroundStyle(Palette.grey)
                                .frame(width: 44, alignment: .leading).padding(.top, 3)
                            VStack(alignment: .leading, spacing: 4) {
                                (tag(item.kind) + Text(item.text))
                                    .font(AFont.sans(13)).lineSpacing(5).foregroundStyle(Palette.ink)
                                    .textSelection(.enabled)
                                if item.failed {
                                    Text("[未完成]").font(AFont.mono(9, .bold)).foregroundStyle(Palette.grey)
                                }
                                // The raw ASR text, when it differs (polish off,
                                // or the take failed): the words are never lost.
                                if !item.raw.isEmpty, item.raw != item.text {
                                    Text(item.raw).font(AFont.mono(10)).foregroundStyle(Palette.grey)
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 13)
                        .overlay(alignment: .bottom) { InkRule(color: Palette.hairline) }
                        .contextMenu {
                            Button("複製") { Clipboard.set(item.text) }
                            if !item.raw.isEmpty, item.raw != item.text {
                                Button("複製原文") { Clipboard.set(item.raw) }
                            }
                            Button("刪除", role: .destructive) { store.delete(item.id) }
                        }
                    }
                }
                if !store.records.isEmpty {
                    Button("清除全部歷史") { confirmClear = true }
                        .buttonStyle(.plain).font(AFont.mono(9)).tracking(2).foregroundStyle(Palette.grey)
                        .padding(.top, 28)
                }
            }
            .padding(.bottom, 24)
        }
        .confirmationDialog("清除全部歷史?無法復原。", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { store.clear() }
            Button("取消", role: .cancel) {}
        }
    }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()

    private func tag(_ kind: HistoryRecord.Kind) -> Text {
        switch kind {
        case .plain: return Text("")
        case .meeting: return Text("[會議] ").font(AFont.mono(9, .bold))
        case .todo: return Text("[待辦] ").font(AFont.mono(9, .bold))
        }
    }
}

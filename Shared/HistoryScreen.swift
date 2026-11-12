import SwiftUI

/// 03 歷史: searchable list grouped by day, with 會議 / 待辦 tags.
struct HistoryScreen: View {
    @State private var query = ""
    @State private var showEmpty = false

    private var days: [HistoryDay] {
        if showEmpty { return [] }
        guard !query.isEmpty else { return Sample.history }
        return Sample.history.compactMap { day in
            let hit = day.items.filter { $0.text.localizedCaseInsensitiveContains(query) }
            return hit.isEmpty ? nil : HistoryDay(title: day.title, items: hit)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                    TextField("搜尋 \(showEmpty ? 0 : 986) 筆紀錄…", text: $query)
                        .font(AFont.mono(12)).textFieldStyle(.plain)
                }
                .padding(.bottom, 10)
                .overlay(alignment: .bottom) { InkRule() }
                .padding(.top, 16)

                if days.isEmpty {
                    VStack(spacing: 14) {
                        Text("墨").font(AFont.serif(64)).foregroundStyle(Palette.ghost)
                        Text(query.isEmpty ? "還沒有紀錄。\n按下 ⌥ Space,說第一句。" : "找不到符合的紀錄。")
                            .font(AFont.sans(12)).tracking(1.8).multilineTextAlignment(.center)
                            .foregroundStyle(Palette.grey)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 70)
                }
                ForEach(days) { day in
                    MonoCaption(text: day.title, tracking: 3.2).padding(.top, 22).padding(.bottom, 4)
                    ForEach(day.items) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Text(item.time).font(AFont.mono(10)).foregroundStyle(Palette.grey)
                                .frame(width: 44, alignment: .leading).padding(.top, 3)
                            (tag(item.kind) + Text(item.text))
                                .font(AFont.sans(13)).lineSpacing(5).foregroundStyle(Palette.ink)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 13)
                        .overlay(alignment: .bottom) { InkRule(color: Palette.hairline) }
                    }
                }
                Button(showEmpty ? "顯示範例資料" : "預覽空狀態") { showEmpty.toggle() }
                    .buttonStyle(.plain).font(AFont.mono(9)).tracking(2).foregroundStyle(Palette.grey)
                    .padding(.top, 28)
            }
            .padding(.bottom, 24)
        }
    }

    private func tag(_ kind: HistoryItem.Kind) -> Text {
        switch kind {
        case .plain: return Text("")
        case .meeting: return Text("[會議] ").font(AFont.mono(9, .bold))
        case .todo: return Text("[待辦] ").font(AFont.mono(9, .bold))
        }
    }
}

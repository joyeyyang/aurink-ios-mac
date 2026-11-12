import SwiftUI

/// 02 潤飾結果: raw text above, polished text below, three actions.
struct ResultScreen: View {
    var onAction: (Int) -> Void = { _ in }
    @State private var english = false

    private var raw: String { english ? "ok so um the deploy is blocked because the the migration script keeps timing out on staging." : Sample.rawZh }
    private var polished: String { english ? "The deploy is blocked: the migration script keeps timing out on staging." : Sample.polishedZh }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tag("原文", right: english ? "ASR · 00:11" : "ASR · 00:42").padding(.top, 14)
            Text(raw).font(AFont.sans(13, .light)).lineSpacing(7).foregroundStyle(Palette.grey).padding(.top, 10)
            tag("潤飾", right: "LOCAL 9B").padding(.top, 24)
            (Text(polished) + Text("▏"))
                .font(english ? AFont.serif(19, .semibold) : AFont.serif(19, .semibold))
                .lineSpacing(9).foregroundStyle(Palette.ink).padding(.top, 10)
            HStack(spacing: 16) {
                if english { stat("FILLERS", "3"); stat("用時", "0.6s") }
                else { stat("刪減贅字", "6"); stat("斷句", "2"); stat("用時", "0.9s") }
            }
            .padding(.top, 12)
            Spacer(minLength: 16)
            HStack { Spacer(); InkSegmented(options: ["繁中", "EN"], selection: Binding(get: { english ? 1 : 0 }, set: { english = $0 == 1 })) }
                .padding(.bottom, 12)
            InkButtonRow(titles: english ? ["Paste ⌘V", "Copy", "Retry"] : ["貼上 ⌘V", "複製", "重錄"], action: onAction)
        }
    }

    private func tag(_ label: String, right: String) -> some View {
        HStack(spacing: 10) {
            MonoCaption(text: label, tracking: 3)
            Rectangle().fill(Palette.ink).frame(height: 1)
            MonoCaption(text: right, tracking: 1)
        }
    }

    private func stat(_ k: String, _ v: String) -> some View {
        HStack(spacing: 4) {
            Text(k).font(AFont.mono(9.5)).foregroundStyle(Palette.grey)
            Text(v).font(AFont.mono(9.5, .bold)).foregroundStyle(Palette.ink)
        }
    }
}

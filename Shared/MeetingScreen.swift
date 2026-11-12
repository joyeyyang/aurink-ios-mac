import SwiftUI

/// 05 會議模式: live speakers, the current speaker set in serif.
struct MeetingScreen: View {
    @State private var running = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 9) {
                    if running { PulseDot() }
                    Text(running ? "會議記錄中" : "已暫停").font(AFont.sans(12, .medium)).tracking(3)
                }
                Spacer()
                Text("42:18").font(AFont.mono(11))
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
            .padding(.top, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Sample.meeting) { line in
                        HStack(alignment: .top, spacing: 12) {
                            Text(line.initial).font(AFont.serif(13))
                                .frame(width: 30, height: 30)
                                .foregroundStyle(line.speaking ? Color.white : Palette.ink)
                                .background(Circle().fill(line.speaking ? Palette.ink : Color.clear))
                                .overlay(Circle().stroke(Palette.ink, lineWidth: 1.5))
                            VStack(alignment: .leading, spacing: 5) {
                                MonoCaption(text: "\(line.name) · \(line.time)", tracking: 2.2)
                                Text(line.text)
                                    .font(line.speaking ? AFont.serif(15.5, .semibold) : AFont.sans(13.5))
                                    .lineSpacing(6).foregroundStyle(Palette.ink)
                            }
                        }
                    }
                }
                .padding(.vertical, 22)
            }
            InkRule()
            HStack {
                MonoCaption(text: "說話者 3 位 · 自動分段", tracking: 1.5)
                Spacer()
                Button(running ? "結束並整理" : "繼續") { running.toggle() }
                    .buttonStyle(.plain).font(AFont.mono(9)).tracking(1.5).foregroundStyle(Palette.ink)
            }
            .padding(.top, 12)
        }
    }
}

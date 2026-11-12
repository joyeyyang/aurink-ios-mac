import SwiftUI

/// 01 錄音: the huge 聽 glyph, the clock, the waveform. Sizes itself from the space it is given.
struct RecordingScreen: View {
    var model: RecorderModel
    var hint: String
    var showsInkBand = true
    var onStop: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            let glyph = max(72, min(150, min(geo.size.width * 0.38, geo.size.height * 0.26)))
            VStack(spacing: 0) {
                Spacer(minLength: 8)
                Text("聽")
                    .font(AFont.serif(glyph))
                    .foregroundStyle(model.isRecording ? Palette.ink : Palette.ghost)
                    .animation(.easeInOut(duration: 0.8), value: model.isRecording)
                    .accessibilityHidden(true)
                let c = formatClock(model.elapsed)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(c.main).font(AFont.mono(min(34, geo.size.width * 0.09)))
                    if model.isRecording { Text(c.tenth).font(AFont.mono(16)).foregroundStyle(Palette.grey) }
                }
                .foregroundStyle(model.isRecording ? Palette.ink : Palette.grey)
                .padding(.top, 14)
                HStack(spacing: 8) {
                    if model.isRecording { PulseDot() }
                    Text(model.isRecording ? "錄音中" : "待 命").font(AFont.sans(12)).tracking(5)
                }
                .foregroundStyle(model.isRecording ? Palette.ink : Palette.grey)
                .padding(.top, 10)
                WaveBars(active: model.isRecording, height: 44).padding(.top, 22)
                Button(action: { if model.isRecording { model.stop(); onStop() } else { model.start() } }) {
                    HStack(spacing: 6) {
                        KeyCap(label: "⌥"); KeyCap(label: "Space")
                        Text(model.isRecording ? "停止並潤飾" : "開始說話")
                            .font(AFont.mono(10)).tracking(1.2).foregroundStyle(Palette.grey)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 24)
                .opacity(hint.isEmpty ? 0 : 1)
                Spacer(minLength: 8)
                if showsInkBand {
                    InkRule()
                    InkWave(height: 56).padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

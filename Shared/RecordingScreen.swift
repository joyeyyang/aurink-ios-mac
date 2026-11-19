import SwiftUI

/// 01 錄音: the huge 聽 glyph, the clock, the waveform. Sizes itself from the space it is given.
struct RecordingScreen: View {
    var model: RecorderModel
    var hint: String
    var showsInkBand = true
    var onStop: () -> Void = {}

    private var isFailed: Bool {
        if case .failed = model.phase { return true }
        return false
    }

    /// Isolated so the 10 Hz `elapsed` updates do not invalidate the rest of the
    /// screen. `@Observable` tracks reads per view, so this is the whole fix.
    private struct RecordingClock: View {
        var model: RecorderModel
        var size: CGFloat

        var body: some View {
            let c = formatClock(model.elapsed)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(c.main).font(AFont.mono(size))
                if model.isRecording { Text(c.tenth).font(AFont.mono(16)).foregroundStyle(Palette.grey) }
            }
            .foregroundStyle(model.isRecording ? Palette.ink : Palette.grey)
        }
    }

    private var statusText: String {
        if model.isRecording { return "錄音中" }
        if isFailed { return "無法錄音" }
        return "待 命"
    }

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
                // The clock is the only thing that changes 10 times a second, and
                // it lives in its own view so those updates redraw one text run
                // instead of the whole screen (glyph, wave canvas, key caps).
                RecordingClock(model: model, size: min(34, geo.size.width * 0.09))
                    .padding(.top, 14)
                HStack(spacing: 8) {
                    if model.isRecording { PulseDot() }
                    Text(statusText).font(AFont.sans(12)).tracking(5)
                }
                .foregroundStyle(model.isRecording || isFailed ? Palette.ink : Palette.grey)
                .padding(.top, 10)
                // Live transcript preview (partial decodes, about once a
                // second). Preview only: the text that gets inserted always
                // comes from the full decode after stop.
                if model.isRecording, !model.partialText.isEmpty {
                    Text(model.partialText)
                        .font(AFont.sans(12)).lineSpacing(4)
                        .lineLimit(3).truncationMode(.tail)
                        .foregroundStyle(Palette.grey)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10).padding(.horizontal, 6)
                }
                // A denied microphone used to be invisible here: the screen just
                // stayed on 待命 and the tap looked ignored.
                if case .failed(let message) = model.phase {
                    Text(message)
                        .font(AFont.sans(11.5)).lineSpacing(5)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Palette.ink)
                        .padding(.top, 8).padding(.horizontal, 12)
                }
                WaveBars(active: model.isRecording, level: model.level, height: 44).padding(.top, 22)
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

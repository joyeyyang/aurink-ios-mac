import SwiftUI

struct Wordmark: View {
    var size: CGFloat = 19
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Aurink").font(AFont.serif(size)).tracking(-0.2)
            Text("聽筆").font(AFont.serif(size * 0.68)).tracking(size * 0.35 * 0.68).foregroundStyle(Palette.grey)
        }
        .foregroundStyle(Palette.ink)
    }
}

struct MonoCaption: View {
    var text: String
    var size: CGFloat = 9
    var color: Color = Palette.grey
    var tracking: CGFloat = 2.5
    var body: some View {
        Text(text).font(AFont.mono(size)).tracking(tracking).foregroundStyle(color)
    }
}

struct InkRule: View {
    var color: Color = Palette.ink
    var body: some View { Rectangle().fill(color).frame(height: 1) }
}

/// Animated ink-bleed strokes shown while recording. Each bar is drawn like a
/// brush stroke wicking into paper: a sharp gradient core, a soft body, and a
/// wide translucent halo that breathes a beat behind the core, so the band
/// reads as ink spreading rather than as level meters.
struct WaveBars: View {
    var active: Bool
    var height: CGFloat = 44
    private static let base: [Double] = [12, 22, 34, 26, 40, 30, 18, 28, 38, 22, 14, 26, 20]

    var body: some View {
        TimelineView(.animation(paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let n = Self.base.count
                let spacing: CGFloat = 9
                let x0 = (size.width - CGFloat(n - 1) * spacing) / 2
                for i in 0..<n {
                    let k = active ? 0.35 + 0.65 * abs(sin(t * 3.0 + Double(i) * 0.6)) : 0.35
                    let h = max(3, CGFloat(Self.base[i] * k) * height / 44)
                    // Hand-painted irregularity: a fixed per-stroke width factor,
                    // plus a slow sideways drift so edges wobble like wet ink.
                    let drift: CGFloat = active ? CGFloat(sin(t * 0.9 + Double(i) * 2.3)) * 0.9 : 0
                    let x = x0 + CGFloat(i) * spacing + drift
                    let y = (size.height - h) / 2
                    let wob = CGFloat(1 + 0.12 * sin(Double(i) * 5.1))
                    if active {
                        // The halo breathes slightly out of phase with the core,
                        // like ink still spreading after the stroke lands.
                        let bleed = 0.5 + 0.5 * sin(t * 2.1 + Double(i) * 0.6 - 0.9)
                        let haloW = CGFloat(6.5 + 2.5 * bleed)
                        let haloH = h * CGFloat(1.05 + 0.10 * bleed)
                        let haloRect = CGRect(x: x - haloW / 2, y: (size.height - haloH) / 2, width: haloW, height: haloH)
                        ctx.fill(Path(ellipseIn: haloRect), with: .color(Palette.ink.opacity(0.05 + 0.07 * bleed)))
                        let bodyRect = CGRect(x: x - 1.3 * wob, y: y, width: 2.6 * wob, height: h)
                        ctx.fill(Path(roundedRect: bodyRect, cornerRadius: 1.3), with: .color(Palette.ink.opacity(0.38)))
                    }
                    let coreColor = active ? Palette.ink : Palette.grey
                    let coreRect = CGRect(x: x - 1.1, y: y, width: 2.2, height: h)
                    // Gradient tips feather the stroke ends instead of a hard cut.
                    ctx.fill(Path(roundedRect: coreRect, cornerRadius: 1.1), with: .linearGradient(
                        Gradient(colors: [coreColor.opacity(0), coreColor, coreColor, coreColor.opacity(0)]),
                        startPoint: CGPoint(x: x, y: y),
                        endPoint: CGPoint(x: x, y: y + h)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Static grayscale waveform band, drawn procedurally (replaces the generated image of the preview).
struct InkWave: View {
    var height: CGFloat = 56

    /// The pseudo-random envelope, computed once for the widest band we ever
    /// draw. This used to be regenerated inside the `Canvas` closure, so every
    /// re-evaluation of the view (10 times a second, on the recording screen)
    /// re-ran the generator for ~100 bars.
    private static let shape: [CGFloat] = {
        var out: [CGFloat] = []
        out.reserveCapacity(maxBars)
        var seed: UInt64 = 7
        for i in 0..<maxBars {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let r = Double((seed >> 33) % 1000) / 1000
            out.append(CGFloat(r))
        }
        return out
    }()

    private static let maxBars = 512

    var body: some View {
        Canvas { ctx, size in
            let n = max(1, min(Self.maxBars, Int(size.width / 4)))
            for i in 0..<n {
                let envelope = 0.25 + 0.75 * abs(sin(Double(i) / Double(n) * .pi * 3.0))
                let h = max(2, Self.shape[i] * CGFloat(envelope) * size.height)
                let rect = CGRect(x: CGFloat(i) * 4 + 1, y: (size.height - h) / 2, width: 2, height: h)
                ctx.fill(Path(rect), with: .color(Palette.ink))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct InkSegmented: View {
    var options: [String]
    @Binding var selection: Int
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                Button { selection = i } label: {
                    Text(options[i])
                        .font(AFont.sans(11, .medium)).tracking(1)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .foregroundStyle(selection == i ? Color.white : Palette.ink)
                        .background(selection == i ? Palette.ink : Color.clear)
                }
                .buttonStyle(.plain)
            }
        }
        .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
        .fixedSize()
    }
}

struct InkSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.16)) { isOn.toggle() } } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().stroke(Palette.ink, lineWidth: 1.5).frame(width: 36, height: 21)
                Circle().fill(Palette.ink).frame(width: 12, height: 12).padding(.horizontal, 5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "開" : "關")
    }
}

struct InkButtonRow: View {
    var titles: [String]
    var primaryIndex: Int = 0
    var action: (Int) -> Void = { _ in }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                Button { action(i) } label: {
                    Text(titles[i])
                        .font(AFont.sans(12.5)).tracking(2.5)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .foregroundStyle(i == primaryIndex ? Color.white : Palette.ink)
                        .background(i == primaryIndex ? Palette.ink : Color.white)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < titles.count - 1 { Rectangle().fill(Palette.ink).frame(width: 1) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
    }
}

struct KeyCap: View {
    var label: String
    var body: some View {
        Text(label).font(AFont.mono(10))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
            .foregroundStyle(Palette.ink)
    }
}

struct PulseDot: View {
    @State private var on = false
    var body: some View {
        Circle().fill(Palette.ink).frame(width: 7, height: 7)
            .scaleEffect(on ? 0.55 : 1).opacity(on ? 0.35 : 1)
            .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

func formatClock(_ t: TimeInterval) -> (main: String, tenth: String) {
    let total = Int(t)
    return (String(format: "%02d:%02d", total / 60, total % 60), String(format: ".%d", Int((t - Double(total)) * 10)))
}

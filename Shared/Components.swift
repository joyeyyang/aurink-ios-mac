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

/// Ink-wash mountain band shown while recording: one continuous ink mass drawn
/// like 水墨 — four silhouette layers (wide pale wash, mid body, dark core,
/// near-black inner core), each a noise-displaced polygon filled under a blur,
/// so edges bleed like wet ink and the ridge stays jagged. Per-slice tone
/// variation keeps the inside from reading as flat black, and two ragged
/// dry-brush strands run along the baseline. Peaks breathe while recording;
/// the idle state is a quiet low band. All noise is static, so only the
/// breathing animates, never the raggedness.
struct WaveBars: View {
    var active: Bool
    var height: CGFloat = 44

    /// Mountain bumps along the band: center, width and height as fractions,
    /// plus each bump's breathing speed and phase.
    private static let bumps: [(c: Double, w: Double, h: Double, sp: Double, ph: Double)] = [
        (0.10, 0.075, 0.42, 2.1, 0.0), (0.24, 0.055, 0.95, 2.9, 1.3),
        (0.40, 0.090, 0.60, 2.4, 2.6), (0.55, 0.040, 0.22, 3.3, 0.7),
        (0.68, 0.060, 0.88, 2.6, 4.0), (0.82, 0.050, 0.55, 3.0, 5.2),
        (0.93, 0.060, 0.30, 2.2, 3.3)
    ]

    /// Stable pseudo-random in 0...1 from an integer lattice point.
    private static func jitter(_ i: Int, _ k: Int) -> Double {
        var s = UInt64(truncatingIfNeeded: (i &* 374761393 &+ k &* 668265263 &+ 1013904223) as Int)
        s = s &* 1103515245 &+ 12345
        return Double((s >> 13) % 1000) / 1000
    }

    /// Smooth value noise over x in 0...1 with the given knot count.
    private static func vnoise(_ x: Double, _ knots: Int, _ k: Int) -> Double {
        let fx = x * Double(knots)
        let i = Int(fx)
        var f = fx - Double(i)
        f = f * f * (3 - 2 * f)
        return jitter(i, k) * (1 - f) + jitter(i + 1, k) * f
    }

    /// Continuous jagged ridge multiplier, independent per layer.
    private static func ridge(_ x: Double, _ k: Int) -> Double {
        let n = 0.62 * vnoise(x, 26, k) + 0.28 * vnoise(x, 80, k + 40) + 0.10 * vnoise(x, 200, k + 80)
        return 0.35 + 1.05 * n
    }

    private static func envelope(_ x: Double, _ t: Double, _ active: Bool) -> Double {
        var v = 0.0
        for b in bumps {
            let amp = active ? b.h * (0.45 + 0.55 * (0.5 + 0.5 * sin(t * b.sp + b.ph))) : b.h * 0.18
            let d = (x - b.c) / b.w
            // Skewed profile: sharp rise, long tail.
            v = max(v, amp * exp(-d * d * (d < 0 ? 1.2 : 2.0)))
        }
        return v
    }

    /// The slice [x0, x1] of one silhouette layer as a closed path: jagged top
    /// ridge, mirrored bottom hanging slightly lower, like the reference. Each
    /// slice draws only its own x-range so per-slice tones never overlap; the
    /// blur filter bleeds the boundaries together.
    private static func silhouette(_ t: Double, _ scale: Double, _ k: Int, _ size: CGSize, _ active: Bool,
                                   _ x0: Double, _ x1: Double) -> Path {
        var top: [CGPoint] = []
        var bot: [CGPoint] = []
        let n = 14
        for i in 0...n {
            let x = x0 + (x1 - x0) * Double(i) / Double(n)
            let hh = CGFloat(envelope(x, t, active) * Double(size.height) * 0.44 * scale * ridge(x, k))
            let px = CGFloat(x) * size.width
            top.append(CGPoint(x: px, y: size.height / 2 - hh))
            bot.append(CGPoint(x: px, y: size.height / 2 + hh * 1.18))
        }
        var p = Path()
        p.move(to: top[0])
        for pt in top.dropFirst() { p.addLine(to: pt) }
        for pt in bot.reversed() { p.addLine(to: pt) }
        p.closeSubpath()
        return p
    }

    var body: some View {
        TimelineView(.animation(paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let tone = active ? Palette.ink : Palette.grey
                let dim = active ? 1.0 : 0.55
                // (scale, alpha, blur radius): outer wash to inner core.
                let layers: [(Double, Double, CGFloat)] = [
                    (1.5, 0.18, 4.5), (1.15, 0.33, 2.2), (0.85, 0.60, 1.1), (0.62, 0.95, 0.5)
                ]
                for (k, (scale, alpha, blur)) in layers.enumerated() {
                    // Per-slice tone variation so the mass is not flat black.
                    let slices = 12
                    for s in 0..<slices {
                        let x0 = Double(s) / Double(slices)
                        let x1 = Double(s + 1) / Double(slices)
                        let xm = (x0 + x1) / 2
                        let toneK = 0.55 + 0.57 * vnoise(xm, 14, k + 200) * (0.65 + 0.45 * envelope(xm, t, active))
                        var lctx = ctx
                        lctx.addFilter(.blur(radius: blur))
                        lctx.fill(silhouette(t, scale, k, size, active, x0, x1),
                                  with: .color(tone.opacity(alpha * toneK * dim)))
                    }
                }
                // Two dry-brush strands along the baseline, with bristle gaps.
                for (alpha, yOff, key) in [(0.9, 0.0, 11), (0.42, 1.6, 12)] {
                    var strand = Path()
                    var pen = false
                    let n = 200
                    for i in 0...n {
                        let x = Double(i) / Double(n)
                        let env = Self.envelope(x, t, active)
                        let presence = 0.25 + 0.75 * min(env * 3, 1)
                        if Self.jitter(i, key) < 0.14 { pen = false; continue }
                        let y = size.height / 2 + CGFloat((Self.vnoise(x, 60, 3 + key) - 0.5) * 5 * presence + yOff)
                        let pt = CGPoint(x: CGFloat(x) * size.width, y: y)
                        if pen { strand.addLine(to: pt) } else { strand.move(to: pt) }
                        pen = true
                    }
                    ctx.stroke(strand, with: .color(tone.opacity(alpha * dim)), lineWidth: 1)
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

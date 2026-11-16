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

/// Ink-wash waveform shown while recording: a scrolling 水墨 mountain band drawn
/// procedurally every frame — no bitmap assets. The live mic level writes into a
/// world-space amplitude trail that scrolls left→right; each column becomes an
/// ink mass with a near-black core, mid wash and pale bleed, domain-warped edges,
/// dry-brush streaks and a wiry baseline. Idle decays to a quiet thin line.
/// Rendered on CPU into a grayscale bitmap at point resolution (soft ink hides
/// the upscale), cheap enough for 60fps. Pure CoreGraphics, keyboard-safe.
struct WaveBars: View {
    var active: Bool
    var level: Float = 0
    var height: CGFloat = 44

    @State private var renderer = InkWashRenderer()

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { tl in
                if let img = renderer.frame(now: tl.date.timeIntervalSinceReferenceDate,
                                            width: max(8, Int(geo.size.width.rounded())),
                                            height: max(8, Int(geo.size.height.rounded())),
                                            active: active, level: level) {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Per-frame renderer behind `WaveBars`: holds the scrolling amplitude trail and
/// paints one grayscale CGImage per frame with layered ink-wash threshold bands.
final class InkWashRenderer {
    private static let ampCap = 8192  // power of two
    private var amps = [Float](repeating: 0, count: InkWashRenderer.ampCap)
    private var head = 0              // world column of the newest sample
    private var scrollFrac: Double = 0
    private var lastT: Double?
    private var lastLevel: Float = 0

    private let scrollActive: Double = 95   // columns/second while recording
    private let scrollIdle: Double = 25     // residual drain when stopped

    /// (low threshold, high threshold, alpha, extent multiplier, gradient
    /// multiplier, jaggedness) for wash / mid / core bands — tuned against the
    /// user's reference painting.
    private let bands: [(t0: Double, t1: Double, a: Double, ext: Double, grad: Double, jagg: Double)] = [
        (0.06, 0.50, 0.50, 1.55, 1.6, 0.6),
        (0.30, 0.80, 0.75, 1.05, 1.1, 0.7),
        (0.34, 0.68, 1.00, 0.62, 0.58, 1.2),
    ]

    @inline(__always) private func hash01(_ ix: Int, _ iy: Int, _ seed: UInt64) -> Double {
        var h = UInt64(truncatingIfNeeded: ix) &* 0x9E3779B97F4A7C15
        h &+= UInt64(truncatingIfNeeded: iy) &* 0xC2B2AE3D27D4EB4F
        h &+= seed
        h ^= h >> 29; h &*= 0xBF58476D1CE4E5B9; h ^= h >> 32
        return Double(h >> 40) * (1.0 / 16777216.0)
    }

    @inline(__always) private func vnoise(x: Double, y: Double, fx: Double, fy: Double,
                                          octaves: Int, seed: UInt64) -> Double {
        var sum = 0.0, amp = 1.0, norm = 0.0, cx = fx, cy = fy
        for o in 0..<octaves {
            let gx = x * cx, gy = y * cy
            let x0 = Int(floor(gx)), y0 = Int(floor(gy))
            var tx = gx - Double(x0), ty = gy - Double(y0)
            tx = tx * tx * (3 - 2 * tx); ty = ty * ty * (3 - 2 * ty)
            let s = seed &+ UInt64(o) &* 131
            let v00 = hash01(x0, y0, s), v10 = hash01(x0 + 1, y0, s)
            let v01 = hash01(x0, y0 + 1, s), v11 = hash01(x0 + 1, y0 + 1, s)
            sum += (v00 * (1 - tx) * (1 - ty) + v10 * tx * (1 - ty)
                    + v01 * (1 - tx) * ty + v11 * tx * ty) * amp
            norm += amp; amp *= 0.55
            cx *= 2; cy *= 2
        }
        return sum / norm
    }

    @inline(__always) private func fbm1(_ x: Double, cell: Double, oct: Int, seed: UInt64) -> Double {
        vnoise(x: x / cell, y: 0.31, fx: 1, fy: 1, octaves: oct, seed: seed)
    }

    @inline(__always) private func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    func frame(now: Double, width: Int, height: Int, active: Bool, level: Float) -> CGImage? {
        let dt = min(0.1, max(0, lastT.map { now - $0 } ?? 1.0 / 60.0))
        lastT = now
        scrollFrac += dt * (active ? scrollActive : scrollIdle)
        let target = active ? max(0, min(1, level)) : 0
        var steps = 0
        while scrollFrac >= 1 && steps < 64 {
            scrollFrac -= 1; steps += 1
            let k: Float = target > lastLevel ? 0.45 : 0.90  // fast attack, slow release
            lastLevel = lastLevel * k + target * (1 - k)
            head += 1
            amps[head & (InkWashRenderer.ampCap - 1)] = lastLevel
        }
        if steps == 64 { scrollFrac = 0 }

        let H = Double(height), mid = H * 0.5
        var mass = [Double](repeating: 0, count: width)
        for x in 0..<width {
            let p0 = (head - x) & (InkWashRenderer.ampCap - 1)
            let p1 = (head - x - 1) & (InkWashRenderer.ampCap - 1)
            mass[x] = Double(amps[p0]) * (1 - scrollFrac) + Double(amps[p1]) * scrollFrac
        }
        var ms = mass
        if width > 4 {
            for x in 2..<(width - 2) {
                ms[x] = (mass[x - 2] + mass[x - 1] * 2 + mass[x] * 3 + mass[x + 1] * 2 + mass[x + 2]) / 9
            }
        }

        // Per-column silhouette + per-band extents and gradients.
        var top = [Double](repeating: 0, count: width)
        var bot = [Double](repeating: 0, count: width)
        var str = [Double](repeating: 0, count: width)
        var massN = [Double](repeating: 0, count: width)
        var extUp = [[Double]](repeating: [Double](repeating: 0, count: width), count: 3)
        var extDn = extUp, gradUp = extUp, gradDn = extUp
        var wobX = [Double](repeating: 0, count: width)
        var wobY = [Double](repeating: 0, count: width)
        let warpF = 1.0 / (110.0 * H / 640.0)
        for x in 0..<width {
            let wx = Double(head - x)
            let m = ms[x]
            let e = pow(m, 0.9)
            top[x] = e * H * 0.42 * (0.55 + 0.5 * fbm1(wx, cell: 70, oct: 3, seed: 41))
            bot[x] = e * H * 0.30 * (0.45 + 0.45 * fbm1(wx, cell: 52, oct: 3, seed: 42))
            let s = min(1.45, max(0, (m - 0.03) / 0.8)) + 0.04
            str[x] = s
            massN[x] = min(m / 0.9, 1.2)
            let gcol = 1.9 - 1.25 * min(s, 1)
            for (bi, b) in bands.enumerated() {
                let jag = 1 + (fbm1(wx, cell: 13, oct: 2, seed: 30 &+ UInt64(bi)) - 0.5) * 0.6 * b.jagg
                extUp[bi][x] = max(1.5, top[x] * b.ext * jag)
                extDn[bi][x] = max(1.5, bot[x] * b.ext * 0.8 * jag)
                gradUp[bi][x] = b.grad * gcol
                gradDn[bi][x] = b.grad * gcol * 0.7
            }
            wobX[x] = (vnoise(x: wx, y: mid, fx: warpF, fy: warpF, octaves: 3, seed: 61) - 0.5) * 2 * 28 * H / 640
            wobY[x] = (vnoise(x: wx, y: mid, fx: warpF, fy: warpF, octaves: 3, seed: 62) - 0.5) * 2 * 20 * H / 640
        }

        let cloudF = 1.0 / (90.0 * H / 640.0)
        let fineF = 1.0 / (22.0 * H / 640.0)
        let streakFX = 1.0 / max(1.5, 7.0 * H / 640.0)
        let streakFY = 1.0 / max(6.0, 60.0 * H / 640.0)
        let coreProx = 16.0 * H / 640.0
        let lineW = max(0.8, 2.2 * H / 640.0)
        let wobAmp = 2 * (5.0 * H / 640.0 + 1)
        var px = [UInt8](repeating: 255, count: width * height)

        for y in 0..<height {
            let dy = Double(y) - mid
            let ady = abs(dy)
            let up = dy < 0
            let row = y * width
            for x in 0..<width {
                let wx = Double(head - x)
                var A = 0.0
                let s = str[x]
                let calm = 1.25 - 0.85 * min(s, 1)
                let cl = vnoise(x: wx + wobX[x], y: Double(y) + wobY[x],
                                fx: cloudF, fy: cloudF, octaves: 3, seed: 12) - 0.5
                let fn = vnoise(x: wx, y: Double(y), fx: fineF, fy: fineF, octaves: 2, seed: 13) - 0.5
                for bi in 0..<3 {
                    let b = bands[bi]
                    let ext = up ? extUp[bi][x] : extDn[bi][x]
                    let v = ady / ext
                    if v >= 1 { continue }
                    var Tb = pow(1 - v, up ? gradUp[bi][x] : gradDn[bi][x]) * s
                    Tb += 0.55 * max(0, 1 - ady / (0.38 * ext + coreProx)) * massN[x]
                    Tb = Tb * (1 + cl * 0.52 * 2.4 * calm) + fn * 0.20 * (Tb + 0.06) * calm
                    A = 1 - (1 - A) * (1 - smoothstep(b.t0, b.t1, Tb) * b.a)
                }
                A = 1 - (1 - A) * (1 - smoothstep(0.60, 0.80, A) * 0.80)
                let stk = vnoise(x: wx, y: Double(y), fx: streakFX, fy: streakFY, octaves: 2, seed: 14)
                let inside = smoothstep(0.45, 0.75, A)
                let gmask = (1 - smoothstep(0.07, 0.17, stk)) * 0.40
                A = A * (0.97 + 0.05 * stk) * (1 - gmask * inside)
                let wob = (fbm1(wx, cell: 30 * H / 640 + 8, oct: 2, seed: 15) - 0.5) * wobAmp
                if fbm1(wx, cell: 8, oct: 1, seed: 16) > 0.30 {
                    let ld = abs(dy - wob)
                    if ld < lineW {
                        let al = (1 - ld / lineW) * 0.9 * (0.35 + 0.65 * min(ms[x] / 0.35, 1))
                        A = 1 - (1 - A) * (1 - al)
                    }
                }
                A = min(0.97, max(0, A))
                px[row + x] = UInt8(255.0 - A * (255.0 - 24.0))
            }
        }

        let data = Data(px) as CFData
        guard let provider = CGDataProvider(data: data),
              let img = CGImage(width: width, height: height,
                                bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                provider: provider, decode: nil,
                                shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return img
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

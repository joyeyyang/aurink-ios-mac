import AppKit
import SwiftUI

/// The dictation HUD: a small ink-on-paper panel that floats over whatever app
/// the user is actually typing into, for as long as a take is running.
///
/// Why a panel and not the window: the Mac flow is 零跳轉 - you press ⌥Space in
/// Slack, talk, and the text lands at the cursor. Bringing the Aurink window
/// forward would defeat that, so this panel is:
///   • non-activating (`canBecomeKey` is false), so the frontmost app keeps
///     focus and the Cmd+V that `MacPaster` synthesises still goes where the
///     cursor was;
///   • at `.statusBar` level and present on every Space, so it is visible
///     without being in the way;
///   • borderless and draggable, so it can be moved off a busy area.
///
/// It shows the live partial text when the engine has any (whisper's tail, or
/// the demo engine), the running clock, a level meter, and how to stop.
@MainActor
final class MacFloatingPanel {
    static let shared = MacFloatingPanel()

    /// Panel size. Wide enough for one comfortable line of live text.
    private static let size = NSSize(width: 420, height: 116)

    private var panel: FloatingPanel?
    private var recorder: RecorderModel?
    /// True while the placement for the current appearance was chosen. Dragging
    /// the panel must not be undone by the next phase change.
    private var placed = false

    /// Call once, at the app root. Starts tracking the recorder's phase.
    func activate(recorder: RecorderModel) {
        self.recorder = recorder
        observePhase()
    }

    /// Re-registers on every change: `withObservationTracking` fires once.
    private func observePhase() {
        guard let recorder else { return }
        withObservationTracking {
            _ = recorder.phase
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncVisibility()
                self?.observePhase()
            }
        }
        syncVisibility()
    }

    private func syncVisibility() {
        guard let recorder else { return }
        switch recorder.phase {
        case .preparing, .recording, .transcribing:
            show()
        case .idle, .failed:
            hide()
        }
    }

    private func show() {
        guard let recorder else { return }
        let panel = self.panel ?? makePanel(recorder)
        self.panel = panel
        if !placed {
            place(panel)
            placed = true
        }
        panel.orderFrontRegardless()
    }

    private func hide() {
        placed = false
        panel?.orderOut(nil)
    }

    private func makePanel(_ recorder: RecorderModel) -> FloatingPanel {
        let panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .utilityWindow
        panel.contentView = NSHostingView(
            rootView: MacFloatingPanelView(model: recorder).frame(width: Self.size.width, height: Self.size.height)
        )
        return panel
    }

    /// Bottom centre of the screen the pointer is on - where a HUD is out of the
    /// way of the text being typed.
    private func place(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let x = frame.midX - Self.size.width / 2
        let y = frame.minY + 96
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

/// Borderless panel that must never take focus away from the app being dictated into.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel's contents, in the same ink-on-paper language as the rest of the app.
struct MacFloatingPanelView: View {
    var model: RecorderModel

    private var isTranscribing: Bool { model.phase == .transcribing }

    private var statusText: String {
        switch model.phase {
        case .preparing: return "準備中"
        case .recording: return "錄音中"
        case .transcribing: return "潤飾中"
        case .failed(let message): return message
        case .idle: return "待 命"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                PulseDot()
                    .opacity(model.isRecording ? 1 : 0.25)
                Text(statusText).font(AFont.sans(11.5, .medium)).tracking(3)
                Spacer()
                if model.isRecording {
                    Text("⌥Space").font(AFont.mono(9)).tracking(1.5).foregroundStyle(Palette.grey)
                    Text("停止").font(AFont.mono(9)).tracking(1.5).foregroundStyle(Palette.grey)
                }
                Text(clockText)
                    .font(AFont.mono(13, .bold))
                    .monospacedDigit()
            }
            .foregroundStyle(Palette.ink)

            liveText
                .padding(.top, 8)

            LevelMeter(level: model.level, active: model.isRecording)
                .padding(.top, 9)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.paper)
        .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1.5))
        .preferredColorScheme(.light)
    }

    /// The words so far. At most two lines: this is a glance, not a transcript.
    private var liveText: some View {
        Group {
            if !model.partialText.isEmpty {
                Text(model.partialText)
                    .font(AFont.serif(15, .semibold))
                    .lineSpacing(4)
                    .foregroundStyle(Palette.ink)
            } else if isTranscribing {
                Text("正在把這段話變成文字…")
                    .font(AFont.sans(12.5))
                    .foregroundStyle(Palette.grey)
            } else {
                Text("請開始說話")
                    .font(AFont.sans(12.5))
                    .foregroundStyle(Palette.ghost)
            }
        }
        .lineLimit(2)
        .truncationMode(.head)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var clockText: String {
        let total = Int(model.elapsed)
        return String(format: "%02d:%02d.%d", total / 60, total % 60, Int((model.elapsed - Double(total)) * 10))
    }
}

/// Loudness bars fed by the real microphone level, so the HUD shows whether the
/// mic is actually hearing anything (the recording screen's WaveBars are
/// decorative on purpose; this one is not).
struct LevelMeter: View {
    var level: Float
    var active: Bool

    private static let barCount = 34
    @State private var history: [Float] = Array(repeating: 0, count: barCount)

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(history.indices, id: \.self) { i in
                let h = max(2, CGFloat(history[i]) * 22)
                Rectangle()
                    .fill(active ? Palette.ink : Palette.ghost)
                    .frame(width: 3, height: h)
            }
        }
        .frame(height: 22)
        .onChange(of: level) { _, new in
            history.removeFirst()
            history.append(active ? min(1, new) : 0)
        }
    }
}

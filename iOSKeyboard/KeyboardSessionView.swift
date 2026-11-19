import SwiftUI

/// Keyboard UI: mic + record state only (same look as KeyboardBarView), wired to KeyboardSession.
struct KeyboardSessionView: View {
    @ObservedObject var session: KeyboardSession
    var showsGlobe = true
    var onGlobe: () -> Void = {}

    private var recording: Bool { session.state == .recording }

    private var status: String {
        switch session.state {
        case .idle: return "OFFLINE"
        case .launching: return "OPENING"
        case .recording: return "RECORDING"
        case .processing: return "WRITING"
        case .ready: return "DONE"
        case .failed: return "ERROR"
        }
    }

    private var hint: String {
        if let m = session.message { return m }
        switch session.state {
        case .recording: return "說完再按一次,文字落在游標上"
        case .processing: return "整理中⋯"
        case .ready: return "已複製到剪貼簿 · 回到原本的 App 貼上"
        default: return "輕點麥克風開始說話"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            InkRule()
            HStack {
                Wordmark(size: 15)
                Spacer()
                MonoCaption(text: status, tracking: 2)
            }
            .padding(.horizontal, 18).padding(.top, 10)
            Spacer(minLength: 4)
            HStack {
                Button(action: onGlobe) {
                    Image(systemName: "globe").font(.system(size: 20)).foregroundStyle(Palette.ink)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain).opacity(showsGlobe ? 1 : 0).accessibilityLabel("下一個鍵盤")
                Spacer()
                Button { session.tapMic() } label: {
                    ZStack {
                        Circle().stroke(Palette.ink, lineWidth: 2).frame(width: 84, height: 84)
                        Circle().fill(recording ? Palette.ink : Color.clear).frame(width: 84, height: 84)
                        if session.state == .processing || session.state == .launching {
                            ProgressView().tint(Palette.ink)
                        } else {
                            Image(systemName: recording ? "stop.fill" : "mic")
                                .font(.system(size: 28, weight: .regular))
                                .foregroundStyle(recording ? Color.white : Palette.ink)
                        }
                    }
                }
                .buttonStyle(.plain).accessibilityLabel(recording ? "停止" : "開始錄音")
                Spacer()
                let c = formatClock(session.elapsed)
                Text(c.main).font(AFont.mono(12)).foregroundStyle(recording ? Palette.ink : Palette.grey)
                    .frame(width: 48, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            Spacer(minLength: 4)
            Text(hint)
                .font(AFont.sans(11)).tracking(session.message == nil ? 3 : 0)
                .multilineTextAlignment(.center)
                .foregroundStyle(session.state == .failed ? Palette.ink : Palette.grey)
                .padding(.horizontal, 16).padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 216)
        .background(Palette.paper2)
    }
}

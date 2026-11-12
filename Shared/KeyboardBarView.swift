import SwiftUI

/// The keyboard extension UI: a microphone and a record state only. It is not a typing keyboard.
/// Height is the system keyboard's 216 pt on iPhone; width follows the device.
struct KeyboardBarView: View {
    var showsGlobe = true
    var onGlobe: () -> Void = {}
    @State private var model = RecorderModel()

    var body: some View {
        VStack(spacing: 0) {
            InkRule()
            HStack {
                Wordmark(size: 15)
                Spacer()
                MonoCaption(text: model.isRecording ? "RECORDING" : "OFFLINE", tracking: 2)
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
                Button { model.toggle() } label: {
                    ZStack {
                        Circle().stroke(Palette.ink, lineWidth: 2).frame(width: 84, height: 84)
                        Circle().fill(model.isRecording ? Palette.ink : Color.clear).frame(width: 84, height: 84)
                        Image(systemName: model.isRecording ? "stop.fill" : "mic")
                            .font(.system(size: 28, weight: .regular))
                            .foregroundStyle(model.isRecording ? Color.white : Palette.ink)
                    }
                }
                .buttonStyle(.plain).accessibilityLabel(model.isRecording ? "停止" : "開始錄音")
                Spacer()
                let c = formatClock(model.elapsed)
                Text(c.main).font(AFont.mono(12)).foregroundStyle(model.isRecording ? Palette.ink : Palette.grey)
                    .frame(width: 48, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            Spacer(minLength: 4)
            Text(model.isRecording ? "說完再按一次,文字落在游標上" : "輕點麥克風開始說話")
                .font(AFont.sans(11)).tracking(3).foregroundStyle(Palette.grey).padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 216)
        .background(Palette.paper2)
    }
}

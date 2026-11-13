#if os(macOS)
import SwiftUI

/// Settings panel on the Mac: start pairing, show the QR, show what the phone sent.
struct MacLinkPanel: View {
    @State private var server = MacLinkServer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("手機當麥克風").font(.headline)
            Text("手機錄音並在手機上辨識,只有文字會傳到這台電腦。兩台要在同一個 Wi-Fi。")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button(server.pairing == nil ? "產生 QR" : "重新產生 QR") { server.start() }
                if server.pairing != nil { Button("停止") { server.stop() } }
            }
            if let img = server.qr {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 180, height: 180)
            }
            Text(server.status).font(.footnote)
            Toggle("收到文字就貼到目前的視窗(需要輔助使用權限)", isOn: $server.autoPaste)
            ForEach(Array(server.received.prefix(5)), id: \.id) { t in
                Text(t.text).font(.footnote).lineLimit(2)
            }
        }
        .padding(.vertical, 8)
    }
}
#endif

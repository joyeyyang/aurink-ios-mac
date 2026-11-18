import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// 設定 > 診斷: the BridgeLog breadcrumbs both processes append into the App
/// Group, merged by timestamp, with one-tap copy for bug reports. The keyboard
/// half (aurink.diag.kb) matters most: an extension's OSLog cannot be read off
/// a non-jailbroken device, so this screen is the only way to see why a
/// keyboard take failed on the user's own phone.
struct DiagnosticsScreen: View {
    var onClose: () -> Void = {}

    @State private var lines: [String] = []
    @State private var appCount = 0
    @State private var keyboardCount = 0
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                MonoCaption(text: "診斷", tracking: 3.2)
                Spacer()
                Button { reload() } label: { Text("重新整理").font(AFont.mono(11)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.grey)
                Button { copy() } label: { Text(copied ? "已複製" : "複製全部").font(AFont.mono(11)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink)
                Button { onClose() } label: { Text("關閉").font(AFont.mono(11)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.grey)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 10)
            Text("App \(appCount) 行 · 鍵盤 \(keyboardCount) 行")
                .font(AFont.sans(10.5, .light))
                .foregroundStyle(Palette.grey)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            InkRule()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text("還沒有任何記錄。按一次鍵盤麥克風,再回來重新整理。")
                            .font(AFont.sans(11, .light))
                            .foregroundStyle(Palette.grey)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(AFont.mono(9.5))
                            .foregroundStyle(Palette.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        let m = BridgeLog.merged()
        lines = m.lines
        appCount = m.appCount
        keyboardCount = m.keyboardCount
    }

    private func copy() {
        let text = lines.joined(separator: "\n")
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}

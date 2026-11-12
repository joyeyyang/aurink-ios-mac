import SwiftUI

/// 04 設定: plain rows, grouped, ink-only switches.
struct SettingsScreen: View {
    var shortcut: String = "⌥ Space"
    var showsKeyboardGroup = false
    var onKeyboardPreview: () -> Void = {}

    @State private var language = 0
    @State private var strength = 1
    @State private var offline = true
    @State private var keep = 1
    @State private var autoPaste = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                group("輸入") {
                    row("快捷鍵", "全域,任何 App 內生效") { value(shortcut) }
                    row("語言", "自動偵測中 / 英混說") { InkSegmented(options: ["自動", "繁中", "EN"], selection: $language) }
                    row("麥克風", nil) { value("內建麥克風", dim: true) }
                }
                group("潤飾") {
                    row("本地模型", "9B · 量化 · GPU") { value("Aurink-9B") }
                    row("潤飾力度", "從逐字到重寫") { InkSegmented(options: ["輕", "中", "重"], selection: $strength) }
                    row("語氣", nil) { value("工作訊息", dim: true) }
                    row("完成後自動貼上", nil) { InkSwitch(isOn: $autoPaste) }
                }
                if showsKeyboardGroup {
                    group("鍵盤") {
                        Button(action: onKeyboardPreview) {
                            row("鍵盤預覽", "只有麥克風與錄音,不是完整鍵盤") { value("查看 →") }
                        }.buttonStyle(.plain)
                    }
                }
                group("隱私") {
                    row("完全離線", "音訊與文字不離開此裝置") { InkSwitch(isOn: $offline) }
                    row("保留歷史", "僅存於本機,可隨時清除") { InkSegmented(options: ["7 天", "30 天", "∞"], selection: $keep) }
                }
                Text("AURINK 1.0 · UI PREVIEW").font(AFont.mono(9)).tracking(2.5).foregroundStyle(Palette.grey).padding(.top, 28)
            }
            .padding(.bottom, 24)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MonoCaption(text: title, tracking: 3.2).padding(.bottom, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { InkRule() }
            content()
        }
        .padding(.top, 22)
    }

    private func row<Trailing: View>(_ title: String, _ sub: String?, @ViewBuilder _ trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(AFont.sans(13.5, .medium)).foregroundStyle(Palette.ink)
                if let sub { Text(sub).font(AFont.sans(10.5, .light)).foregroundStyle(Palette.grey) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { InkRule(color: Palette.ghost) }
        .contentShape(Rectangle())
    }

    private func value(_ text: String, dim: Bool = false) -> some View {
        Text(text).font(AFont.mono(11)).foregroundStyle(dim ? Palette.grey : Palette.ink)
    }
}

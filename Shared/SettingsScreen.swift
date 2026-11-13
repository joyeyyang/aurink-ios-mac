import SwiftUI

/// 04 設定: plain rows, grouped, ink-only switches.
struct SettingsScreen: View {
    var shortcut: String = "⌥ Space"
    var showsKeyboardGroup = false
    var onKeyboardPreview: () -> Void = {}

    @Bindable private var settings = SettingsStore.shared
    @State private var perms = PermissionModel.shared
    @State private var models = ModelManager.shared
    @State private var history = HistoryStore.shared
    @State private var showModels = UserDefaults.standard.bool(forKey: "aurinkModels")
    @State private var showKeywordEditor = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                group("輸入") {
                    row("快捷鍵", "全域,任何 App 內生效") { value(shortcut) }
                    row("語言", "自動偵測中 / 英混說") { InkSegmented(options: ["自動", "繁中", "EN"], selection: $settings.language) }
                    Button { if perms.mic == .denied { openURL(PermissionModel.settingsURL) } else if perms.mic == .unknown { Task { await perms.requestMic() } } } label: {
                        row("麥克風", perms.mic == .denied ? "已被關閉,點一下到設定打開" : nil) {
                            value(perms.mic == .granted ? "已允許" : perms.mic == .denied ? "未允許 →" : "點一下允許", dim: perms.mic == .granted)
                        }
                    }.buttonStyle(.plain)
                }
                group("潤飾") {
                    Button { showModels = true } label: {
                        row("本地模型", modelSummary) { value("管理 →") }
                    }.buttonStyle(.plain)
                    row("潤飾力度", "從逐字到重寫") { InkSegmented(options: ["輕", "中", "重"], selection: $settings.strength) }
                    row("語氣", nil) { value("工作訊息", dim: true) }
                    row("完成後自動貼上", nil) { InkSwitch(isOn: $settings.autoPaste) }
                    row("用模型潤飾", "關閉就只用規則潤飾") { InkSwitch(isOn: $settings.polishWithModel) }
                }
                group("關鍵字") {
                    row("關鍵字校正", "發音完全相同才替換,結果頁可還原") { InkSwitch(isOn: $settings.keywordCorrection) }
                    row("關鍵字提示模型", "只把有說到的關鍵字當參考,不改原意") { InkSwitch(isOn: $settings.keywordInjection) }
                    row("音近自動替換", "預設關閉。開啟後音近也會直接替換,仍可還原") { InkSwitch(isOn: $settings.keywordAutoPhonetic) }
                    Button { showKeywordEditor = true } label: {
                        row("關鍵字與別名", "編輯別名、查看從還原學到的誤聽") { value("編輯 →") }
                    }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("關鍵字清單").font(AFont.sans(13.5, .medium)).foregroundStyle(Palette.ink)
                        TextField("每行一個,例如人名、產品名", text: $settings.keywords, axis: .vertical)
                            .lineLimit(3...8)
                            .font(AFont.sans(12.5)).foregroundStyle(Palette.ink)
                    }
                    .padding(.vertical, 14)
                    .overlay(alignment: .bottom) { InkRule(color: Palette.ghost) }
                }
                if showsKeyboardGroup {
                    group("鍵盤") {
                        Button(action: onKeyboardPreview) {
                            row("鍵盤預覽", "只有麥克風與錄音,不是完整鍵盤") { value("查看 →") }
                        }.buttonStyle(.plain)
                    }
                }
                group("隱私") {
                    row("完全離線", "音訊與文字不離開此裝置") { InkSwitch(isOn: $settings.offlineOnly) }
                    row("保留歷史", "僅存於本機,可隨時清除") { InkSegmented(options: ["7 天", "30 天", "∞"], selection: $settings.keepIndex) }
                }
                Text("AURINK 1.0").font(AFont.mono(9)).tracking(2.5).foregroundStyle(Palette.grey).padding(.top, 28)
            }
            .padding(.bottom, 24)
        }
        .onAppear { perms.refresh(); models.refresh() }
        .onChange(of: settings.keepIndex) { _, _ in history.prune(keepDays: settings.keepDays) }
        .sheet(isPresented: $showKeywordEditor) { KeywordEditorScreen() }
        .sheet(isPresented: $showModels) {
            ModelManagerView(onClose: { showModels = false })
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 560)
                #endif
        }
    }

    private var modelSummary: String {
        let llm = ModelCatalog.spec(settings.llmModelID)
        let ready = models.asrReady && models.isReady(settings.llmModelID)
        return "\(llm?.title ?? "未選擇") · " + (ready ? "已下載" : "尚未下載")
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

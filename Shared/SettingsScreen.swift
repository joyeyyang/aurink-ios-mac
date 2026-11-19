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
    /// Launch argument for the screenshot workflow, like `aurinkModels` above:
    /// `-aurinkKeywords YES` opens the editor straight away, since it sits below
    /// the fold and cannot be reached by a plain launch.
    @State private var showKeywordEditor = UserDefaults.standard.bool(forKey: "aurinkKeywords")
    /// Mirrored into @State so the switch redraws; the value of record lives in
    /// AurinkDemoMode (settings suite, so it survives a relaunch).
    @State private var demoOn = AurinkDemoMode.isOn
    #if os(iOS)
    /// Whether the keyboard may post its "tap to record" banner. The extension
    /// cannot ask for permission itself.
    @State private var notifyOn = false
    #endif
    @State private var showDiagnostics = false
    @Environment(\.openURL) private var openURL
    #if os(macOS)
    /// AXIsProcessTrusted is a live system check, but the view has to be told
    /// when to ask again - the user grants it in System Settings, outside.
    @State private var axTrusted = MacPaster.hasAccessibility
    #endif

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
                    row("模型版本", currentTier?.tagline ?? "目前選的是替代量化") { tierPicker }
                    row("潤飾力度", "從逐字到重寫") { InkSegmented(options: ["輕", "中", "重"], selection: $settings.strength) }
                    row("語氣", nil) { value("工作訊息", dim: true) }
                    row("完成後自動貼上", nil) { InkSwitch(isOn: $settings.autoPaste) }
                    #if os(macOS)
                    if settings.autoPaste {
                        Button { MacPaster.openAccessibilitySettings() } label: {
                            row("自動貼上權限", axTrusted ? "已允許,文字會直接進到游標處" : "未允許,文字只會複製到剪貼板") {
                                value(axTrusted ? "已允許" : "開啟設定 →", dim: axTrusted)
                            }
                        }.buttonStyle(.plain)
                    }
                    #endif
                    row("用模型潤飾", "關閉就只用規則潤飾") { InkSwitch(isOn: $settings.polishWithModel) }
                    row("靜音自動停止", "預設關閉：只在你按停止時結束，說話中途停頓不會切斷") { InkSwitch(isOn: $settings.silenceAutoStop) }
                }
                group("關鍵字") {
                    row("關鍵字校正", "由語法與詞性判斷,只在人名/品牌位置替換,結果頁可還原") { InkSwitch(isOn: $settings.keywordCorrection) }
                    row("音近自動替換", "預設開啟。音近候選交給詞性判斷,不確定時只當建議、不改寫") { InkSwitch(isOn: $settings.keywordAutoPhonetic) }
                    Button { showKeywordEditor = true } label: {
                        row("關鍵字與別名", "編輯別名、查看從還原學到的誤聽") { value("編輯 →") }
                    }.buttonStyle(.plain)
                }
                #if os(macOS)
                group("手機麥克風") { MacLinkPanel() }
                #endif
                if showsKeyboardGroup {
                    group("鍵盤") {
                        Button(action: onKeyboardPreview) {
                            row("鍵盤預覽", "只有麥克風與錄音,不是完整鍵盤") { value("查看 →") }
                        }.buttonStyle(.plain)
                        row("背景待命", "讓 Aurink 留在背景待命，鍵盤按下麥克風時能立刻接手錄音（iOS 只允許 App 在前景錄音，所以需要切到 Aurink，一鍵即可）") {
                            InkSwitch(isOn: $settings.standby)
                        }
                        #if os(iOS)
                        Button { Task { notifyOn = await KeyboardNotify.ask() } } label: {
                            row("錄音通知", notifyOn ? "已允許。鍵盤按麥克風時會跳通知,點一下就進 Aurink 錄音" : "iOS 不讓鍵盤開麥克風或開 App,開啟通知後只要點一下就能錄音") {
                                value(notifyOn ? "已允許" : "開啟 →", dim: notifyOn)
                            }
                        }.buttonStyle(.plain)
                        #endif
                    }
                }
                group("隱私") {
                    row("完全離線", "音訊與文字不離開此裝置") { InkSwitch(isOn: $settings.offlineOnly) }
                    row("保留歷史", "僅存於本機,可隨時清除") { InkSegmented(options: ["7 天", "30 天", "∞"], selection: $settings.keepIndex) }
                }
                group("診斷") {
                    Button { showDiagnostics = true } label: {
                        row("鍵盤連線記錄", "App 與鍵盤兩邊的診斷足跡,複製後貼給開發者") { value("查看 →") }
                    }.buttonStyle(.plain)
                }
                group("示範") {
                    row("示範模式", "不載入模型,用假引擎跑完整流程。內容都會標成示範") { InkSwitch(isOn: demoBinding) }
                }
                Text("AURINK 1.0").font(AFont.mono(9)).tracking(2.5).foregroundStyle(Palette.grey).padding(.top, 28)
            }
            .padding(.bottom, 24)
        }
        .onAppear {
            perms.refresh(); models.refresh()
            #if os(macOS)
            axTrusted = MacPaster.hasAccessibility
            #endif
            #if os(iOS)
            Task { notifyOn = await KeyboardNotify.isAllowed }
            #endif
        }
        .onChange(of: settings.keepIndex) { _, _ in history.prune(keepDays: settings.keepDays) }
        .sheet(isPresented: $showKeywordEditor) { KeywordEditorScreen() }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsScreen(onClose: { showDiagnostics = false })
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 560)
                #endif
        }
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

    /// The Aurink 1 tier the current choice maps to; nil for the alternative
    /// quantisations that are not part of the lineup.
    private var currentTier: AurinkModelID? {
        AurinkModelID.forSpec(settings.llmModelID)
    }

    /// Light / Pro. Writes the catalog id the model manager and the engine both
    /// read, so picking a tier here is the only step to swapping the model.
    private var tierPicker: some View {
        InkSegmented(
            options: ["Light 0.8B", "Pro 2B"],
            selection: Binding(
                get: { currentTier == .pro ? 1 : (currentTier == .light ? 0 : -1) },
                set: { index in
                    switch index {
                    case 0: settings.llmModelID = AurinkModelID.light.llmSpecID
                    case 1: settings.llmModelID = AurinkModelID.pro.llmSpecID
                    default: break
                    }
                }
            )
        )
    }

    /// Toggling this takes effect on the next take: `RecorderModel` re-checks the
    /// engine choice each time a recording starts.
    private var demoBinding: Binding<Bool> {
        Binding(
            get: { demoOn },
            set: { demoOn = $0; AurinkDemoMode.set($0) }
        )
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

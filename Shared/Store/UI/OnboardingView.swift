import SwiftUI

/// 首次使用: 麥克風權限, 加入鍵盤, 下載模型. Each step can be skipped; none blocks the app.
struct OnboardingView: View {
    var showsKeyboardStep = true
    var onFinish: () -> Void

    @State private var step = 0
    @State private var perms = PermissionModel.shared
    @State private var manager = ModelManager.shared
    @Bindable private var settings = SettingsStore.shared
    @Environment(\.openURL) private var openURL

    private var steps: [String] { showsKeyboardStep ? ["mic", "keyboard", "models"] : ["mic", "models"] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Wordmark()
                Spacer()
                MonoCaption(text: "\(step + 1) / \(steps.count)", tracking: 2)
            }
            .padding(.top, 20)
            Spacer(minLength: 24)
            content
            Spacer(minLength: 24)
            buttons
        }
        .padding(.horizontal, 26).padding(.bottom, 18)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
        .onAppear { perms.refresh(); manager.refresh() }
    }

    @ViewBuilder private var content: some View {
        switch steps[step] {
        case "mic":
            page("聽", "先讓聽筆聽見你", "需要麥克風才能把你說的話變成文字。聲音只在這台裝置上處理,不會上傳。",
                 status: perms.mic == .granted ? "麥克風已允許" : perms.mic == .denied ? "麥克風被關閉,到設定裡打開" : nil)
        case "keyboard":
            page("鍵", "加入聽筆鍵盤", "設定 > 一般 > 鍵盤 > 鍵盤 > 加入新鍵盤 > Aurink。這個鍵盤只有麥克風,說完的字會落在游標上。", status: nil)
        default:
            page("墨", "下載模型", "辨識與潤飾都在本機執行,模型約 1.5 GB,建議連上 Wi-Fi。之後可以在 設定 > 模型 換成別的。",
                 status: modelStatus)
            if downloading { ProgressBar(value: overallProgress).padding(.top, 14) }
        }
    }

    private func page(_ glyph: String, _ title: String, _ body: String, status: String?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(glyph).font(AFont.serif(84)).foregroundStyle(Palette.ink)
            Text(title).font(AFont.serif(26))
            Text(body).font(AFont.sans(13.5, .light)).lineSpacing(6).foregroundStyle(Palette.ink)
            if let status { MonoCaption(text: status, color: Palette.ink, tracking: 1.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var requiredSpecs: [ModelSpec] { ModelCatalog.all.filter { $0.role == .asr || $0.id == settings.llmModelID } }
    private var downloading: Bool {
        requiredSpecs.contains { if case .downloading = manager.status(of: $0) { return true }; return false }
    }
    private var allReady: Bool { requiredSpecs.allSatisfy { manager.status(of: $0) == .ready } }
    private var overallProgress: Double {
        let total = requiredSpecs.reduce(0.0) { $0 + Double($1.bytes) }
        let done = requiredSpecs.reduce(0.0) { acc, s in
            switch manager.status(of: s) {
            case .ready, .verifying: return acc + Double(s.bytes)
            case .downloading(let p): return acc + p * Double(s.bytes)
            default: return acc
            }
        }
        return total > 0 ? done / total : 0
    }
    private var modelStatus: String? {
        if allReady { return "模型已就緒" }
        if downloading { return "下載中 \(Int(overallProgress * 100))%" }
        if requiredSpecs.contains(where: { if case .failed = manager.status(of: $0) { return true }; return false }) { return "有檔案下載失敗,可以重試" }
        return nil
    }

    @ViewBuilder private var buttons: some View {
        let last = step == steps.count - 1
        VStack(spacing: 12) {
            switch steps[step] {
            case "mic":
                InkButtonRow(titles: [perms.mic == .granted ? "下一步" : perms.mic == .denied ? "打開設定" : "允許麥克風"]) { _ in
                    if perms.mic == .granted { advance() }
                    else if perms.mic == .denied { openURL(PermissionModel.settingsURL) }
                    else { Task { await perms.requestMic() } }
                }
            case "keyboard":
                InkButtonRow(titles: ["打開設定", "下一步"], primaryIndex: 1) { i in
                    if i == 0 { openURL(PermissionModel.settingsURL) } else { advance() }
                }
            default:
                InkButtonRow(titles: [allReady ? "開始使用" : downloading ? "背景下載中,先進去" : "下載並開始"]) { _ in
                    if !allReady && !downloading { manager.downloadRequired(llmID: settings.llmModelID) }
                    finish()
                }
            }
            if !last || !allReady {
                Button("稍後再說") { last ? finish() : advance() }
                    .buttonStyle(.plain).font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
            }
        }
    }

    private func advance() { withAnimation { step = min(step + 1, steps.count - 1) } }
    private func finish() { settings.onboardingDone = true; onFinish() }
}

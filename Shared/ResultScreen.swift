import SwiftUI

/// 02 潤飾結果: raw text above, polished text below, three actions.
///
/// Pass `model:` a PolishModel to show real pipeline output (raw ASR text, live
/// phase, engine tag, honest caveats, the 原文/EN translation toggle). Without
/// one it renders the original sample, so previews and any not-yet-wired shell
/// keep working unchanged. 貼上 / 複製 copy to clipboard; 重錄 goes back.
struct ResultScreen: View {
    var model: PolishModel? = nil
    /// Called after an action: 0=貼上, 1=複製, 2=重錄.
    /// On Mac, provide `onPaste` to paste at cursor via Accessibility.
    var onAction: (Int) -> Void = { _ in }
    /// Optional: on Mac, call this to paste at the cursor position (uses Accessibility).
    /// If nil, falls back to copying to clipboard only.
    var onPaste: ((String) async -> Void)? = nil
    @State private var english = false
    @State private var copied = false
    @Environment(\.openURL) private var openURL
    
    // Detect if running on Mac (for paste-at-cursor behavior)
    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
    private let isMac = true
    #else
    private let isMac = false
    #endif

    var body: some View {
        if let model {
            realBody(model)
        } else {
            sampleBody
        }
    }

    // MARK: - Real pipeline output

    @ViewBuilder
    private func realBody(_ model: PolishModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            tag("原文", right: asrTag(model)).padding(.top, 14)
            Text(model.rawText.isEmpty ? "還沒有內容" : model.rawText)
                .font(AFont.sans(13, .light)).lineSpacing(7).foregroundStyle(Palette.grey).padding(.top, 10)
                .textSelection(.enabled)
            tag("潤飾", right: engineTag(model)).padding(.top, 24)
            polishedContent(model)
            Spacer(minLength: 16)
            HStack { Spacer(); languagePicker(model) }
                .padding(.bottom, 12)
            actionButtons(text: copyableText(model))
        }
    }

    @ViewBuilder
    private func polishedContent(_ model: PolishModel) -> some View {
        switch model.phase {
        case .idle:
            (Text("等待錄音") + Text("▏"))
                .font(AFont.serif(19, .semibold)).foregroundStyle(Palette.ghost).padding(.top, 10)
        case .working:
            (Text("潤飾中") + Text("▏"))
                .font(AFont.serif(19, .semibold)).foregroundStyle(Palette.grey).padding(.top, 10)
        case .failed:
            Text(model.failure ?? "潤飾失敗")
                .font(AFont.sans(13)).lineSpacing(6).foregroundStyle(Palette.ink).padding(.top, 10)
            Button("重試") { Task { await model.retry() } }
                .buttonStyle(.plain)
                .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
                .padding(.top, 8)
        case .done:
            if let result = model.result {
                (Text(result.text) + Text("▏"))
                    .font(AFont.serif(19, .semibold)).lineSpacing(9)
                    .foregroundStyle(Palette.ink).padding(.top, 10)
                    .textSelection(.enabled)
                if let caveat = result.caveat {
                    MonoCaption(text: "※ " + caveat, tracking: 1).padding(.top, 8)
                }
                HStack(spacing: 16) {
                    if result.removedFillers > 0 { stat("刪減贅字", "\(result.removedFillers)") }
                    if result.sentenceBreaks > 0 { stat("斷句", "\(result.sentenceBreaks)") }
                    stat("用時", String(format: "%.1fs", result.elapsed))
                }
                .padding(.top, 12)
                if !model.keywordChanges.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        MonoCaption(text: "關鍵字替換", tracking: 3)
                        ForEach(model.keywordChanges) { change in
                            HStack(spacing: 8) {
                                Text("\(change.original) → \(change.keyword)")
                                    .font(AFont.sans(12.5)).foregroundStyle(Palette.ink)
                                Spacer()
                                Button("還原") { model.undoKeywordChange(change.id) }
                                    .buttonStyle(.plain)
                                    .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
                            }
                        }
                    }
                    .padding(.top, 12)
                }
                if !model.uncertain.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        MonoCaption(text: "辨識不確定(未自動修改)", tracking: 3)
                        Text(model.uncertain.joined(separator: "、"))
                            .font(AFont.sans(12.5)).lineSpacing(5).foregroundStyle(Palette.grey)
                    }
                    .padding(.top, 12)
                }
                if !model.timings.summary.isEmpty {
                    MonoCaption(text: model.timings.summary, tracking: 1).padding(.top, 8)
                }
            }
        }
    }

    private func asrTag(_ model: PolishModel) -> String {
        guard let duration = model.audioDuration else { return "ASR" }
        return "ASR · " + formatClock(duration).main
    }

    private func engineTag(_ model: PolishModel) -> String {
        switch model.phase {
        case .working: return "…"
        case .done: return model.result?.engineName ?? "—"
        case .idle, .failed: return "—"
        }
    }

    /// 原文 / EN. EN is a real translation run through the pipeline (cached per
    /// language); without the model it comes back as the raw text plus a caveat,
    /// never as an invented translation.
    private func languagePicker(_ model: PolishModel) -> some View {
        InkSegmented(
            options: ["原文", "EN"],
            selection: Binding(
                get: { model.showingTranslation == .en ? 1 : 0 },
                set: { index in
                    if index == 1 {
                        Task { await model.translate(.en) }
                    } else {
                        model.showOriginal()
                    }
                }
            )
        )
    }

    // MARK: - Sample (previews and the unwired shell)

    private var sampleRaw: String { english ? "ok so um the deploy is blocked because the the migration script keeps timing out on staging." : Sample.rawZh }
    private var samplePolished: String { english ? "The deploy is blocked: the migration script keeps timing out on staging." : Sample.polishedZh }

    private var sampleBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            tag("原文", right: english ? "ASR · 00:11" : "ASR · 00:42").padding(.top, 14)
            Text(sampleRaw).font(AFont.sans(13, .light)).lineSpacing(7).foregroundStyle(Palette.grey).padding(.top, 10)
                .textSelection(.enabled)
            tag("潤飾", right: "LOCAL 9B").padding(.top, 24)
            (Text(samplePolished) + Text("▏"))
                .font(AFont.serif(19, .semibold))
                .lineSpacing(9).foregroundStyle(Palette.ink).padding(.top, 10)
                .textSelection(.enabled)
            HStack(spacing: 16) {
                if english { stat("FILLERS", "3"); stat("用時", "0.6s") }
                else { stat("刪減贅字", "6"); stat("斷句", "2"); stat("用時", "0.9s") }
            }
            .padding(.top, 12)
            Spacer(minLength: 16)
            HStack { Spacer(); InkSegmented(options: ["繁中", "EN"], selection: Binding(get: { english ? 1 : 0 }, set: { english = $0 == 1 })) }
                .padding(.bottom, 12)
            actionButtons(text: samplePolished)
        }
    }

    private func actionButtons(text: String) -> some View {
        VStack(spacing: 6) {
            InkButtonRow(titles: english ? ["Paste ⌘V", copied ? "Copied" : "Copy", "Retry"] : ["貼上 ⌘V", copied ? "已複製" : "複製", "重錄"]) { i in
                switch i {
                case 0: // 貼上 / Paste
                    if !text.isEmpty {
                        if isMac, let onPaste {
                            Task { await onPaste(text) }
                        } else {
                            // iOS or no paste handler: just copy to clipboard
                            Clipboard.set(text)
                        }
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    onAction(i)
                case 1: // 複製 / Copy
                    if !text.isEmpty {
                        Clipboard.set(text)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    onAction(i)
                default: // 重錄 / Retry
                    onAction(i)
                }
            }
        }
    }

    private func copyableText(_ model: PolishModel) -> String {
        if let result = model.result, !result.text.isEmpty { return result.text }
        return model.rawText
    }

    // MARK: - shared pieces

    private func tag(_ label: String, right: String) -> some View {
        HStack(spacing: 10) {
            MonoCaption(text: label, tracking: 3)
            Rectangle().fill(Palette.ink).frame(height: 1)
            MonoCaption(text: right, tracking: 1)
        }
    }

    private func stat(_ k: String, _ v: String) -> some View {
        HStack(spacing: 4) {
            Text(k).font(AFont.mono(9.5)).foregroundStyle(Palette.grey)
            Text(v).font(AFont.mono(9.5, .bold)).foregroundStyle(Palette.ink)
        }
    }
}

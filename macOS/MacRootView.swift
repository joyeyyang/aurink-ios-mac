import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

enum MacTab: CaseIterable {
    case record, result, history, meeting, settings
    var title: String {
        switch self {
        case .record: return "錄音"
        case .result: return "結果"
        case .history: return "歷史"
        case .meeting: return "會議"
        case .settings: return "設定"
        }
    }
    var code: String {
        switch self {
        case .record: return "RECORD"
        case .result: return "RESULT"
        case .history: return "HISTORY"
        case .meeting: return "MEETING"
        case .settings: return "SETTINGS"
        }
    }
}

/// Mac window. Resizable: content flexes with the window instead of using a fixed popover size.
struct MacRootView: View {
    var model: RecorderModel
    @State private var tab: MacTab = .record

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Wordmark(size: 19)
                Spacer()
                MonoCaption(text: tab.code, tracking: 3)
            }
            .padding(.horizontal, 26).padding(.top, 20).padding(.bottom, 12)
            HStack(spacing: 0) {
                ForEach(MacTab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        Text(t.title).font(AFont.sans(12, t == tab ? .bold : .regular)).tracking(3)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .foregroundStyle(t == tab ? Color.white : Palette.ink)
                            .background(t == tab ? Palette.ink : Color.clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
            .padding(.horizontal, 26)
            Group {
                switch tab {
                case .record: RecordingScreen(model: model, hint: "⌥ Space", onStop: { tab = .result })
                case .result: ResultScreen(
                    model: AurinkPipeline.shared.polish,
                    onAction: { _ in tab = .record },
                    onPaste: { text in
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                        _ = await MacPaster.paste(text)
                    }
                )
                case .history: HistoryScreen()
                case .meeting: MeetingScreen()
                case .settings: SettingsScreen()
                }
            }
            .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, tab == .record ? 0 : 22)
            .frame(maxWidth: 720)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.paper)
        .task { MacBootstrap.activate(model: model) }
    }
}

/// Wires the Mac app exactly once, whichever surface the user sees first.
///
/// This used to live in the window's `.task` only, so a user who never opened
/// the window (menu bar only) got no hotkey, no HUD and no paste-at-cursor.
@MainActor
enum MacBootstrap {
    private static var done = false

    static func activate(model: RecorderModel) {
        guard !done else { return }
        done = true
        // Build the keyword + pinyin tables now, off the main thread, so the
        // first dictation does not pay for them while the user waits.
        KeywordLayer.warmUpInBackground()
        ASREngineFactory.prewarm(models: ModelManager.shared.asrDirectory)
        AurinkPipeline.shared.attach(model)
        model.applySilenceSettings(SettingsStore.shared)
        MacZeroSwitch.shared.activate(recorder: model)
        // The HUD follows the recorder from here on, so it shows for takes
        // started by the hotkey and by the window alike.
        MacFloatingPanel.shared.activate(recorder: model)
        // Launch-argument hook, like the screenshot workflow: `-aurinkPanelPreview`
        // shows the finished card without recording, so its layout can be checked
        // without speaking into the microphone.
        if UserDefaults.standard.bool(forKey: "aurinkPanelPreview") {
            MacFloatingPanel.shared.showResult(
                "這是完成後的文字,會留在懸浮視窗上,並告訴你文字去了哪裡。",
                note: "已複製 · 需在系統設定 > 隱私權與安全性 > 輔助使用開啟 Aurink"
            )
        }
        // Launch-argument probe: `-aurinkPolishProbe <text>` runs one real polish
        // pass and prints what happened, so a build can be checked without
        // speaking into the microphone. Exits when done.
        if let probe = UserDefaults.standard.string(forKey: "aurinkPolishProbe") {
            Task { @MainActor in
                let pipeline = AurinkPipeline.shared.polish
                // `-aurinkPolishProbeTwice YES` runs a second pass in the same
                // process, which is how a real second take behaves (model already
                // loaded, Metal kernels already compiled).
                let passes = UserDefaults.standard.bool(forKey: "aurinkPolishProbeTwice") ? 2 : 1
                var lines: [String] = []
                for pass in 1...passes {
                    await pipeline.polish(raw: probe)
                    let result = pipeline.result
                    let kw = KeywordLayer.texts
                    let explain = KeywordLayer.explain(probe, keywords: kw,
                                                       automaticPhonetic: SettingsStore.shared.keywordAutoPhonetic)
                    lines.append("""
                    #pass \(pass)
                    phase=\(String(describing: pipeline.phase))
                    usedFallback=\(result.map { String($0.usedFallback) } ?? "nil")
                    engine=\(result?.engineName ?? "nil")
                    caveat=\(result?.caveat ?? "nil")
                    text=\(result?.text ?? "")
                    timings=\(pipeline.timings.summary)
                    keywords=\(kw.joined(separator: "、"))
                    kwchanges=\(pipeline.keywordChanges.map { "\($0.original)->\($0.keyword)[\($0.source)]" }.joined(separator: "、"))
                    kwexplain=\(explain.joined(separator: " ;; "))
                    """)
                }
                print("AURINK_POLISH_PROBE_BEGIN\n\(lines.joined(separator: "\n"))\nAURINK_POLISH_PROBE_END")
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

/// Menu-bar popover: the recording screen only.
struct MacPopover: View {
    var model: RecorderModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Wordmark(size: 17)
                Spacer()
                MonoCaption(text: "OFFLINE", tracking: 2)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            RecordingScreen(model: model, hint: "⌥ Space").padding(.horizontal, 22)
        }
        .background(Palette.paper)
        // Menu-bar-only use must still get the hotkey, the HUD and the paste.
        .task { MacBootstrap.activate(model: model) }
    }
}

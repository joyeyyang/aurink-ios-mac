import SwiftUI

enum AppTab: CaseIterable {
    case record, history, meeting, settings
    var title: String {
        switch self {
        case .record: return "錄音"
        case .history: return "歷史"
        case .meeting: return "會議"
        case .settings: return "設定"
        }
    }
}

/// iPhone shell. Everything is flexible: stacks, spacers and safe areas, no fixed device size,
/// so it adapts from iPhone SE to Pro Max (tuned on 393 x 852 pt, iPhone 15 Pro).
struct RootView: View {
    @State private var tab: AppTab = RootView.launchTab()
    @State private var showOnboarding = false
    @State private var model = RecorderModel(modelsDirectory: ModelManager.shared.asrDirectory)
    @State private var keyboardHost: KeyboardSessionHost?
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingDictationURL: URL?
    @State private var showResult = false
    @State private var showKeyboard = false

    /// Debug launch arguments (used by the simulator screenshot workflow): -aurinkTab history|meeting|settings
    private static func launchTab() -> AppTab {
        switch UserDefaults.standard.string(forKey: "aurinkTab") {
        case "history": return .history
        case "meeting": return .meeting
        case "settings": return .settings
        default: return .record
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(tab == .record ? "聽筆" : tab.title).font(AFont.serif(24))
                Spacer()
                if tab == .record {
                    Button("歷史") { tab = .history }.buttonStyle(.plain)
                        .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
                } else {
                    MonoCaption(text: "OFFLINE", tracking: 2)
                }
            }
            .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 12)

            Group {
                switch tab {
                case .record: RecordTab(model: model, keyboardHost: keyboardHost, onStop: { showResult = true })
                case .history: HistoryScreen()
                case .meeting: MeetingScreen()
                case .settings: SettingsScreen(shortcut: "鍵盤 · 麥克風", showsKeyboardGroup: true, onKeyboardPreview: { showKeyboard = true })
                }
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: 620)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
        .task {
            // Build the keyword + pinyin tables now, off the main thread, so the
            // first dictation does not pay for them while the user waits.
            KeywordLayer.warmUpInBackground()
            ASREngineFactory.prewarm(models: ModelManager.shared.asrDirectory)
            #if os(iOS)
            // Keep the process alive after the user switches apps so the
            // keyboard can hand over a command. This renders silence and never
            // touches the microphone: the input is opened per take, when the
            // user actually presses the mic key.
            if SettingsStore.shared.standby { StandbyAudio.shared.start() }
            #endif
            AurinkPipeline.shared.attach(model)
            model.applySilenceSettings(SettingsStore.shared)
            let host = KeyboardSessionHost(driver: RecordingDriverAdapter(
                recorder: model, polish: { raw in
                    // Nothing was recognised: there is nothing to polish, and
                    // loading the model for an empty string is how a take ended
                    // up spinning in 整理中.
                    guard !raw.isEmpty else { return raw }
                    #if os(iOS)
                    // A keyboard take can finish while the app is in the
                    // background (the no-switching flow). Polish still runs:
                    // LlamaCppBridge loads the model CPU-only there, since iOS
                    // refuses background GPU work. The bridge's own timeout and
                    // the 75 s finish watchdog bound the wait, and an empty
                    // result falls back to the raw transcript below.
                    if UIApplication.shared.applicationState == .background {
                        AurinkBridge.diag("app.polish", "backgrounded, CPU-only polish")
                    }
                    #endif
                    // If the pipeline produced nothing (model not loaded, polish
                    // skipped), insert the raw transcript rather than an empty
                    // string: the user spoke, so something must land at the cursor.
                    let polished = await AurinkPipeline.shared.finalText()
                    return polished.isEmpty ? raw : polished
                }))
            host.activate()
            keyboardHost = host
            // History ownership follows the bridge: while it drives a take the
            // host writes the record, otherwise the pipeline does.
            AurinkPipeline.shared.keyboardHost = host
            // Diagnostic probe: `-aurinkFakeHandoff YES` leaves a handoff the way
            // the keyboard does, so the pickup path can be checked on the phone
            // without tapping a keyboard extension.
            if UserDefaults.standard.bool(forKey: "aurinkFakeHandoff") {
                AurinkBridge.writeHandoff(sessionID: UUID().uuidString)
                AurinkBridge.diag("probe.handoff", "seeded")
            }
            // Diagnostic probe: `-aurinkFakeStart YES` issues two keyboard-style
            // takes back to back (start, finish, start again), so the phone can
            // check the background mic path AND that a finished take does not
            // kill the armed session for the next one.
            if UserDefaults.standard.bool(forKey: "aurinkFakeStart") {
                Task { @MainActor in
                    for i in 1...2 {
                        if let url = URL(string: "aurink://dictate?session=probe-\(i)") {
                            host.handle(url: url)
                        }
                        try? await Task.sleep(nanoseconds: 7_000_000_000)
                        host.finishActiveSession()
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                }
            }
            // Tell the keyboard where we are before consuming anything: a
            // handoff is only taken while the app is actually in front (see
            // `beginPendingHandoff`). A cold launch can reach this task before
            // the scene-phase change has fired.
            AurinkBridge.setAppForeground(scenePhase == .active)
            // A cold launch started by the keyboard's `aurink://dictate` may
            // deliver `.onOpenURL` before this task has a host to hand it to.
            if let url = pendingDictationURL {
                pendingDictationURL = nil
                host.handle(url: url)
            } else if host.beginPendingHandoff() {
                // Cold launch after the keyboard left a request behind: show the
                // recording screen so it is obvious the mic now belongs to us.
                tab = .record
            }
            let args = UserDefaults.standard
            if args.bool(forKey: "aurinkSeed") { HistoryStore.shared.seedForScreenshots() }
            // Diagnostic probe: `-aurinkPolishProbe <text>` runs one real polish
            // pass and prints what happened, so the engine can be checked on the
            // phone without speaking. Used from devicectl during development.
            if let probe = args.string(forKey: "aurinkPolishProbe") {
                Task { @MainActor in
                    let pipeline = AurinkPipeline.shared.polish
                    await pipeline.polish(raw: probe)
                    let result = pipeline.result
                    let kw = KeywordLayer.texts
                    let explain = KeywordLayer.explain(probe, keywords: kw,
                                                       automaticPhonetic: SettingsStore.shared.keywordAutoPhonetic)
                    let report = """
                    AURINK_POLISH_PROBE_BEGIN
                    phase=\(String(describing: pipeline.phase))
                    usedFallback=\(result.map { String($0.usedFallback) } ?? "nil")
                    engine=\(result?.engineName ?? "nil")
                    caveat=\(result?.caveat ?? "nil")
                    text=\(result?.text ?? "")
                    timings=\(pipeline.timings.summary)
                    keywords=\(kw.joined(separator: "、"))
                    kwchanges=\(pipeline.keywordChanges.map { "\($0.original)->\($0.keyword)[\($0.source)]" }.joined(separator: "、"))
                    kwexplain=\(explain.joined(separator: " ;; "))
                    AURINK_POLISH_PROBE_END
                    """
                    print(report)
                    AurinkBridge.diag("probe.polish", report.replacingOccurrences(of: "\n", with: " | "))
                }
            }
            #if targetEnvironment(simulator)
            // Simulator-only hook for checking the warm take path:
            // `-aurinkSelfTake 3` records for three seconds after launch and
            // then stops, so the diagnostics show real frame counts.
            let selfTake = args.double(forKey: "aurinkSelfTake")
            if selfTake > 0 {
                AurinkBridge.diag("selftake", "start \(Int(selfTake))s")
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    model.start()
                    try? await Task.sleep(nanoseconds: UInt64(selfTake * 1_000_000_000))
                    model.stop(reason: "self test")
                }
            }
            #endif
            HistoryStore.shared.prune(keepDays: SettingsStore.shared.keepDays)
            if args.bool(forKey: "aurinkOnboarding") || (!SettingsStore.shared.onboardingDone && !args.bool(forKey: "aurinkSkipOnboarding")) {
                showOnboarding = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Tell the keyboard whether our app is the one on screen: if it is
            // not, the mic may not be opened at all, so the key hands off first.
            AurinkBridge.setAppForeground(phase == .active)
            if phase == .active {
                // A fresh handoff wins over a queued command: it is the request
                // the user just made, and it starts the take by itself.
                if keyboardHost?.beginPendingHandoff() == true {
                    tab = .record
                } else {
                    // Manual app-open after a keyboard tap: resume the queued take.
                    keyboardHost?.handleQueuedCommandIfAny()
                }
            } else if model.isRecording {
                if let host = keyboardHost, host.isDrivingSession {
                    // A keyboard take keeps running in the background: that is
                    // the no-switching flow. The host checks real frames and
                    // fails with "bg-mic" if iOS stopped feeding the tap, so
                    // nothing hangs waiting for a microphone that is gone.
                    AurinkBridge.diag("app.rec", "backgrounded mid-take, keeping keyboard take")
                } else {
                    // The app's own take: leaving means no .stop can arrive, so
                    // end it here and publish - never cancel.
                    model.stop(reason: "app left foreground")
                }
            }
        }
        .onChange(of: SettingsStore.shared.silenceAutoStop) { _, _ in
            model.applySilenceSettings(SettingsStore.shared)
        }
        .onChange(of: SettingsStore.shared.silenceStopSeconds) { _, _ in
            model.applySilenceSettings(SettingsStore.shared)
        }
        .onOpenURL { url in
            if let pairing = LinkPairing.parse(url) { PhoneLinkClient.shared.connect(pairing) }
            else {
                // The keyboard handed over a take (iOS will not let it open the
                // mic in the background). Show the recording screen so it is
                // obvious the microphone now belongs to the app.
                tab = .record
                if let host = keyboardHost {
                    host.handle(url: url)
                } else {
                    // Cold launch: `.task` is still wiring the host up.
                    pendingDictationURL = url
                }
            }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView(onFinish: { showOnboarding = false })
        }
        .sheet(isPresented: $showResult) {
            ResultSheet(onClose: { showResult = false })
                .presentationDetents([.large])
        }
        .fullScreenCover(isPresented: $showKeyboard) {
            KeyboardPreview(onClose: { showKeyboard = false })
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    Text(t.title).font(AFont.sans(10.5, t == tab ? .bold : .regular)).tracking(3)
                        .frame(maxWidth: .infinity).padding(.top, 13).padding(.bottom, 8)
                        .foregroundStyle(t == tab ? Palette.ink : Palette.grey)
                        .overlay(alignment: .top) { if t == tab { Rectangle().fill(Palette.ink).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Palette.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { InkRule() }
    }
}

struct RecordTab: View {
    var model: RecorderModel
    /// Set once the app is running. When the keyboard started this take, the app's
    /// own stop must go through the bridge, or the text never reaches the cursor.
    var keyboardHost: KeyboardSessionHost?
    var onStop: () -> Void
    @State private var ring = false
    /// True when this tab started the take in flight. The app can end a take on
    /// its own (trailing silence, the 120 s ceiling); that result must reach the
    /// result sheet too, not just the ones ended by a second tap. Takes started
    /// elsewhere (the keyboard bridge) do not steal the screen.
    @State private var startedHere = false

    /// Guidance for takes driven by the keyboard. iOS has no API to switch
    /// back to the previous app programmatically - the status-bar back chevron
    /// is the only way - so the copy only tells the user what to tap, it never
    /// promises the app will return by itself.
    private var recordCaption: String {
        let driving = keyboardHost?.isDrivingSession == true
        if model.isRecording {
            return driving ? "說完按停止 · 再點左上角 ◀ 返回原 App" : "再按一次,自動潤飾"
        }
        if keyboardHost?.lastReadyText != nil {
            return "已複製 · 點左上角 ◀ 返回就貼上"
        }
        return "輕點開始說話"
    }

    var body: some View {
        VStack(spacing: 0) {
            RecordingScreen(model: model, hint: "", showsInkBand: false)
            Button {
                if model.isRecording {
                    startedHere = false
                    if let host = keyboardHost, host.isDrivingSession {
                        // Finish through the bridge: the keyboard is waiting for
                        // this session's text, and `model.stop()` alone would
                        // never publish it.
                        host.finishActiveSession()
                    } else {
                        model.stop()
                    }
                    onStop()
                } else { startedHere = true; model.start() }
            } label: {
                ZStack {
                    if model.isRecording {
                        Circle().stroke(Palette.ink.opacity(0.35), lineWidth: 1).frame(width: 118, height: 118)
                            .scaleEffect(ring ? 1.18 : 0.85).opacity(ring ? 0 : 0.5)
                            .animation(.easeOut(duration: 2.2).repeatForever(autoreverses: false), value: ring)
                    }
                    Circle().stroke(Palette.ink, lineWidth: 2).frame(width: 96, height: 96)
                    Circle().fill(model.isRecording ? Palette.ink : Color.clear).frame(width: 96, height: 96)
                    Image(systemName: model.isRecording ? "stop.fill" : "mic")
                        .font(.system(size: 32)).foregroundStyle(model.isRecording ? Color.white : Palette.ink)
                }
                .frame(width: 130, height: 130)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isRecording ? "停止並潤飾" : "開始錄音")
            .onAppear { ring = true }
            Text(recordCaption)
                .font(AFont.sans(11)).tracking(4).foregroundStyle(Palette.grey).padding(.top, 6).padding(.bottom, 8)
            if let host = keyboardHost, let text = host.lastReadyText, !text.isEmpty, !model.isRecording {
                Button {
                    Clipboard.set(text)
                    #if os(iOS)
                    let gen = UINotificationFeedbackGenerator()
                    gen.notificationOccurred(.success)
                    #endif
                } label: {
                    VStack(spacing: 3) {
                        Text("已複製到剪貼簿")
                            .font(AFont.sans(13, .semibold)).tracking(2)
                        Text("點左上角 ◀ 返回上一個 App 貼上")
                            .font(AFont.sans(11)).tracking(1)
                            .foregroundStyle(Color.white.opacity(0.85))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11).padding(.horizontal, 14)
                    .background(Palette.ink)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16).padding(.bottom, 10)
            }
            InkRule()
            InkWave(height: 44).padding(.horizontal, 2)
        }
        .onChange(of: SettingsStore.shared.standby) { _, on in
            #if os(iOS)
            if on { StandbyAudio.shared.start() } else { StandbyAudio.shared.stop() }
            #endif
        }
        .onChange(of: model.lastResult?.id) { _, id in
            guard id != nil, startedHere else { return }
            startedHere = false
            onStop()
        }
    }
}

struct ResultSheet: View {
    var onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("潤飾完成").font(AFont.serif(22))
                Spacer()
                Button("完成", action: onClose).buttonStyle(.plain)
                    .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
            }
            .padding(.top, 24)
            ResultScreen(model: AurinkPipeline.shared.polish, onAction: { _ in onClose() })
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 22)
        .background(Palette.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
    }
}

/// Shows the keyboard extension the way it appears above a text field. It is a mic and a record state, nothing else.
struct KeyboardPreview: View {
    var onClose: () -> Void
    @State private var text = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                MonoCaption(text: "鍵盤預覽 · KEYBOARD", tracking: 2)
                Spacer()
                Button("關閉", action: onClose).buttonStyle(.plain)
                    .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.ink)
            }
            .padding(22)
            Text("說完的文字會落在游標上。這個鍵盤只有麥克風與錄音。")
                .font(AFont.serif(19, .semibold)).lineSpacing(8)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22)
            Spacer()
            KeyboardBarView(showsGlobe: false)
        }
        .background(Palette.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
    }
}

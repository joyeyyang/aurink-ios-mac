import Foundation
#if os(iOS)
import UIKit
#endif

/// A dictation failure the bridge can classify. `code` is the part the keyboard
/// acts on (e.g. fall back to recording inside the app); `errorDescription` is
/// the part the user reads.
struct DictationError: LocalizedError {
    let errorDescription: String?
    var code: String? = nil

    init(errorDescription: String?, code: String? = nil) {
        self.errorDescription = errorDescription
        self.code = code
    }
}

/// What the app must provide so the keyboard can drive dictation.
/// Slice A (audio + ASR) / slice B (polish) implement this and hand it to `KeyboardSessionHost`.
/// Slice C does not touch RecorderModel.
@MainActor
protocol DictationSessionDriver: AnyObject {
    /// Start capturing audio. Throws if the mic is unavailable or permission is missing.
    func startDictation() async throws
    /// Stop capturing and return the final (polished) text. `reason` goes to
    /// the diagnostics log ("" = the user pressed stop, e.g. "app left
    /// foreground" = the app decided).
    func stopDictation(reason: String) async throws -> String
    /// Abort without producing text.
    func cancelDictation()
    /// Raw ASR text and duration of the most recent take, so the host can
    /// write history (and mark failures) with what was actually said.
    var lastTake: (raw: String, duration: TimeInterval) { get }
    /// Frames delivered by the current take, -1 when nothing is capturing.
    /// Used to prove a background take is really receiving audio.
    var capturedFrames: Int { get }
    /// Fires when a take started for the keyboard ended on its own (trailing
    /// silence, duration ceiling) - there is no `.stop` command to answer, so
    /// the host publishes the text before the keyboard ever asks.
    var onTakeEnded: ((String) -> Void)? { get set }
}

/// App side of the keyboard bridge. Listens for keyboard commands over Darwin notifications,
/// drives the `DictationSessionDriver`, and publishes state/text to the App Group.
@MainActor
final class KeyboardSessionHost {
    /// Strong on purpose. The host is the only owner: `RootView` builds the
    /// adapter inline and hands it over, so a weak reference was deallocated
    /// immediately and every keyboard command was silently dropped - the
    /// keyboard spun until its 12 s timeout and said "Aurink 沒有回應" even
    /// though the app was running.
    private let driver: DictationSessionDriver
    private var commandObserver: DarwinNotifier?
    private var keyboardObserver: DarwinNotifier?
    private var lastPrewarm: Date = .distantPast
    private var heartbeat: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var activeSession: String = ""
    private var beginning = false
    private var lastHandled: Date = .distantPast
    /// Text of the last take published for the keyboard, so the app's record
    /// tab can tell the user to go back and paste. Cleared when a new take starts.
    private(set) var lastReadyText: String?
    /// Cancels the 75 s stop watchdog when a stop finishes on its own.
    private var stopWatchdog: Task<Void, Never>?

    init(driver: DictationSessionDriver) {
        self.driver = driver
    }

    /// Call once when the app is running (e.g. in the App's `init`/`onAppear`).
    func activate() {
        guard commandObserver == nil else { return }
        commandObserver = DarwinNotifier(name: AurinkBridge.Note.commandIssued) { [weak self] in
            Task { @MainActor in await self?.handlePendingCommand() }
        }
        keyboardObserver = DarwinNotifier(name: AurinkBridge.Note.keyboardActive) { [weak self] in
            Task { @MainActor in self?.prewarmIfDue() }
        }
        // A command issued while the app was unreachable (the keyboard cannot
        // reliably open its app on modern iOS) sits in the App Group unread:
        // the Darwin note fired before we existed. Pick it up now - the 30 s
        // staleness guard in handlePendingCommand drops anything older.
        handleQueuedCommandIfAny()
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                AurinkBridge.beat()
                // Also poll for commands: Darwin notifications can be missed when
                // the app is backgrounded/suspended. The App Group write is
                // persistent, so polling catches anything the notification didn't.
                await self?.handlePendingCommand()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                _ = self
            }
        }
        driver.onTakeEnded = { [weak self] text in
            guard let self, !self.activeSession.isEmpty else { return }
            let id = self.activeSession
            self.refresh?.cancel()
            // A take that ended by itself with nothing recognised is a failure,
            // not a result: publishing an empty "ready" made the keyboard drop
            // silently back to idle as if the user had never spoken.
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.fail(sessionID: id, message: "沒有收到聲音，請再說一次")
                return
            }
            self.activeSession = ""
            AurinkBridge.diag("app.rec", "ended itself, chars=\(text.count)")
            self.publish(text, sessionID: id)
        }
        AurinkBridge.diag("app.activate", "host ready build=diag3")
        // Clean up any session left over from a previous run of the app.
        let snap = AurinkBridge.readSnapshot()
        if snap.state == .recording || snap.state == .processing || snap.state == .launching {
            AurinkBridge.updateSnapshot { $0.state = .idle; $0.text = nil }
        }
    }

    /// Re-check for a command queued while the app was not listening. Called
    /// on activate and when the app returns to the foreground: when the user
    /// opens Aurink by hand within the staleness window after tapping the
    /// keyboard mic, the take they asked for starts on its own.
    func handleQueuedCommandIfAny() {
        Task { [weak self] in await self?.handlePendingCommand() }
    }

    func deactivate() {
        heartbeat?.cancel(); heartbeat = nil
        stopWatchdog?.cancel(); stopWatchdog = nil
        refresh?.cancel(); refresh = nil
        commandObserver = nil
        keyboardObserver = nil
    }

    /// The keyboard just appeared. A live app is about to be asked to record,
    /// so warm the ASR engine now and the first tap skips the multi-second
    /// model load in 準備中. Throttled: the keyboard posts on every appearance
    /// and even a warm load maps the whole model.
    private func prewarmIfDue() {
        #if !AURINK_KEYBOARD
        guard Date().timeIntervalSince(lastPrewarm) > 300 else { return }
        lastPrewarm = Date()
        AurinkBridge.diag("app.prewarm", "keyboard shown")
        ASREngineFactory.prewarm(models: ModelManager.shared.asrDirectory)
        #endif
    }

    /// Handle `aurink://dictate?session=...` opened by the keyboard.
    func handle(url: URL) {
        guard let id = AurinkBridge.sessionID(from: url) else { return }
        // The keyboard leaves a handoff *and* tries this URL. Whichever path
        // gets here first must consume the other, or the next activation would
        // find the same request and start a second take for one tap.
        if AurinkBridge.readHandoff()?.sessionID == id { AurinkBridge.clearHandoff() }
        Task { await begin(sessionID: id) }
    }

    /// The keyboard cannot open this app, so it leaves the request in the App
    /// Group and the user brings the app forward. Start that take here; there is
    /// no URL to react to in that path. Returns true when a request was found.
    @discardableResult
    func beginPendingHandoff() -> Bool {
        #if os(iOS) && !AURINK_KEYBOARD
        // Bringing Aurink forward is what makes the microphone legal. Consuming
        // the request a moment before the scene is active started a take whose
        // engine ran but delivered no audio (peak 0.01, ASR 0 chars); wait for
        // the scene-phase change, which calls this again.
        guard UIApplication.shared.applicationState != .background else {
            AurinkBridge.diag("app.handoff", "deferred, app still in background")
            return false
        }
        #endif
        guard activeSession.isEmpty, !beginning, let handoff = AurinkBridge.readHandoff() else { return false }
        AurinkBridge.clearHandoff()
        AurinkBridge.diag("app.handoff", "session=\(handoff.sessionID.prefix(8))")
        Task { await begin(sessionID: handoff.sessionID) }
        return true
    }

    private func handlePendingCommand() async {
        guard let env = AurinkBridge.readCommand(), env.issuedAt > lastHandled else { return }
        // A command older than this is left over from a previous run: the app
        // may have been launched by the keyboard minutes later, and acting on a
        // stale "start" would begin recording with nobody pressing anything.
        guard Date().timeIntervalSince(env.issuedAt) < 30 else {
            lastHandled = env.issuedAt
            return
        }
        AurinkBridge.diag("app.cmd", "\(env.command.rawValue) age=\(Int(Date().timeIntervalSince(env.issuedAt)))s poll=\(lastHandled == .distantPast ? "first" : "repeat")")
        lastHandled = env.issuedAt
        switch env.command {
        case .start: await begin(sessionID: env.sessionID)
        case .stop: await finish(sessionID: env.sessionID)
        case .cancel: cancel(sessionID: env.sessionID)
        }
    }

    /// True while a take started by the keyboard is in flight. The app's own
    /// stop button has to end that take through the bridge, or the text would
    /// never reach the keyboard waiting for it.
    var isDrivingSession: Bool { !activeSession.isEmpty }

    func finishActiveSession(reason: String = "") {
        guard !activeSession.isEmpty else { return }
        let id = activeSession
        Task { await finish(sessionID: id, reason: reason) }
    }

    private func begin(sessionID: String) async {
        guard !beginning else { return }
        // A take asked for while the app is in the background is attempted, not
        // refused: that attempt is what makes the keyboard's "no switching"
        // flow possible. `verifyBackgroundTake` decides from real frames a
        // second later, and fails with "bg-mic" so the keyboard can hand over.
        guard activeSession.isEmpty || activeSession == sessionID else {
            AurinkBridge.diag("app.begin", "busy with \(activeSession.prefix(8)), ignoring \(sessionID.prefix(8))")
            return
        }
        // The `/dictate` URL, the scene-phase handoff and a queued command can
        // all name the same session within a second. Starting the recorder twice
        // would leave two takes running on one microphone.
        beginning = true
        defer { beginning = false }
        activeSession = sessionID
        lastReadyText = nil
        let started = Date()
        AurinkBridge.writeSnapshot(.init(state: .launching, sessionID: sessionID, startedAt: started))
        AurinkBridge.diag("app.begin", "session=\(sessionID.prefix(8))")
        do {
            try await driver.startDictation()
            AurinkBridge.diag("app.rec", "started")
            // A backgrounded take is only announced once real frames arrived:
            // iOS can activate the session and feed the tap nothing, and a
            // premature .recording snapshot made the keyboard show 錄音中 for a
            // take that could never have words. Staying at .launching also lets
            // the keyboard's existing "bg-mic while launching" rule hand over
            // by itself instead of asking for a second tap.
            #if os(iOS) && !AURINK_KEYBOARD
            if UIApplication.shared.applicationState == .background {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard activeSession == sessionID else { return }
                let frames = driver.capturedFrames
                if frames <= 0 {
                    AurinkBridge.diag("app.begin", "background take got no frames, handing over")
                    driver.cancelDictation()
                    fail(sessionID: sessionID,
                         message: "iOS 不讓背景 App 錄音，請切到 Aurink 錄音",
                         code: "bg-mic")
                    return
                }
                AurinkBridge.diag("app.begin", "background take is live, frames=\(frames)")
            }
            #endif
            AurinkBridge.writeSnapshot(.init(state: .recording, sessionID: sessionID, startedAt: started))
            keepFresh(sessionID: sessionID, started: started)
        } catch {
            let code = (error as? DictationError)?.code
            AurinkBridge.diag("app.rec", "start failed: \(error.localizedDescription) code=\(code ?? "-")")
            fail(sessionID: sessionID, message: "無法開始錄音:\(error.localizedDescription)", code: code)
        }
    }

    private func finish(sessionID: String, reason: String = "") async {
        guard activeSession == sessionID else {
            AurinkBridge.diag("app.finish", "no such session \(sessionID.prefix(8)) (active=\(activeSession.prefix(8)))")
            return
        }
        refresh?.cancel()
        AurinkBridge.writeSnapshot(.init(state: .processing, sessionID: sessionID))
        // Watchdog: a stop that never returns (the app was suspended mid-polish,
        // or an engine wedged) used to leave the session active forever - the
        // keyboard spun on 整理中 for minutes and every later take in the app
        // was treated as keyboard-owned. Fail the session instead of hanging.
        stopWatchdog?.cancel()
        stopWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000_000)
            guard !Task.isCancelled, let self, self.activeSession == sessionID else { return }
            AurinkBridge.diag("app.finish", "timed out after 75s, failing session")
            self.fail(sessionID: sessionID, message: "整理逾時，請再試一次", code: "timeout")
        }
        do {
            let text = try await driver.stopDictation(reason: reason)
            stopWatchdog?.cancel()
            guard activeSession == sessionID else {
                AurinkBridge.diag("app.finish", "late result dropped (session already ended)")
                return
            }
            AurinkBridge.diag("app.rec", "finished chars=\(text.count)")
            activeSession = ""
            publish(text, sessionID: sessionID)
        } catch {
            stopWatchdog?.cancel()
            guard activeSession == sessionID else {
                AurinkBridge.diag("app.finish", "late failure dropped (session already ended)")
                return
            }
            AurinkBridge.diag("app.rec", "stop failed: \(error.localizedDescription)")
            fail(sessionID: sessionID, message: "辨識失敗:\(error.localizedDescription)")
        }
    }

    /// Publish a finished take for the keyboard, and put the same text on the
    /// clipboard. The user may never return to the keyboard (or the extension
    /// may have been unloaded), and a paste is the one path that always works.
    private func publish(_ text: String, sessionID: String) {
        // History first: this is the one write that is guaranteed to happen
        // while the app is still alive (polish.onRecord may never run when the
        // app is suspended mid-polish), so it owns the keyboard-flow record.
        let take = driver.lastTake
        let rec = HistoryStore.shared.add(text: text, raw: take.raw, kind: .plain, duration: take.duration)
        AurinkBridge.diag("history", "bridge record chars=\(rec?.text.count ?? 0)")
        lastReadyText = text
        AurinkBridge.writeSnapshot(.init(state: .ready, sessionID: sessionID, text: text))
        #if os(iOS)
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        AurinkBridge.diag("app.clip", "copied chars=\(text.count)")
        #endif
    }

    private func cancel(sessionID: String) {
        guard activeSession == sessionID else { return }
        refresh?.cancel()
        stopWatchdog?.cancel()
        driver.cancelDictation()
        activeSession = ""
        AurinkBridge.writeSnapshot(.init(state: .idle, sessionID: sessionID))
    }

    private func fail(sessionID: String, message: String, code: String? = nil) {
        AurinkBridge.diag("app.fail", message)
        refresh?.cancel()
        stopWatchdog?.cancel()
        activeSession = ""
        // A failed take that still heard words is kept as a failed record, so
        // the raw text is not lost.
        let take = driver.lastTake
        if !take.raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            HistoryStore.shared.add(text: take.raw, raw: take.raw, kind: .plain,
                                    duration: take.duration, failed: true)
        }
        AurinkBridge.writeSnapshot(.init(state: .failed, sessionID: sessionID, errorMessage: message, errorCode: code))
    }

    /// Re-stamp the recording snapshot so the keyboard can tell a live session from a dead one.
    private func keepFresh(sessionID: String, started: Date) {
        refresh?.cancel()
        refresh = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { break }
                AurinkBridge.writeSnapshot(.init(state: .recording, sessionID: sessionID, startedAt: started), notify: false)
            }
        }
    }
}

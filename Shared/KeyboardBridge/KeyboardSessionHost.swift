import Foundation

/// What the app must provide so the keyboard can drive dictation.
/// Slice A (audio + ASR) / slice B (polish) implement this and hand it to `KeyboardSessionHost`.
/// Slice C does not touch RecorderModel.
@MainActor
protocol DictationSessionDriver: AnyObject {
    /// Start capturing audio. Throws if the mic is unavailable or permission is missing.
    func startDictation() async throws
    /// Stop capturing and return the final (polished) text.
    func stopDictation() async throws -> String
    /// Abort without producing text.
    func cancelDictation()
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
    private var heartbeat: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var activeSession: String = ""
    private var lastHandled: Date = .distantPast

    init(driver: DictationSessionDriver) {
        self.driver = driver
    }

    /// Call once when the app is running (e.g. in the App's `init`/`onAppear`).
    func activate() {
        guard commandObserver == nil else { return }
        commandObserver = DarwinNotifier(name: AurinkBridge.Note.commandIssued) { [weak self] in
            Task { @MainActor in await self?.handlePendingCommand() }
        }
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                AurinkBridge.beat()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                _ = self
            }
        }
        AurinkBridge.diag("app.activate", "host ready build=diag3")
        // Clean up any session left over from a previous run of the app.
        let snap = AurinkBridge.readSnapshot()
        if snap.state == .recording || snap.state == .processing || snap.state == .launching {
            AurinkBridge.updateSnapshot { $0.state = .idle; $0.text = nil }
        }
    }

    func deactivate() {
        heartbeat?.cancel(); heartbeat = nil
        refresh?.cancel(); refresh = nil
        commandObserver = nil
    }

    /// Handle `aurink://dictate?session=...` opened by the keyboard when the app was not alive.
    func handle(url: URL) {
        guard let id = AurinkBridge.sessionID(from: url) else { return }
        Task { await begin(sessionID: id) }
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
        AurinkBridge.diag("app.cmd", "\(env.command.rawValue) age=\(Int(Date().timeIntervalSince(env.issuedAt)))s")
        lastHandled = env.issuedAt
        switch env.command {
        case .start: await begin(sessionID: env.sessionID)
        case .stop: await finish(sessionID: env.sessionID)
        case .cancel: cancel(sessionID: env.sessionID)
        }
    }

    private func begin(sessionID: String) async {
        guard activeSession.isEmpty || activeSession == sessionID else {
            AurinkBridge.diag("app.begin", "busy with \(activeSession.prefix(8)), ignoring \(sessionID.prefix(8))")
            return
        }
        activeSession = sessionID
        let started = Date()
        AurinkBridge.writeSnapshot(.init(state: .launching, sessionID: sessionID, startedAt: started))
        AurinkBridge.diag("app.begin", "session=\(sessionID.prefix(8))")
        do {
            try await driver.startDictation()
            AurinkBridge.diag("app.rec", "started")
            AurinkBridge.writeSnapshot(.init(state: .recording, sessionID: sessionID, startedAt: started))
            keepFresh(sessionID: sessionID, started: started)
        } catch {
            AurinkBridge.diag("app.rec", "start failed: \(error.localizedDescription)")
            fail(sessionID: sessionID, message: "無法開始錄音:\(error.localizedDescription)")
        }
    }

    private func finish(sessionID: String) async {
        guard activeSession == sessionID else {
            AurinkBridge.diag("app.finish", "no such session \(sessionID.prefix(8)) (active=\(activeSession.prefix(8)))")
            return
        }
        refresh?.cancel()
        AurinkBridge.writeSnapshot(.init(state: .processing, sessionID: sessionID))
        do {
            let text = try await driver.stopDictation()
            AurinkBridge.diag("app.rec", "finished chars=\(text.count)")
            activeSession = ""
            AurinkBridge.writeSnapshot(.init(state: .ready, sessionID: sessionID, text: text))
        } catch {
            AurinkBridge.diag("app.rec", "stop failed: \(error.localizedDescription)")
            fail(sessionID: sessionID, message: "辨識失敗:\(error.localizedDescription)")
        }
    }

    private func cancel(sessionID: String) {
        guard activeSession == sessionID else { return }
        refresh?.cancel()
        driver.cancelDictation()
        activeSession = ""
        AurinkBridge.writeSnapshot(.init(state: .idle, sessionID: sessionID))
    }

    private func fail(sessionID: String, message: String) {
        AurinkBridge.diag("app.fail", message)
        refresh?.cancel()
        activeSession = ""
        AurinkBridge.writeSnapshot(.init(state: .failed, sessionID: sessionID, errorMessage: message))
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

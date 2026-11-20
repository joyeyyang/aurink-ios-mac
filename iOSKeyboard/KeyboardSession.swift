import UIKit
import SwiftUI

/// Keyboard side of the bridge. Owns the state machine behind the mic button and inserts the result.
@MainActor
final class KeyboardSession: ObservableObject {
    @Published var state: AurinkBridge.SessionState = .idle
    @Published var message: String? = nil
    @Published var elapsed: TimeInterval = 0
    @Published var hasFullAccess: Bool = false

    /// Injected by the view controller.
    var insert: (String) -> Void = { _ in }
    /// Best-effort only: iOS 26 accepts the responder `openURL:` call and does
    /// nothing, so the flow never depends on it.
    var openURL: (URL) -> Bool = { _ in false }

    private var sessionID = ""
    private var observer: DarwinNotifier?
    private var clock: Timer?
    private var poll: Timer?
    private var launchTimeout: Task<Void, Never>?

    func attach() {
        // Tell the app the keyboard is on screen; if it is alive it prewarms
        // ASR now, so the first tap does not pay the model load in 準備中.
        DarwinNotifier.post(AurinkBridge.Note.keyboardActive)
        guard observer == nil else { refresh(); return }
        observer = DarwinNotifier(name: AurinkBridge.Note.snapshotChanged) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        // The app cannot post a notification while iOS has it suspended, so a
        // take that ended (or a polish that never returned) would leave the
        // keyboard showing 錄音中/整理中 forever. Poll the snapshot while the
        // keyboard is up: this is the only way out of that state. `.common`
        // mode so the timer keeps firing while the user touches the keyboard.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
        refresh()
    }

    func detach() {
        clock?.invalidate(); clock = nil
        poll?.invalidate(); poll = nil
        launchTimeout?.cancel()
    }

    func tapMic() {
        let snap = AurinkBridge.readSnapshot()
        AurinkBridge.diag("kb.tap", "state=\(state.rawValue) fullAccess=\(hasFullAccess) appAlive=\(AurinkBridge.appIsAlive()) snap=\(snap.state.rawValue)")
        guard hasFullAccess else {
            message = "請在 設定 > 鍵盤 > Aurink 開啟「允許完整取用」"
            return
        }
        switch state {
        case .idle, .failed, .ready:
            startNewSession()
        case .launching:
            // Second tap while waiting: cancel.
            AurinkBridge.send(.cancel, sessionID: sessionID)
            state = .idle; message = nil
        case .recording:
            AurinkBridge.send(.stop, sessionID: sessionID)
            state = .processing; message = nil
        case .processing:
            break
        }
    }

    private func startNewSession() {
        sessionID = UUID().uuidString
        message = nil
        elapsed = 0
        state = .launching
        if AurinkBridge.appIsForeground() {
            // Aurink is the app on screen, so the mic is legal here: drive it
            // directly and let the snapshot report progress.
            AurinkBridge.diag("kb.start", "app foreground, command sent")
            AurinkBridge.send(.start, sessionID: sessionID)
            launchTimeout?.cancel()
            launchTimeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, !Task.isCancelled, self.state == .launching else { return }
                self.state = .failed
                self.message = "Aurink 沒有回應，請再按一次"
            }
            return
        }
        // The app is alive but in the background. Ask it to record anyway: an
        // app holding the `audio` background mode with an armed session can be
        // fed the microphone, and when it is, the take never leaves this
        // keyboard - no app switch, no notification. The app proves it with
        // real frames a second in and fails with "bg-mic" if iOS refused, so a
        // silent take is never published.
        if AurinkBridge.appIsAlive() {
            AurinkBridge.diag("kb.start", "app alive in background, command sent")
            AurinkBridge.send(.start, sessionID: sessionID)
            launchTimeout?.cancel()
            launchTimeout = Task { [weak self] in
                // A suspended app never hears the Darwin note. Four seconds is
                // long enough for a live one to open the mic; after that the
                // handoff is the only path left.
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self, !Task.isCancelled, self.state == .launching else { return }
                AurinkBridge.diag("kb.start", "no answer in background, handoff")
                self.handOffToApp()
            }
            return
        }
        // Not running at all: iOS gives a keyboard neither the mic nor the right
        // to open its app, so leave the request for the app and say what to do.
        AurinkBridge.diag("kb.start", "app not running, handoff")
        handOffToApp()
    }

    /// iOS gives a keyboard neither the mic nor the right to open its app, so
    /// leave a request that Aurink picks up the moment it is on screen, and say
    /// exactly what to do. No pretending that the app was opened.
    private func handOffToApp() {
        let id = UUID().uuidString
        sessionID = id
        AurinkBridge.writeHandoff(sessionID: id)
        AurinkBridge.diag("kb.handoff", "session=\(id.prefix(8))")
        elapsed = 0
        state = .launching
        message = "點下面的通知或切到 Aurink，它會自己開始錄音；說完回來就會貼上文字"
        // Best effort: on some builds the responder accepts this URL, on others
        // it reports success and does nothing. Never load-bearing.
        if let url = AurinkBridge.dictationURL(sessionID: id) { _ = openURL(url) }
        requestHandoffNotification(sessionID: id)
        launchTimeout?.cancel()
        launchTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard let self, !Task.isCancelled, self.state == .launching else { return }
            self.state = .failed
            self.message = "還沒開始錄音。請開啟 Aurink，它會自己開始"
        }
    }

    /// A local notification is the one tap that brings the app forward from any
    /// app. It only appears when the user granted notifications to Aurink; the
    /// manual instruction above covers the rest.
    private func requestHandoffNotification(sessionID id: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            let allowed = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            guard allowed else {
                // No banner is coming, so do not tell the user to tap one.
                Task { @MainActor in
                    guard let self, self.sessionID == id, self.state == .launching else { return }
                    self.message = "切到 Aurink，它會自己開始錄音；說完回來文字會貼上"
                }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Aurink 聽筆"
            content.body = "點一下開始錄音"
            content.userInfo = ["session": id]
            content.sound = nil
            let request = UNNotificationRequest(
                identifier: "aurink.handoff.\(id)", content: content, trigger: nil)
            center.add(request) { error in
                AurinkBridge.diag("kb.notify", error == nil ? "scheduled" : "failed \(error!.localizedDescription)")
            }
        }
    }

    /// Re-read the shared snapshot and react.
    func refresh() {
        let snap = AurinkBridge.readSnapshot()
        // The extension may have been unloaded while Aurink recorded. Adopt the
        // take that is running so the second tap stops it instead of being lost.
        if sessionID.isEmpty, snap.state == .recording || snap.state == .processing {
            sessionID = snap.sessionID
        }
        guard snap.sessionID == sessionID || sessionID.isEmpty else { return }
        // 整理中 needs its own deadline. Polish runs in the app; if iOS suspends
        // it half-way the snapshot never changes again and no notification ever
        // arrives, so the generic 90 s staleness check is far too slow to be
        // useful here. After this the user can simply press the mic again.
        if snap.state == .processing, Date().timeIntervalSince(snap.updatedAt) > 35 {
            if state != .failed {
                AurinkBridge.diag("kb.snap", "processing timed out")
                stopClock()
                state = .failed
                message = "整理太久（Aurink 可能被系統暫停），請再按一次麥克風"
                AurinkBridge.send(.cancel, sessionID: sessionID)
            }
            return
        }
        if AurinkBridge.isStale(snap) {
            if state != .idle { state = .failed; message = "Aurink 已停止,請重試" }
            return
        }
        switch snap.state {
        case .recording:
            launchTimeout?.cancel()
            if state != .recording { AurinkBridge.diag("kb.snap", "recording"); message = nil; startClock(from: snap.startedAt ?? Date()) }
            state = .recording
        case .processing:
            stopClock(); state = .processing
        case .ready:
            stopClock()
            if !snap.consumed, let text = snap.text, !text.isEmpty {
                AurinkBridge.diag("kb.insert", "chars=\(text.count)")
                insert(text)
                AurinkBridge.updateSnapshot { $0.consumed = true }
            }
            state = .idle; message = nil
        case .failed:
            AurinkBridge.diag("kb.snap", "failed: \(snap.errorMessage ?? "-") code=\(snap.errorCode ?? "-")")
            stopClock()
            if snap.errorCode == "bg-mic", state == .launching {
                // Only a tap can start a handoff. Reacting to every failed
                // snapshot made each keyboard reload re-open the app: an
                // endless loop.
                handOffToApp()
                return
            }
            state = .failed; message = snap.errorMessage ?? "出了點問題"
        case .idle:
            if state == .recording || state == .processing { stopClock(); state = .idle }
        case .launching:
            break
        }
    }

    private func startClock(from start: Date) {
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.elapsed = Date().timeIntervalSince(start) }
        }
    }

    private func stopClock() { clock?.invalidate(); clock = nil }
}

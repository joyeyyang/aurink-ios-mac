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
    /// Returns true when the URL was handed to a responder that accepts it.
    /// Keyboard extensions may be denied, which the caller must not present as
    /// "已開啟 App".
    var openURL: (URL) -> Bool = { _ in false }

    private var sessionID = ""
    private var observer: DarwinNotifier?
    private var clock: Timer?
    private var launchTimeout: Task<Void, Never>?

    func attach() {
        // Tell the app the keyboard is on screen; if it is alive it prewarms
        // ASR now, so the first tap does not pay the model load in 準備中.
        DarwinNotifier.post(AurinkBridge.Note.keyboardActive)
        guard observer == nil else { refresh(); return }
        observer = DarwinNotifier(name: AurinkBridge.Note.snapshotChanged) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func detach() {
        clock?.invalidate(); clock = nil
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
        if AurinkBridge.appIsAlive() {
            AurinkBridge.diag("kb.start", "app alive, command sent")
            AurinkBridge.send(.start, sessionID: sessionID)
        } else if let url = AurinkBridge.dictationURL(sessionID: sessionID) {
            AurinkBridge.diag("kb.start", "app NOT alive, opening URL")
            // The app is either force-quit or standby is off. Opening it is a
            // one-time recovery: once it has run with standby on, every later
            // session records in the background and nothing switches apps.
            message = "正在開啟 Aurink。之後只要背景待命開著,就能在鍵盤直接錄音"
            _ = openURL(url)
        }
        launchTimeout?.cancel()
        launchTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled, self.state == .launching else { return }
            self.state = .failed
            self.message = "Aurink 沒有回應。請先開啟 App 一次,並在設定開啟「背景待命」"
        }
    }

    /// iOS refused the microphone because the app was in the background. Re-issue
    /// the take as an app-launched session instead of failing: the app records in
    /// the foreground, the text comes back to this keyboard when the user returns.
    private func fallBackToAppRecording() {
        guard let url = AurinkBridge.dictationURL(sessionID: UUID().uuidString) else {
            state = .failed; message = "無法開啟 Aurink,請手動開啟 App 後再試"
            return
        }
        sessionID = AurinkBridge.sessionID(from: url) ?? ""
        AurinkBridge.diag("kb.fallback", "bg-mic, opening app session=\(sessionID.prefix(8))")
        elapsed = 0
        state = .launching
        let opened = openURL(url)
        message = opened
            ? "iOS 只能在 Aurink 前景錄音。已開啟 App,說完按停止,回來就會貼上文字"
            : "iOS 只能讓 App 在前景用麥克風。請開啟 Aurink 按麥克風,說完回來就會貼上文字"
        if !opened { state = .failed }
        launchTimeout?.cancel()
        launchTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled, self.state == .launching else { return }
            self.state = .failed
            self.message = "Aurink 沒有開始錄音。請開啟 App 後,按麥克風再試一次"
        }
    }

    /// Re-read the shared snapshot and react.
    func refresh() {
        let snap = AurinkBridge.readSnapshot()
        guard snap.sessionID == sessionID || sessionID.isEmpty else { return }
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
            if snap.errorCode == "bg-mic" {
                // iOS only opens the microphone for a foreground app. Rather than
                // fail the take, hand it to the app: open it with this session and
                // let it record, then insert the text when the user comes back.
                fallBackToAppRecording()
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

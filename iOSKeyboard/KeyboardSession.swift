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
    var openURL: (URL) -> Void = { _ in }

    private var sessionID = ""
    private var observer: DarwinNotifier?
    private var clock: Timer?
    private var launchTimeout: Task<Void, Never>?

    func attach() {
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
            AurinkBridge.send(.start, sessionID: sessionID)
        } else if let url = AurinkBridge.dictationURL(sessionID: sessionID) {
            // The app is not running: bring it to the foreground once; it records, then we return.
            message = "正在開啟 Aurink,錄音開始後請回到原本的 App"
            openURL(url)
        }
        launchTimeout?.cancel()
        launchTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled, self.state == .launching else { return }
            self.state = .failed
            self.message = "Aurink 沒有回應,請先打開 App 一次"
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
            if state != .recording { message = nil; startClock(from: snap.startedAt ?? Date()) }
            state = .recording
        case .processing:
            stopClock(); state = .processing
        case .ready:
            stopClock()
            if !snap.consumed, let text = snap.text, !text.isEmpty {
                insert(text)
                AurinkBridge.updateSnapshot { $0.consumed = true }
            }
            state = .idle; message = nil
        case .failed:
            stopClock(); state = .failed; message = snap.errorMessage ?? "出了點問題"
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

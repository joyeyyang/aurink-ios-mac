import SwiftUI
import Observation

/// UI-only stand-in for the recorder: a clock that ticks while "recording".
/// There is no audio, ASR or LLM here.
@MainActor @Observable
final class RecorderModel {
    var isRecording = false
    var elapsed: TimeInterval = 0
    private var ticker: Task<Void, Never>?

    func toggle() { isRecording ? stop() : start() }

    func start() {
        elapsed = 0
        isRecording = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                self?.elapsed += 0.1
            }
        }
    }

    func stop() {
        isRecording = false
        ticker?.cancel()
        ticker = nil
    }
}

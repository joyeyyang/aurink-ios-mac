import Foundation

/// Connects the keyboard bridge to the live recorder. `polish` is slice B's entry point
/// (raw ASR text in, final text out); pass `{ $0 }` to insert the raw transcript.
@MainActor
final class RecordingDriverAdapter: DictationSessionDriver {
    private let recorder: RecordingControlling
    private let polish: (String) async -> String
    private var waiter: CheckedContinuation<String, Error>?
    private var previousOnResult: ((RecordingResult) -> Void)?

    struct DictationError: LocalizedError {
        let errorDescription: String?
    }

    init(recorder: RecordingControlling, polish: @escaping (String) async -> String = { $0 }) {
        self.recorder = recorder
        self.polish = polish
    }

    func startDictation() async throws {
        previousOnResult = recorder.onResult
        recorder.onResult = { [weak self] result in
            guard let self else { return }
            self.previousOnResult?(result)   // keep slice B/E's normal pipeline running
            guard let cont = self.waiter else { return }
            self.waiter = nil
            let text = result.rawText
            Task { @MainActor in cont.resume(returning: await self.polish(text)) }
        }
        recorder.start()
        // Wait for .preparing to resolve into .recording or .failed.
        for _ in 0..<50 {
            switch recorder.phase {
            case .recording: return
            case .failed(let m): throw DictationError(errorDescription: m)
            default: try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        throw DictationError(errorDescription: "麥克風沒有啟動")
    }

    func stopDictation() async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            waiter = cont
            recorder.stop()
        }
    }

    func cancelDictation() {
        waiter?.resume(throwing: DictationError(errorDescription: "已取消"))
        waiter = nil
        recorder.cancel()
        recorder.onResult = previousOnResult
    }
}

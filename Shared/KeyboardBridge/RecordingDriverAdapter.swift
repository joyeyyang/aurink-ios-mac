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
        AurinkBridge.diag("drv.start", "requested")
        // Wait for .preparing to resolve into .recording or .failed. A cold start
        // (first take after a relaunch) loads whisper before opening the mic, so
        // this is seconds, not milliseconds; the keyboard shows "準備中" meanwhile.
        for _ in 0..<150 {
            switch recorder.phase {
            case .recording:
                AurinkBridge.diag("drv.start", "recording")
                return
            case .failed(let m):
                throw DictationError(errorDescription: Self.actionable(m))
            default: try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        throw DictationError(errorDescription: "麥克風沒有啟動,請再按一次")
    }

    func stopDictation() async throws -> String {
        // The user can hit stop while the engine is still preparing. Dropping the
        // take there left the keyboard spinning forever (nothing ever resumed
        // the continuation), so give preparation a moment to finish first.
        if recorder.phase != .recording {
            for _ in 0..<40 {
                switch recorder.phase {
                case .recording: break
                case .failed(let m): throw DictationError(errorDescription: Self.actionable(m))
                default: try await Task.sleep(nanoseconds: 100_000_000); continue
                }
                break
            }
        }
        guard recorder.phase == .recording else {
            recorder.cancel()
            AurinkBridge.diag("drv.stop", "not recording, cancelled")
            throw DictationError(errorDescription: "還沒開始錄音,請再說一次")
        }

        let text: String = try await withCheckedThrowingContinuation { cont in
            waiter = cont
            recorder.stop()
            AurinkBridge.diag("drv.stop", "stop requested")
            // Never leave the keyboard waiting on a take that will not finish
            // (decode stuck, model unloaded underneath us).
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, let pending = self.waiter else { return }
                self.waiter = nil
                AurinkBridge.diag("drv.stop", "timed out waiting for transcript")
                pending.resume(throwing: DictationError(errorDescription: "辨識逾時,請再試一次"))
            }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw DictationError(errorDescription: "沒有收到聲音,請再說一次(若一直如此,請先開啟 Aurink App 一次)")
        }
        return text
    }

    /// The audio session errors are precise but unreadable, and one of them has
    /// an obvious next step. Never invent a different failure, just say what the
    /// user can do about this one.
    private static func actionable(_ message: String) -> String {
        // 560557684 is '!act': iOS refused to activate an input session for an
        // app that is in the background.
        if message.contains("560557684") {
            return "iOS 只能在 Aurink 前景開啟麥克風,鍵盤無法在背景錄音。請開 Aurink 錄音後貼上文字"
        }
        return message
    }

    func cancelDictation() {
        waiter?.resume(throwing: DictationError(errorDescription: "已取消"))
        waiter = nil
        recorder.cancel()
        recorder.onResult = previousOnResult
        AurinkBridge.diag("drv.cancel", "")
    }
}

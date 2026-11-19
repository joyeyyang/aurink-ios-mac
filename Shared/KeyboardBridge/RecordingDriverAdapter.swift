import Foundation
#if os(iOS) && !AURINK_KEYBOARD
import UIKit
#endif

/// Connects the keyboard bridge to the live recorder. `polish` is slice B's entry point
/// (raw ASR text in, final text out); pass `{ $0 }` to insert the raw transcript.
@MainActor
final class RecordingDriverAdapter: DictationSessionDriver {
    private let recorder: RecordingControlling
    private let polish: (String) async -> String
    private var waiter: CheckedContinuation<String, Error>?
    private var previousOnResult: ((RecordingResult) -> Void)?
    /// True between `startDictation` and its stop/cancel: a result arriving with
    /// no waiter then means the take ended by itself.
    private var bridgeTake = false
    var onTakeEnded: ((String) -> Void)?

    init(recorder: RecordingControlling, polish: @escaping (String) async -> String = { $0 }) {
        self.recorder = recorder
        self.polish = polish
    }

    var lastTake: (raw: String, duration: TimeInterval) {
        (recorder.lastResult?.rawText ?? "", recorder.lastResult?.duration ?? 0)
    }

    func startDictation() async throws {
        // The host writes the history entry for bridge takes (it is the write
        // that is guaranteed to run), so the normal polish.onRecord path must
        // not write a second one.
        AurinkPipeline.shared.historySuppressed = true
        previousOnResult = recorder.onResult
        recorder.onResult = { [weak self] result in
            guard let self else { return }
            self.previousOnResult?(result)   // keep slice B/E's normal pipeline running
            let raw = result.rawText
            if let cont = self.waiter {
                self.waiter = nil
                self.bridgeTake = false
                Task { @MainActor in cont.resume(returning: await self.polish(raw)) }
                return
            }
            // No stop was requested: the take ended on its own (trailing
            // silence). Publish it instead of leaving the keyboard waiting on a
            // session that is already over.
            guard self.bridgeTake else { return }
            self.bridgeTake = false
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onTakeEnded?(await self.polish(raw))
            }
        }
        bridgeTake = true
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
                bridgeTake = false
                throw Self.failure(m)
            default: try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        bridgeTake = false
        throw DictationError(errorDescription: "麥克風沒有啟動,請再按一次")
    }

    func stopDictation(reason: String) async throws -> String {
        // The user can hit stop while the engine is still preparing. Dropping the
        // take there left the keyboard spinning forever (nothing ever resumed
        // the continuation), so give preparation a moment to finish first.
        if recorder.phase != .recording {
            for _ in 0..<40 {
                switch recorder.phase {
                case .recording: break
                case .failed(let m): throw Self.failure(m)
                default: try await Task.sleep(nanoseconds: 100_000_000); continue
                }
                break
            }
        }
        guard recorder.phase == .recording else {
            bridgeTake = false
            recorder.cancel()
            AurinkBridge.diag("drv.stop", "not recording, cancelled")
            throw DictationError(errorDescription: "還沒開始錄音,請再說一次")
        }

        let text: String = try await withCheckedThrowingContinuation { cont in
            waiter = cont
            recorder.stop(reason: reason)
            AurinkBridge.diag("drv.stop", "stop requested")
            // Never leave the keyboard waiting on a take that will not finish
            // (decode stuck, model unloaded underneath us). A backgrounded
            // finish polishes on the CPU (GPU is refused there), which can
            // take well over 30 s for a 2B model - give it room.
            let timeoutNanos: UInt64 = {
                #if os(iOS) && !AURINK_KEYBOARD
                return UIApplication.shared.applicationState == .active ? 30_000_000_000 : 90_000_000_000
                #else
                return 30_000_000_000
                #endif
            }()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNanos)
                guard let self, let pending = self.waiter else { return }
                self.waiter = nil
                AurinkBridge.diag("drv.stop", "timed out waiting for transcript")
                pending.resume(throwing: DictationError(errorDescription: "辨識逾時,請再試一次"))
            }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw DictationError(errorDescription: "沒有收到聲音,請再說一次")
        }
        return text
    }

    /// The audio session errors are precise but unreadable, and one of them has
    /// an obvious next step. Never invent a different failure: classify this one
    /// so the keyboard can hand the take to the app in the foreground.
    private static func failure(_ message: String) -> DictationError {
        // MicCapture refuses to open the mic at all while the app is
        // backgrounded; its message says so, and the remedy is the handoff.
        if message.contains("背景 App") {
            return DictationError(errorDescription: message, code: "bg-mic")
        }
        // 560557684 is '!act': iOS refused to activate an input session for an
        // app that is in the background.
        if message.contains("560557684") {
            return DictationError(
                errorDescription: "iOS 不允許鍵盤在背景使用麥克風，請在 Aurink 裡錄音",
                code: "bg-mic"
            )
        }
        // 2003329396 is 'what' (kAudioFormatUnspecifiedError): the audio engine
        // has no usable input format. That is what a backgrounded app gets -
        // iOS does not hand a background app a microphone, not even on a
        // session that was armed in the foreground (verified on iOS 26: the
        // armed session still fails with 'what' a few seconds later).
        if message.contains("2003329396") {
            if AurinkBridge.isAppForeground {
                return DictationError(errorDescription: "麥克風沒有可用的聲音格式，請再按一次")
            }
            return DictationError(
                errorDescription: "iOS 不讓背景 App 錄音，請切到 Aurink 錄音",
                code: "bg-mic"
            )
        }
        // Any other failure while the app is in the background has the same
        // remedy: the microphone only exists in the foreground. Classify it so
        // the keyboard hands the take over instead of showing a dead end.
        if !AurinkBridge.isAppForeground {
            return DictationError(
                errorDescription: "iOS 不讓背景 App 用麥克風，請切到 Aurink 錄音",
                code: "bg-mic"
            )
        }
        return DictationError(errorDescription: message)
    }

    func cancelDictation() {
        bridgeTake = false
        waiter?.resume(throwing: DictationError(errorDescription: "已取消"))
        waiter = nil
        recorder.cancel()
        recorder.onResult = previousOnResult
        AurinkBridge.diag("drv.cancel", "")
    }
}

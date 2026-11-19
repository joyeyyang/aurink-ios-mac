import Foundation
import Observation

/// Wires the layers together: recorder -> keyword correction -> keyword hints + polish ->
/// post-check -> history -> result screen. The layers live in PolishModel (correction, hints,
/// post-check, undo) and KeywordLayers.swift; each has its own switch in SettingsStore.
@MainActor @Observable
final class AurinkPipeline {
    static let shared = AurinkPipeline()

    /// The one PolishModel the result screens and the keyboard bridge share.
    /// With llama.cpp linked, the warm GGUF bridge is injected.
    let polish: PolishModel = {
        #if AURINK_LLAMA && !AURINK_KEYBOARD
        return PolishModel(bridge: LlamaCppBridge())
        #else
        return PolishModel()
        #endif
    }()

    /// Called with each take's final text (after polish). The Mac zero-switch
    /// flow uses it to paste at the cursor; unused on iOS.
    var onFinal: ((String) -> Void)?
    @ObservationIgnored private var inflight: Task<String, Never>?

    /// True while a keyboard-bridge take is in flight: `KeyboardSessionHost`
    /// writes the history entry itself (with the raw text) in `publish`, so
    /// `polish.onRecord` must not write a second one for the same take.
    var historySuppressed = false

    /// Call once per recorder, at the app root.
    func attach(_ recorder: RecorderModel) {
        recorder.onResult = { [weak self] result in
            _ = self?.start(result)
        }
        polish.onRecord = { [weak self] record in
            guard self?.historySuppressed != true else { return }
            HistoryStore.shared.add(
                text: record.polished, raw: record.raw, kind: .plain, duration: record.audioDuration
            )
        }
    }

    @discardableResult
    func start(_ result: RecordingResult) -> Task<String, Never> {
        let task = Task { @MainActor in
            await self.polish.polish(raw: result.rawText, audioDuration: result.duration, candidates: result.candidates)
            let final = self.polish.result?.text ?? result.rawText
            self.onFinal?(final)
            #if os(iOS)
            PhoneLinkClient.shared.sendResult(raw: result.rawText, text: final, duration: result.duration)
            #endif
            return final
        }
        inflight = task
        return task
    }

    /// Final text of the take in flight (used by the keyboard bridge). Empty if none.
    func finalText() async -> String {
        guard let task = inflight else { return "" }
        return await task.value
    }
}

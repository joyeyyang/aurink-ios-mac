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

    /// The keyboard bridge, when this process drives one. History ownership
    /// follows the bridge: while a take driven by the keyboard is in flight,
    /// `KeyboardSessionHost` writes the record itself (it is the write that is
    /// guaranteed to run), so this pipeline must not add a second one.
    /// A plain property, not a sticky flag: a bridge take that dies can no
    /// longer silence history for every later take in the app.
    weak var keyboardHost: KeyboardSessionHost?

    /// History record written from the raw transcript as soon as a take ends.
    /// Polish can take seconds and iOS may suspend the app first, so the words
    /// must be on disk before the model runs; `polish.onRecord` then fills in
    /// the polished text on the same record.
    @ObservationIgnored private var provisionalRecordID: UUID?

    private var historyOwnedByHost: Bool { keyboardHost?.isDrivingSession == true }

    /// Call once per recorder, at the app root.
    func attach(_ recorder: RecorderModel) {
        recorder.onResult = { [weak self] result in
            _ = self?.start(result)
        }
        polish.onRecord = { [weak self] record in
            guard let self, !self.historyOwnedByHost else { return }
            if let id = self.provisionalRecordID {
                self.provisionalRecordID = nil
                HistoryStore.shared.update(id: id, text: record.polished,
                                           raw: record.raw, duration: record.audioDuration)
            } else {
                HistoryStore.shared.add(
                    text: record.polished, raw: record.raw, kind: .plain, duration: record.audioDuration
                )
            }
        }
    }

    @discardableResult
    func start(_ result: RecordingResult) -> Task<String, Never> {
        // Write the raw transcript now. If polish never finishes (app
        // suspended, model cold), history still has what the user said.
        provisionalRecordID = nil
        let raw = result.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !historyOwnedByHost, !raw.isEmpty {
            provisionalRecordID = HistoryStore.shared.add(
                text: raw, raw: raw, kind: .plain, duration: result.duration)?.id
            AurinkBridge.diag("history", "provisional chars=\(raw.count) id=\(provisionalRecordID?.uuidString.prefix(8) ?? "-")")
        }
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

import AVFoundation
import Observation
import OSLog
import SwiftUI

/// The real recorder: microphone → 16 kHz mono → ASR engine → result, with a
/// WAV spool on disk and trailing-silence auto-stop. Owned by slice A; the UI
/// contract lives in `Shared/Audio/RecordingProtocol.swift`.
///
/// Same call sites as the old UI-only clock (`RecorderModel()`, `isRecording`,
/// `elapsed`, `toggle()`, `start()`, `stop()`), so the existing screens work
/// unchanged. Audio capture is real on device and in the simulator; with no
/// recogniser linked or no model downloaded the transcript stays empty - the
/// engines never invent text.
///
/// Everything public is MainActor; engine and spool calls are funnelled
/// through `work` so a slow `stopAndDecode()` never stalls the UI.
@MainActor @Observable
final class RecorderModel {
    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "app.aurink", category: "audio"
    )

    // MARK: contract (RecordingControlling)

    private(set) var phase: RecorderPhase = .idle
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Float = 0
    /// Loudest chunk of the take, in `MicCapture.level` units. Diagnostics: it
    /// separates "the background mic gave us silence" (peak ~0) from "we heard
    /// speech but the energy gate rejected it" (peak well above 0.12).
    @ObservationIgnored private(set) var peakLevel: Float = 0
    private(set) var partialText: String = ""
    private(set) var lastResult: RecordingResult?
    var onResult: ((RecordingResult) -> Void)?

    var isRecording: Bool { phase == .recording }

    /// Frames delivered by the open input tap (-1 when nothing is capturing).
    /// The keyboard bridge reads this a second into a background take to tell
    /// a real recording from an armed session iOS never fed.
    var capturedFrames: Int { mic?.capturedFrames ?? -1 }

    // MARK: knobs (slice E binds these into settings)

    /// Auto-stop after `silenceStopSeconds` of quiet once `minSpeech` was said.
    /// DEFAULT OFF: a take ends only when the user presses stop (Typeless-style);
    /// a pause to think must never cut it. SettingsStore injects the values.
    /// See SilenceMonitor for why the enabled defaults are generous.
    var silenceStopEnabled = false
    var silenceStopSeconds: TimeInterval = 6
    var minSpeech: TimeInterval = 0.4
    /// Hard ceiling on one take, whatever the speech looks like.
    var maxDuration: TimeInterval = 120
    /// Keep each take on disk as a 16 kHz WAV.
    var spoolToDisk = true

    /// Mirrors the silence settings into the knobs above. Call at launch and
    /// whenever the settings change (both call sites own a RecorderModel).
    func applySilenceSettings(_ s: SettingsStore) {
        silenceStopEnabled = s.silenceAutoStop
        silenceStopSeconds = TimeInterval(max(3, min(15, s.silenceStopSeconds)))
    }

    // MARK: internals

    /// Injected engine (tests, previews). When nil the engine is picked lazily and
    /// re-picked per take if the choice changed - see `engine(for:)`.
    @ObservationIgnored private let injectedEngine: (any ASREngine)?
    @ObservationIgnored private var engine: any ASREngine
    @ObservationIgnored private var engineChoice: ASREngineChoice
    @ObservationIgnored private let modelsDirectory: URL?
    @ObservationIgnored private let work = DispatchQueue(label: "app.aurink.audio", qos: .userInitiated)
    /// Separate queue for partial decodes: they cost hundreds of ms of CPU and
    /// must never block the audio queue that feeds `submit`/`peekPartial`.
    @ObservationIgnored private let partialQueue = DispatchQueue(label: "app.aurink.partial", qos: .utility)
    @ObservationIgnored private var mic: MicCapture?
    @ObservationIgnored private var spool: AudioSpool?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var silence = SilenceMonitor()
    @ObservationIgnored private var startedAt: Date?

    init(engine: (any ASREngine)? = nil, modelsDirectory: URL? = nil) {
        let choice = ASREngineChoice.current
        self.injectedEngine = engine
        self.engineChoice = choice
        self.engine = engine ?? ASREngineFactory.make(choice)
        self.modelsDirectory = modelsDirectory
    }

    /// The engine for a take starting now. Rebuilt only when the engine *choice*
    /// changed (e.g. 示範模式 was switched on), so a real model is still loaded
    /// once and reused instead of per take.
    private func engineForNewTake() -> any ASREngine {
        if let injectedEngine { return injectedEngine }
        let choice = ASREngineChoice.current
        if choice != engineChoice {
            engineChoice = choice
            engine = ASREngineFactory.make(choice)
        }
        return engine
    }

    // No deinit cleanup: RecorderModel is app-lifetime at every call site,
    // and a nonisolated deinit may not touch MainActor state.

    // MARK: start / stop

    func toggle() { isRecording ? stop() : start() }

    func start() {
        guard phase == .idle || phase.isFailure else { return }
        AurinkBridge.diag("rec.start")
        phase = .preparing
        elapsed = 0
        level = 0
        peakLevel = 0
        partialText = ""
        // Drop the previous take's result. `lastTake` is read when a take
        // FAILS, where there is no result of its own - keeping the old one
        // meant a failed background take wrote the previous take's words to
        // history as a second, duplicate entry.
        lastResult = nil
        Task { @MainActor in
            let granted = await Self.requestMicPermission()
            // cancel() may have run while the prompt was up.
            guard phase == .preparing else { return }
            guard granted else {
                AurinkBridge.diag("rec.start", "mic permission denied")
                phase = .failed("需要麥克風權限。請到「設定」開啟 Aurink 的麥克風。")
                return
            }
            beginCapture()
        }
    }

    /// Ends the take and transcribes. The protocol's plain `stop()`; the
    /// compiler does not take `stop(reason:)` with a default as its witness.
    func stop() { stop(reason: "") }

    /// Same, with a log note: "" is the user pressing stop, anything else is
    /// the app deciding (silence, ceiling).
    func stop(reason: String) {
        guard phase == .recording else {
            AurinkBridge.diag("rec.stop", "ignored, not recording (reason=\(reason))")
            return
        }
        // Ignore stops that arrive within 500 ms of start – prevents the
        // handoff race where the keyboard's refresh() fires a stop the
        // moment it sees .recording (1 ms after start in the log).
        if Date().timeIntervalSince(startedAt ?? Date()) < 0.5 {
            AurinkBridge.diag("rec.stop", "ignored (too early) reason=\(reason.isEmpty ? "user" : reason) elapsed=\(String(format: "%.3f", elapsed))s")
            return
        }
        // Fail fast if no voice was detected (peak too low) within the first
        // second of recording. Prevents spending 25 s on ASR for silence.
        if elapsed < 1.0 && peakLevel < 0.01 {
            AurinkBridge.diag("rec.stop", "no voice detected (peak=\(String(format: "%.2f", peakLevel)) elapsed=\(String(format: "%.2f", elapsed))s)")
            phase = .failed("沒有收到聲音，請再說一次")
            endCapture()
            return
        }
        AurinkBridge.diag("rec.stop", "reason=\(reason.isEmpty ? "user" : reason) frames=\(mic?.capturedFrames ?? -1) peak=\(String(format: "%.2f", peakLevel)) elapsed=\(String(format: "%.1f", elapsed))s")
        endCapture()
        phase = .transcribing

        let started = startedAt ?? Date()
        let duration = elapsed
        let wavURL = spoolToDisk ? spool?.url : nil
        work.async { [engine = self.engine, spool = self.spool] in
            let decodeStart = Date()
            let raw: String
            do {
                raw = try engine.stopAndDecode()
            } catch {
                AurinkBridge.diag("rec.asr", "decode failed: \(error.localizedDescription)")
                Self.log.error("decode failed: \(error.localizedDescription, privacy: .public)")
                raw = ""
            }
            AurinkBridge.diag("rec.asr", "decoded chars=\(raw.count) in \(Int(Date().timeIntervalSince(decodeStart) * 1000))ms")
            let candidates = engine.lastCandidates
            spool?.close()
            AudioSpool.prune()
            Task { @MainActor in
                var result = RecordingResult(
                    id: UUID(), startedAt: started, duration: duration,
                    rawText: raw, wavURL: wavURL
                )
                result.candidates = candidates
                self.lastResult = result
                self.partialText = ""
                self.phase = .idle
                if !reason.isEmpty {
                    Self.log.notice("recording ended by app: \(reason, privacy: .public)")
                }
                self.onResult?(result)
            }
        }
    }

    func cancel() {
        guard phase == .recording || phase == .preparing else { return }
        endCapture()
        let spool = self.spool
        self.spool = nil
        work.async {
            spool?.discard()
        }
        phase = .idle
        partialText = ""
    }

    // MARK: capture plumbing

    /// Loads the recogniser first, then opens the microphone.
    ///
    /// The order matters: `ASREngine.start()` clears the engine's sample buffer,
    /// so opening the mic first and arming the engine after threw away everything
    /// said while the model was still loading - on a cold first take, around a
    /// second of the user's speech, silently. The cost is that 準備中 now lasts as
    /// long as the model load; nothing is lost instead.
    private func beginCapture() {
        let engine = engineForNewTake()
        let modelsDirectory = self.modelsDirectory
        work.async { [weak self] in
            do {
                try engine.load(models: modelsDirectory)
                try engine.start()
            } catch {
                AurinkBridge.diag("rec.asr", "engine start failed: \(error.localizedDescription)")
                Self.log.error("asr engine failed to start: \(error.localizedDescription, privacy: .public)")
                // The take continues: the audio and WAV are still real, only
                // the transcript will be empty. Surfaced as empty rawText.
            }
            Task { @MainActor in await self?.startCapture(engine: engine) }
        }
    }

    private func startCapture(engine: any ASREngine) async {
        // cancel() or a failure may have run while the model was loading.
        guard phase == .preparing else { return }
        // The microphone is opened here and closed when the take ends: it is
        // never held open between takes, so the status bar indicator only shows
        // while something is actually being recorded. (The input-capable
        // SESSION stays active under standby - armed, not listening - because
        // iOS refuses a fresh input activation from the background.)
        let mic = MicCapture()
        do {
            try await mic.start()
        } catch {
            AurinkBridge.diag("rec.mic", "start failed: \(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
            return
        }
        self.mic = mic
        startedAt = Date()
        elapsed = 0
        silence.reset()
        silence.timeout = silenceStopSeconds
        silence.minSpeech = minSpeech
        if spoolToDisk {
            spool = try? AudioSpool()
        }

        // Capture the worker, engine and spool as locals so the audio-thread
        // closures never touch MainActor state off the main actor.
        let work = self.work
        let spool = self.spool
        mic.onLevel = { [weak self] l in
            Task { @MainActor [weak self] in self?.didUpdateLevel(l) }
        }
        mic.onSamples = { samples in
            work.async {
                engine.submit(samples)
                spool?.append(samples)
                let partial = engine.peekPartial()
                if !partial.isEmpty {
                    Task { @MainActor [weak self] in self?.partialText = partial }
                }
            }
        }

        phase = .recording
        ticker?.cancel()
        let started = startedAt ?? Date()
        ticker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, !Task.isCancelled else { return }
                ticks += 1
                if ticks % 10 == 0 {
                    // Once a second: proof the input tap is (or is not) feeding us.
                    AurinkBridge.diag("rec.frames", "t=\(Int(self.elapsed))s frames=\(self.mic?.capturedFrames ?? -1)")
                    // And ask the engine for a fresh live transcript. The decode
                    // itself runs off the audio queue, so speech capture is not
                    // starved; `peekPartial()` stays O(1) on the audio queue.
                    let eng = engine
                    self.partialQueue.async { eng.requestPartial() }
                }
                // Wall clock, not an accumulator. `Task.sleep` only guarantees
                // "at least", so adding 0.1 per wake-up made the clock fall
                // behind the audio and the reported take length wrong with it.
                self.elapsed = Date().timeIntervalSince(started)
                if self.elapsed >= self.maxDuration {
                    self.stop(reason: "達到單次錄音上限 \(Int(self.maxDuration)) 秒")
                    return
                }
            }
        }
    }

    private func endCapture() {
        ticker?.cancel()
        ticker = nil
        let mic = self.mic
        self.mic = nil
        mic?.onSamples = nil
        mic?.onLevel = nil
        #if os(iOS) && !AURINK_KEYBOARD
        // While standby is on, keep the audio session active after the take:
        // deactivating it would let iOS suspend the app mid-transcription, and
        // the keyboard would never receive the text.
        mic?.stop(keepAlive: StandbyAudio.shared.isRunning)
        StandbyAudio.shared.reassert()
        #else
        mic?.stop()
        #endif
        level = 0
    }

    private func didUpdateLevel(_ l: Float) {
        level = l
        peakLevel = max(peakLevel, l)
        guard phase == .recording, silenceStopEnabled else { return }
        if silence.ingest(level: l) {
            stop(reason: "靜音 \(Int(silenceStopSeconds)) 秒自動停止")
        }
    }

    private static func requestMicPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

private extension RecorderPhase {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

extension RecorderModel: RecordingControlling {}

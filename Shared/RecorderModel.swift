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

    // MARK: knobs (slice E binds these into settings)

    /// Auto-stop after `silenceTimeout` of quiet once `minSpeech` was said.
    /// See SilenceMonitor for why the defaults are generous.
    var silenceStopEnabled = true
    var silenceTimeout: TimeInterval = 1.5
    var minSpeech: TimeInterval = 0.4
    /// Hard ceiling on one take, whatever the speech looks like.
    var maxDuration: TimeInterval = 120
    /// Keep each take on disk as a 16 kHz WAV.
    var spoolToDisk = true

    // MARK: internals

    /// Injected engine (tests, previews). When nil the engine is picked lazily and
    /// re-picked per take if the choice changed - see `engine(for:)`.
    @ObservationIgnored private let injectedEngine: (any ASREngine)?
    @ObservationIgnored private var engine: any ASREngine
    @ObservationIgnored private var engineChoice: ASREngineChoice
    @ObservationIgnored private let modelsDirectory: URL?
    @ObservationIgnored private let work = DispatchQueue(label: "app.aurink.audio", qos: .userInitiated)
    @ObservationIgnored private var mic: MicCapture?
    @ObservationIgnored private var spool: AudioSpool?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var silence = SilenceMonitor()
    @ObservationIgnored private var startedAt: Date?

    /// A microphone opened while the app is in the foreground and kept open.
    ///
    /// Measured on device: a take started from the keyboard (so with the app in
    /// the background) gets audio buffers full of zeros - 35k frames, peak 0.00 -
    /// and afterwards the audio session cannot even be re-activated
    /// (`!act`, OSStatus 560557684). iOS delivers real input only to a session
    /// that was activated while the app was foreground, so the input is opened at
    /// launch and the take only starts *collecting*.
    @ObservationIgnored private var warmMic: MicCapture?
    @ObservationIgnored private let gate = SampleGate()
    /// Where the warm microphone's samples go. Replaced at the start of every
    /// take, snapshotted on the audio thread.
    @ObservationIgnored private let sink = TakeSink()
    @ObservationIgnored private var warmStarting = false
    /// A take is still using the warm input, so closing it has to wait.
    @ObservationIgnored private var pendingWarmStop = false
    /// `capturedFrames` when this take started; the warm input's counter is
    /// cumulative since launch.
    @ObservationIgnored private var framesAtTakeStart = 0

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
        AurinkBridge.diag("rec.stop", "reason=\(reason.isEmpty ? "user" : reason) frames=\(takeFrames) peak=\(String(format: "%.2f", peakLevel)) elapsed=\(String(format: "%.1f", elapsed))s")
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
                if self.pendingWarmStop {
                    self.pendingWarmStop = false
                    self.closeWarmMic()
                }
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
    // MARK: warm microphone

    /// Opens the microphone now (app in the foreground) and keeps it open, so a
    /// later take started from the keyboard still receives real audio. Costs an
    /// always-on microphone: the status bar indicator stays visible.
    func startWarmCapture() {
        guard warmMic == nil, !warmStarting else { return }
        // Not in the middle of a take that is using the per-take input.
        guard phase == .idle || phase.isFailure else { return }
        warmStarting = true
        Task { @MainActor in
            let granted = await Self.requestMicPermission()
            self.warmStarting = false
            guard granted else {
                AurinkBridge.diag("warm", "mic permission denied")
                return
            }
            guard self.warmMic == nil else { return }
            self.openWarmMic()
        }
    }

    private func openWarmMic() {
        guard warmMic == nil else { return }
        let mic = MicCapture()
        let engine = engineForNewTake()
        let dir = modelsDirectory
        let work = self.work
        // Load the recogniser while the microphone opens, so the first
        // keyboard take is not also waiting for a cold model.
        work.async {
            do {
                try engine.load(models: dir)
                try engine.start()
            } catch {
                AurinkBridge.diag("warm", "engine: \(error.localizedDescription)")
            }
        }
        let gate = self.gate
        let sink = self.sink
        mic.onLevel = { [weak self] l in
            // Only while a take is collecting: otherwise the record screen's
            // meter would move whenever the app happens to be listening.
            guard gate.isOpen else { return }
            Task { @MainActor [weak self] in self?.didUpdateLevel(l) }
        }
        // The gate and the sink are read on the audio thread, so they are plain
        // objects with locks rather than main-actor state. The sink snapshot
        // pins the engine and spool of *this* take, so a buffer that arrives
        // just as a take ends can never land in the next take's file.
        mic.onSamples = { samples in
            guard gate.isOpen, let job = sink.snapshot() else { return }
            work.async {
                job.engine.submit(samples)
                job.spool?.append(samples)
                let partial = job.engine.peekPartial()
                if !partial.isEmpty {
                    Task { @MainActor [weak self] in self?.partialText = partial }
                }
            }
        }
        do {
            try mic.start(keepAlive: true)
        } catch {
            AurinkBridge.diag("warm", "mic: \(error.localizedDescription)")
            return
        }
        warmMic = mic
        AurinkBridge.diag("warm", "microphone open")
    }

    func stopWarmCapture() {
        guard warmMic != nil else { return }
        guard phase == .idle || phase.isFailure else {
            // A take is using this input; close it when the take finishes
            // instead of cutting the user off mid-sentence.
            pendingWarmStop = true
            return
        }
        closeWarmMic()
    }

    private func closeWarmMic() {
        guard let mic = warmMic else { return }
        gate.set(false)
        sink.set(engine: nil, spool: nil)
        mic.onSamples = nil
        mic.onLevel = nil
        mic.stop()
        warmMic = nil
        AurinkBridge.diag("warm", "microphone closed")
    }

    /// The microphone in use: the warm one when it is open, else the per-take one.
    private var activeMic: MicCapture? { warmMic ?? mic }

    /// Frames captured during *this* take. The warm input's counter runs from
    /// launch, so reporting it raw would claim 300k frames for a two second take.
    private var takeFrames: Int {
        guard let m = activeMic else { return -1 }
        return max(0, m.capturedFrames - framesAtTakeStart)
    }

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
            Task { @MainActor in self?.startCapture(engine: engine) }
        }
    }

    private func startCapture(engine: any ASREngine) {
        // cancel() or a failure may have run while the model was loading.
        guard phase == .preparing else { return }
        spool = spoolToDisk ? (try? AudioSpool()) : nil
        let mic: MicCapture
        if let warm = warmMic {
            // Already running (opened in the foreground); only start collecting.
            mic = warm
            sink.set(engine: engine, spool: spool)
            gate.set(true)
        } else {
            let fresh = MicCapture()
            do {
                try fresh.start()
            } catch {
                AurinkBridge.diag("rec.mic", "start failed: \(error.localizedDescription)")
                phase = .failed(error.localizedDescription)
                return
            }
            self.mic = fresh
            mic = fresh
        }
        startedAt = Date()
        elapsed = 0
        framesAtTakeStart = mic.capturedFrames
        silence.reset()
        silence.timeout = silenceTimeout
        silence.minSpeech = minSpeech

        if warmMic == nil {
            // Capture the worker, engine and spool as locals so the audio-thread
            // closures never touch MainActor state off the main actor. With the
            // warm microphone these were installed once, at warm start.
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
                    AurinkBridge.diag("rec.frames", "t=\(Int(self.elapsed))s frames=\(self.takeFrames)")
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
        if warmMic != nil {
            // Keep the input open: closing it here is what made the next take
            // fail with '!act', because it can only be re-opened in the foreground.
            gate.set(false)
            sink.set(engine: nil, spool: nil)
            level = 0
            return
        }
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
            stop(reason: "靜音 \(silenceTimeout) 秒自動停止")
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

/// On/off switch for the audio thread: whether the warm microphone's samples
/// belong to a take right now. A lock rather than main-actor isolation because
/// the tap runs on a real-time thread and must not hop.
final class SampleGate: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false

    var isOpen: Bool {
        lock.lock(); defer { lock.unlock() }
        return open
    }

    func set(_ value: Bool) {
        lock.lock(); open = value; lock.unlock()
    }
}

/// Which engine and spool the samples arriving from the warm microphone belong
/// to. Read on the audio thread, so a lock rather than main-actor state; a
/// snapshot is taken per buffer so a take that ends mid-buffer can never write
/// into the next take's spool.
final class TakeSink: @unchecked Sendable {
    struct Job {
        let engine: any ASREngine
        let spool: AudioSpool?
    }

    private let lock = NSLock()
    private var job: Job?

    func set(engine: (any ASREngine)?, spool: AudioSpool?) {
        lock.lock()
        job = engine.map { Job(engine: $0, spool: spool) }
        lock.unlock()
    }

    func snapshot() -> Job? {
        lock.lock(); defer { lock.unlock() }
        return job
    }
}

import Foundation

#if canImport(whisper) && !AURINK_KEYBOARD
import whisper

/// Offline recogniser on whisper.cpp (ggml small/medium q5). Whole-utterance decode after the
/// energy gate; audio over ~28 s is cut into 15 s windows with 1 s overlap and stitched.
/// The prompt is a sentence that names the user's keywords: it biases the decoder only.
/// Output that merely echoes the prompt, or loops on one phrase, is dropped. Result is
/// converted to Traditional Chinese.
/// NOT run anywhere yet: needs the whisper xcframework (scripts/fetch-whisper.sh) and the model file.
final class WhisperASREngine: ASREngine {
    private var ctx: OpaquePointer?
    private var samples: [Float] = []
    private let lock = NSLock()
    /// Called at decode time so edits in the keyword editor apply immediately.
    var keywords: () -> [String] = { [] }
    var threads: Int32 = 4
    /// "zh" by default; "auto" lets whisper detect the language.
    var language: String = UserDefaults.standard.string(forKey: "asrLanguage") ?? "zh"
    private(set) var lastRawText = ""
    private(set) var lastAudio: [Float] = []
    private(set) var lastAverageTokenProbability: Double = 0
    private(set) var lastPrompt = ""
    /// Segments whose average token probability fell below `candidateThreshold`
    /// in the last decode. Review candidates only - the app shows them, the
    /// keyword layer never auto-replaces them.
    private(set) var lastCandidates: [String] = []
    /// Average token probability below this marks a segment as a candidate.
    static let candidateThreshold = 0.55

    deinit { if let ctx { whisper_free(ctx) } }

    /// Serializes decode/warmup against each other; whisper_full is not
    /// re-entrant on one context. `start`/`submit` only touch the samples
    /// buffer (own lock) and never race a decode's model state.
    private let opLock = NSLock()

    /// Polled by whisper.cpp between batches. Set when a partial decode should
    /// give up at once because the final decode is waiting for the context;
    /// clearing it before a final decode is what keeps the real result intact.
    private final class AbortFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
        func clear() { lock.lock(); value = false; lock.unlock() }
    }
    private let partialAbort = AbortFlag()
    private let stateLock = NSLock()
    private var finalPending = false
    /// True once the context was rebuilt without the GPU (a Metal failure).
    private var limitedToCPU = false
    private var loadedPath: String?

    /// One silent 0.5 s decode so the first real take is warm. Safe to call
    /// any time after load; concurrent dictation just waits out the ~1 s.
    func warmup() {
        opLock.lock()
        defer { opLock.unlock() }
        guard ctx != nil else { return }
        _ = decode([Float](repeating: 0, count: 8000), prompt: "")
    }

    /// Which ggml tier the loaded context holds, so a model switch reloads.
    private(set) var loadedKind: ASRModelKind?

    func load(models: URL?) throws {
        opLock.lock()
        defer { opLock.unlock() }
        let kind: ASRModelKind = ASRModelKind.current.isWhisperCpp ? ASRModelKind.current : .whisperCppSmallQ5
        if ctx != nil && loadedKind == kind { return }
        if let old = ctx { whisper_free(old); ctx = nil; loadedKind = nil }
        guard let dir = models else { throw ASREngineError.notInstalled }
        let path = dir.appendingPathComponent(kind.requiredFiles[0]).path
        guard FileManager.default.fileExists(atPath: path) else { throw ASREngineError.notInstalled }
        loadedPath = path
        limitedToCPU = false
        var cp = whisper_context_default_params()
        #if targetEnvironment(simulator)
        cp.use_gpu = false
        #endif
        ctx = whisper_init_from_file_with_params(path, cp)
        if ctx == nil { throw ASREngineError.notInstalled }
        loadedKind = kind
    }

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lastPartial = ""; lock.unlock()
    }

    func submit(_ chunk: [Float]) {
        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()
    }

    // MARK: live partial (preview only, never inserted into the result)

    /// Seconds of trailing audio fed to a partial decode. 8 s is enough for a
    /// two-line preview and is ~40% cheaper than the 12 s window it replaced.
    private let partialWindow = 8 * 16000
    /// Minimum seconds between two partial decodes. Measured: a partial decode
    /// holds the engine's opLock for 0.3-1.2 s, and the final decode waits for
    /// it, so a tighter spacing was directly adding to the wait after stop.
    private let partialMinInterval: TimeInterval = 2.5
    private var lastPartial = ""
    private var lastPartialAt: Date = .distantPast

    /// Decodes the most recent <=12 s of audio, at most every 1.5 s. Runs on
    /// the recorder's partial queue; `opLock` serializes against
    /// `stopAndDecode`, and the samples buffer has its own lock, so the audio
    /// path is never blocked. `peekPartial()` only reads the cached string.
    func requestPartial() {
        stateLock.lock(); let pending = finalPending; stateLock.unlock()
        guard !pending else { return }   // the result the user waits for goes first
        lock.lock()
        let recent = samples.count > partialWindow ? Array(samples.suffix(partialWindow)) : samples
        lock.unlock()
        guard recent.count >= 2 * 16000 else { return }   // under 2 s: not worth a decode
        let now = Date()
        guard now.timeIntervalSince(lastPartialAt) >= partialMinInterval else { return }
        lastPartialAt = now
        partialAbort.clear()
        opLock.lock()
        defer { opLock.unlock() }
        guard ctx != nil, !partialAbort.isSet else { return }
        let speech = EnergyGate.trim(recent) ?? recent
        let piece = EnergyGate.padForModel(speech)
        let (text, _, _) = decode(piece, prompt: WhisperPrompt.make(keywords: keywords()),
                                  abortable: partialAbort)
        guard !partialAbort.isSet else { return }
        let cleaned = ASRPostprocess.finalText(raw: text) ?? text
        lock.lock(); lastPartial = cleaned; lock.unlock()
    }

    func peekPartial() -> String {
        lock.lock(); defer { lock.unlock() }
        return lastPartial
    }

    func stopAndDecode() throws -> String {
        // Tell the preview to stop and make an in-flight one return now: its
        // opLock hold is time the user spends staring at 整理中.
        stateLock.lock(); finalPending = true; stateLock.unlock()
        partialAbort.set()
        defer {
            stateLock.lock(); finalPending = false; stateLock.unlock()
        }
        opLock.lock()
        partialAbort.clear()
        defer { opLock.unlock() }
        guard ctx != nil else { throw ASREngineError.notInstalled }
        lock.lock(); let all = samples; samples.removeAll(); lastPartial = ""; lock.unlock()
        lastCandidates = []
        // The gate trims silence, it is not a speech detector: if it finds no
        // clear speech but there is enough audio, hand the whole clip to whisper
        // and let its own no-speech detection decide. Rejecting here turned a
        // quiet-but-real take into "沒有辨識到聲音" with a 0 ms decode.
        let trimmed = EnergyGate.trim(all)
        guard let speech = trimmed ?? (all.count >= EnergyGate.minModelSamples ? all : nil) else {
            lastRawText = ""; lastAudio = all; return ""
        }
        lastAudio = speech
        let prompt = WhisperPrompt.make(keywords: keywords())
        lastPrompt = prompt
        var parts: [String] = []
        var probSum = 0.0
        var cands: [String] = []
        for r in ChunkPlanner.chunks(count: speech.count) {
            let piece = EnergyGate.padForModel(Array(speech[r]))
            let (text, prob, low) = decode(piece, prompt: prompt)
            probSum += prob
            parts.append(text)
            for s in low where !cands.contains(s) { cands.append(s) }
        }
        lastCandidates = cands
        lastAverageTokenProbability = parts.isEmpty ? 0 : probSum / Double(parts.count)
        let raw = TextStitcher.join(parts)
        lastRawText = raw
        if ASRPostprocess.isPromptEcho(raw, prompt: prompt) || ASRPostprocess.isRepetitionLoop(raw) { return "" }
        return ASRPostprocess.finalText(raw: raw) ?? ""
    }

    /// Frees the whisper context (model + Metal buffers). Called on app
    /// termination: whisper.cpp's bundled ggml asserts in `ggml_metal_rsets_free`
    /// if its Metal resource sets are still alive when the process tears down,
    /// which aborts the app on quit.
    func unload() {
        opLock.lock()
        defer { opLock.unlock() }
        if let ctx { whisper_free(ctx) }
        ctx = nil
    }

    /// Rebuilds the context with `use_gpu = false`. Called once per process at
    /// most (the flag is sticky): a Metal context that died in the background
    /// keeps failing, and CPU whisper is far better than an empty transcript.
    private func reloadOnCPU() -> Bool {
        guard let path = loadedPath else { return false }
        if let old = ctx { whisper_free(old); ctx = nil }
        var cp = whisper_context_default_params()
        cp.use_gpu = false
        ctx = whisper_init_from_file_with_params(path, cp)
        limitedToCPU = ctx != nil
        AurinkBridge.diag("rec.asr", "reloaded CPU-only ok=\(limitedToCPU)")
        return limitedToCPU
    }

    private func decode(_ audio: [Float], prompt: String,
                        abortable: AbortFlag? = nil, retried: Bool = false) -> (String, Double, [String]) {
        guard let ctx else { return ("", 0, []) }
        if let abortable, abortable.isSet { return ("", 0, []) }
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        // The decoder's audio context defaults to the full 30 s window (1500).
        // Audio of 15 s or less (every meeting block, most takes) fits in 768;
        // the encoder then runs half its window, which roughly halves encode time.
        // Longer single windows (up to 28 s) keep the full context or the tail
        // would never be encoded.
        p.audio_ctx = audio.count <= 15 * 16000 ? 768 : 1500
        p.n_threads = threads
        p.translate = false
        p.no_context = true
        p.single_segment = false
        p.print_progress = false
        p.print_realtime = false
        p.print_timestamps = false
        p.print_special = false
        p.suppress_blank = true
        p.no_speech_thold = 0.6
        p.temperature = 0
        if let abortable {
            // A C callback: whisper polls it between batches, so a preview
            // decode that is already running stops within a few tens of ms.
            p.abort_callback = { data in
                guard let data else { return false }
                return Unmanaged<AbortFlag>.fromOpaque(data).takeUnretainedValue().isSet
            }
            p.abort_callback_user_data = Unmanaged.passUnretained(abortable).toOpaque()
        }
        return language.withCString { lang in
            prompt.withCString { pr in
                p.language = lang
                p.initial_prompt = pr
                let rc = audio.withUnsafeBufferPointer { buf in
                    whisper_full(ctx, p, buf.baseAddress, Int32(buf.count))
                }
                guard rc == 0 else {
                    // whisper_full failing instantly (12 ms, 0 chars) is what a
                    // dead Metal context looks like after the app was
                    // backgrounded: the decode never touched the audio. Rebuild
                    // the context on the CPU and retry once, so a take is never
                    // silently lost.
                    AurinkBridge.diag("rec.asr", "whisper_full rc=\(rc) samples=\(audio.count) gpu=\(!limitedToCPU) partial=\(abortable != nil)")
                    if !retried, !limitedToCPU, reloadOnCPU() {
                        return decode(audio, prompt: prompt, abortable: nil, retried: true)
                    }
                    return ("", 0, [])
                }
                var text = ""
                var sum = 0.0
                var n = 0
                var low: [String] = []
                let eot = whisper_token_eot(ctx)
                for i in 0..<whisper_full_n_segments(ctx) {
                    var segText = ""
                    if let c = whisper_full_get_segment_text(ctx, i) {
                        segText = String(cString: c)
                        text += segText
                    }
                    var segSum = 0.0
                    var segN = 0
                    for j in 0..<whisper_full_n_tokens(ctx, i) {
                        let d = whisper_full_get_token_data(ctx, i, j)
                        if d.id < eot { sum += Double(d.p); n += 1; segSum += Double(d.p); segN += 1 }
                    }
                    // A segment the model was unsure of becomes a candidate.
                    // Shown to the user, never auto-replaced.
                    if segN > 0, segSum / Double(segN) < Self.candidateThreshold {
                        let t = segText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if t.count >= 2, !ASRPostprocess.isPromptEcho(t, prompt: prompt) { low.append(t) }
                    }
                }
                return (text, n == 0 ? 0 : sum / Double(n), low)
            }
        }
    }
}
#endif

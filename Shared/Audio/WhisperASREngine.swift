import Foundation

#if canImport(whisper) && !AURINK_KEYBOARD
import whisper

/// Offline recogniser on whisper.cpp (ggml-small-q5_1). Whole-utterance decode after the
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

    deinit { if let ctx { whisper_free(ctx) } }

    func load(models: URL?) throws {
        if ctx != nil { return }
        guard let dir = models else { throw ASREngineError.notInstalled }
        let path = dir.appendingPathComponent(ASRModelKind.whisperCppSmallQ5.requiredFiles[0]).path
        guard FileManager.default.fileExists(atPath: path) else { throw ASREngineError.notInstalled }
        var cp = whisper_context_default_params()
        #if targetEnvironment(simulator)
        cp.use_gpu = false
        #endif
        ctx = whisper_init_from_file_with_params(path, cp)
        if ctx == nil { throw ASREngineError.notInstalled }
    }

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
    }

    func submit(_ chunk: [Float]) {
        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()
    }

    func peekPartial() -> String { "" }

    func stopAndDecode() throws -> String {
        guard ctx != nil else { throw ASREngineError.notInstalled }
        lock.lock(); let all = samples; samples.removeAll(); lock.unlock()
        guard let speech = EnergyGate.trim(all) else { lastRawText = ""; lastAudio = all; return "" }
        lastAudio = speech
        let prompt = WhisperPrompt.make(keywords: keywords())
        lastPrompt = prompt
        var parts: [String] = []
        var probSum = 0.0
        for r in ChunkPlanner.chunks(count: speech.count) {
            let piece = EnergyGate.padForModel(Array(speech[r]))
            let (text, prob) = decode(piece, prompt: prompt)
            probSum += prob
            parts.append(text)
        }
        lastAverageTokenProbability = parts.isEmpty ? 0 : probSum / Double(parts.count)
        let raw = TextStitcher.join(parts)
        lastRawText = raw
        if ASRPostprocess.isPromptEcho(raw, prompt: prompt) || ASRPostprocess.isRepetitionLoop(raw) { return "" }
        return ASRPostprocess.finalText(raw: raw) ?? ""
    }

    private func decode(_ audio: [Float], prompt: String) -> (String, Double) {
        guard let ctx else { return ("", 0) }
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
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
        return language.withCString { lang in
            prompt.withCString { pr in
                p.language = lang
                p.initial_prompt = pr
                let rc = audio.withUnsafeBufferPointer { buf in
                    whisper_full(ctx, p, buf.baseAddress, Int32(buf.count))
                }
                guard rc == 0 else { return ("", 0) }
                var text = ""
                var sum = 0.0
                var n = 0
                let eot = whisper_token_eot(ctx)
                for i in 0..<whisper_full_n_segments(ctx) {
                    if let c = whisper_full_get_segment_text(ctx, i) { text += String(cString: c) }
                    for j in 0..<whisper_full_n_tokens(ctx, i) {
                        let d = whisper_full_get_token_data(ctx, i, j)
                        if d.id < eot { sum += Double(d.p); n += 1 }
                    }
                }
                return (text, n == 0 ? 0 : sum / Double(n))
            }
        }
    }
}
#endif

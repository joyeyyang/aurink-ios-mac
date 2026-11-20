import Foundation

/// The offline speech recogniser, behind one small protocol.
///
/// The default engine is `WhisperASREngine` (whisper.cpp ggml-small-q5_1);
/// the sherpa-onnx bridge below (Dolphin base int8) stays as the selectable
/// fallback. When no recogniser module is linked, the factory returns
/// `StubASREngine`: it records real audio and honestly reports that it heard
/// nothing, rather than inventing a transcript.
///
/// All methods are called from the audio worker queue, never the main actor.
/// Implementations may block; `stopAndDecode()` is where a real engine spends
/// its seconds.
protocol ASREngine {
    /// Points the engine at the downloaded model tree. Called once before the
    /// first `start()`. `models` is nil until the model manager (slice E) has
    /// downloaded anything; an engine that needs models throws then.
    func load(models: URL?) throws
    /// Opens a recognition stream. Cheap: models are already loaded.
    func start() throws
    /// Feeds one chunk of 16 kHz mono float32. Called ~12 times per second.
    func submit(_ samples: [Float])
    /// The words in the still-open utterance. Cheap enough to poll per chunk.
    func peekPartial() -> String
    /// Ask the engine to refresh its partial transcript (if it has one). Called
    /// about once a second from a dedicated queue while recording; must not
    /// touch the audio path. Default: engines without partials do nothing.
    func requestPartial()
    /// Closes the stream and returns the whole utterance's transcript.
    func stopAndDecode() throws -> String
    /// Low-confidence segments of the last decode: the places the recogniser
    /// was unsure of. Whisper fills it; other engines leave it empty.
    var lastCandidates: [String] { get }
}

extension ASREngine {
    /// Default for engines with no confidence readout: no candidates.
    var lastCandidates: [String] { [] }
    /// Default for engines without a live partial: nothing to refresh.
    func requestPartial() {}
}

/// Used when no recogniser module is linked into the target.
///
/// It is deliberately honest: every transcript is empty, and `RecorderModel`
/// surfaces that as "no engine installed" rather than fake text. Audio still
/// records and spools for real, so everything around the engine — capture,
/// levels, silence stop, WAV — is exercised end to end.
final class StubASREngine: ASREngine {
    func load(models: URL?) throws {}
    func start() throws {}
    func submit(_ samples: [Float]) {}
    func peekPartial() -> String { "" }
    func stopAndDecode() throws -> String { "" }
}

enum ASREngineError: LocalizedError {
    case notInstalled
    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "語音辨識引擎尚未安裝。模型下載完成後就會啟用。"
        }
    }
}

#if canImport(SherpaOnnxC)
import SherpaOnnxC

/// Real offline recogniser: sherpa-onnx C API, the fallback choice in
/// `ASRModelKind` (Dolphin base int8 CTC, or sherpa's own Whisper).
/// Compiled only when the `SherpaOnnxC` module is on the include path (see
/// scripts/fetch-sherpa.sh and Vendor/SherpaOnnxC). NOT compiled or run in this repo's CI yet.
/// Offline (whole-utterance) decoding: no partial text while recording.
final class SherpaASREngine: ASREngine {
    private var recognizer: OpaquePointer?
    private var samples: [Float] = []
    private let lock = NSLock()
    var kind: ASRModelKind = ASRModelKind.current
    var threads: Int32 = 1
    /// Diagnostics of the last decode: raw model text and the audio that was decoded.
    private(set) var lastRawText = ""
    private(set) var lastAudio: [Float] = []

    private func cstr(_ s: String) -> UnsafePointer<CChar>? { UnsafePointer(strdup(s)) }

    func load(models: URL?) throws {
        if recognizer != nil { return }
        guard let dir = models, kind.isInstalled(in: dir) else { throw ASREngineError.notInstalled }
        var cfg = SherpaOnnxOfflineRecognizerConfig()
        cfg.feat_config.sample_rate = 16000
        cfg.feat_config.feature_dim = 80
        cfg.model_config.num_threads = threads
        cfg.model_config.provider = cstr("cpu")
        cfg.model_config.debug = 0
        cfg.decoding_method = cstr("greedy_search")
        switch kind {
        case .dolphinBaseInt8:
            cfg.model_config.dolphin.model = cstr(dir.appendingPathComponent("model.int8.onnx").path)
            cfg.model_config.tokens = cstr(dir.appendingPathComponent("tokens.txt").path)
        case .whisperCppSmallQ5, .whisperCppMediumQ5, .whisperCppLargeV3TurboQ5:
            throw ASREngineError.notInstalled   // handled by WhisperASREngine, not sherpa-onnx
        case .whisperSmall:
            cfg.model_config.whisper.encoder = cstr(dir.appendingPathComponent("small-encoder.int8.onnx").path)
            cfg.model_config.whisper.decoder = cstr(dir.appendingPathComponent("small-decoder.int8.onnx").path)
            cfg.model_config.whisper.language = cstr("")
            cfg.model_config.whisper.task = cstr("transcribe")
            cfg.model_config.tokens = cstr(dir.appendingPathComponent("small-tokens.txt").path)
        }
        recognizer = SherpaOnnxCreateOfflineRecognizer(&cfg)
        if recognizer == nil { throw ASREngineError.notInstalled }
    }

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
    }

    func submit(_ chunk: [Float]) {
        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()
    }

    func peekPartial() -> String { "" }

    func stopAndDecode() throws -> String {
        guard let recognizer else { throw ASREngineError.notInstalled }
        lock.lock(); let all = samples; samples.removeAll(); lock.unlock()
        // Energy gate: no speech -> no decode, so noise never becomes text.
        guard let speech = EnergyGate.trim(all) else { lastRawText = ""; lastAudio = all; return "" }
        let input = EnergyGate.padForModel(speech)
        lastAudio = input
        guard let stream = SherpaOnnxCreateOfflineStream(recognizer) else { return "" }
        defer { SherpaOnnxDestroyOfflineStream(stream) }
        input.withUnsafeBufferPointer { buf in
            SherpaOnnxAcceptWaveformOffline(stream, 16000, buf.baseAddress, Int32(buf.count))
        }
        SherpaOnnxDecodeOfflineStream(recognizer, stream)
        guard let res = SherpaOnnxGetOfflineStreamResult(stream) else { return "" }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(res) }
        lastRawText = res.pointee.text.map { String(cString: $0) } ?? ""
        // Punctuation-only is a failure state (empty transcript); otherwise Simplified -> Traditional.
        return ASRPostprocess.finalText(raw: lastRawText) ?? ""
    }
}
#else
/// Placeholder when the sherpa-onnx module is not linked: reports "not installed".
final class SherpaASREngine: ASREngine {
    func load(models: URL?) throws { throw ASREngineError.notInstalled }
    func start() throws { throw ASREngineError.notInstalled }
    func submit(_ samples: [Float]) {}
    func peekPartial() -> String { "" }
    func stopAndDecode() throws -> String { throw ASREngineError.notInstalled }
}
#endif

/// Which engine a take would use right now. Cheap to compute (no model load), so
/// the recorder can re-check it at the start of every take and only rebuild the
/// engine when the answer actually changed. That keeps demo mode a live toggle
/// without paying a model load per recording.
enum ASREngineChoice: Equatable {
    case demo
    case whisperCpp
    case sherpa
    case stub

    static var current: ASREngineChoice {
        if AurinkDemoMode.isOn { return .demo }
        #if canImport(whisper) && !AURINK_KEYBOARD
        if ASRModelKind.current.isWhisperCpp { return .whisperCpp }
        #endif
        #if canImport(SherpaOnnxC)
        return .sherpa
        #else
        return .stub
        #endif
    }
}

/// Picks the engine to record with: whisper.cpp when it is linked and selected,
/// then the sherpa-onnx bridge, otherwise the honest stub (empty transcripts).
enum ASREngineFactory {
    /// Dictation shares one whisper engine for the app's lifetime: the context
    /// (mmap'd model + compute buffers) is loaded once and stays warm, so only
    /// the first ever take pays a load. Meetings get their own instance from
    /// `makeMeetingEngine` so the two features' sample buffers never mix.
    #if canImport(whisper) && !AURINK_KEYBOARD
    private static var sharedWhisper: WhisperASREngine?
    private static let sharedLock = NSLock()
    #endif

    static func makeDefault() -> any ASREngine { make(ASREngineChoice.current) }

    static func make(_ choice: ASREngineChoice) -> any ASREngine {
        switch choice {
        case .demo:
            return DemoASREngine()
        case .whisperCpp:
            #if canImport(whisper) && !AURINK_KEYBOARD
            sharedLock.lock()
            defer { sharedLock.unlock() }
            if let e = sharedWhisper { return e }
            let e = WhisperASREngine()
            e.keywords = { KeywordLayer.texts }
            sharedWhisper = e
            return e
            #else
            return StubASREngine()
            #endif
        case .sherpa:
            #if canImport(SherpaOnnxC)
            return SherpaASREngine()
            #else
            return StubASREngine()
            #endif
        case .stub:
            return StubASREngine()
        }
    }

    /// Releases every engine this factory is holding. Call before the process
    /// exits: whisper's bundled ggml aborts in its Metal teardown if a context
    /// is still mapped, which turns quitting the app into a crash.
    static func shutdown() {
        #if canImport(whisper) && !AURINK_KEYBOARD
        sharedLock.lock()
        let engine = sharedWhisper
        sharedWhisper = nil
        sharedLock.unlock()
        engine?.unload()
        #endif
    }

    /// A fresh engine per caller (meeting mode uses this): no shared sample
    /// buffer, and whisper's mmap makes the extra load ~0.1 s.
    static func makeMeetingEngine() -> any ASREngine {
        #if canImport(whisper) && !AURINK_KEYBOARD
        if ASRModelKind.current.isWhisperCpp {
            let e = WhisperASREngine()
            e.keywords = { KeywordLayer.texts }
            return e
        }
        #endif
        #if canImport(SherpaOnnxC)
        return SherpaASREngine()
        #else
        return StubASREngine()
        #endif
    }

    /// Loads + warms the shared dictation engine (selected models directory)
    /// in the background. Call once at app start; a no-op when whisper is not
    /// linked, the model is not downloaded yet, or another engine is selected.
    static func prewarm(models: URL?) {
        Task.detached(priority: .utility) {
            #if canImport(whisper) && !AURINK_KEYBOARD
            guard ASREngineChoice.current == .whisperCpp else { return }
            guard let e = make(.whisperCpp) as? WhisperASREngine else { return }
            try? e.load(models: models)
            e.warmup()
            #endif
        }
    }
}

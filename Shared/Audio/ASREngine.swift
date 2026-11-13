import Foundation

/// The offline speech recogniser, behind one small protocol.
///
/// The product engine is the hushkey Rust core (sherpa-onnx, Dolphin base int8
/// — the user's model decision of 2026-11-13; see `hushkey/models/manifest.json`).
/// That core is not ported into this repo yet, so the default implementation is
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
    /// Closes the stream and returns the whole utterance's transcript.
    func stopAndDecode() throws -> String
}

/// The placeholder shipped until the sherpa-onnx bridge lands.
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

/// Bridge to the hushkey core. SKELETON — not wired yet.
///
/// When the hushkey Rust core is bridged in (Swift Package or an xcframework
/// from `hushkey/rust/core_engine`), this class becomes the real engine. The
/// exact call sequence, lifted from hushkey's `Core.swift`:
///
///   load:    Core_Initialize(models.path)  →  Agent_Load("asr")
///            Model is Dolphin base int8 (user decision 2026-11-13, swappable
///            via this protocol): asr/dolphin/model.int8.onnx (103,729,802 B,
///            sha256 a3aa46c9…) + asr/dolphin/tokens.txt (504,662 B), from
///            sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02. CTC
///            multi-lang: 40 Eastern languages, 22 Chinese dialects incl.
///            Minnan and zh-TW, Apache 2.0. Honest caveat from hushkey's
///            manifest: real dictations on 2026-10-25 came back incoherent,
///            which is why hushkey went back to SenseVoice — re-measure on
///            real iPhone audio before shipping.
///            In hushkey the core selects Dolphin via env OVC_ASR_MODEL=dolphin;
///            mirror that when bridging so both apps pick the same engine.
///   start:   ASR_Start()
///   submit:  ASR_SubmitAudio(ptr, count, 16_000)
///   peek:    ASR_Peek()  (open utterance)  /  ASR_TakeSegments() (closed
///            segments, JSON `[{text, speaker}]` — the meeting mode source)
///   stop:    ASR_Stop(&out) → final tail; prepend taken segments.
///
/// Model files live in the App Group container once slice E's model manager
/// lands (`models/` beside `spool/`), downloaded per `models/manifest.json`
/// (~1.5 GB). Model weights are out of this slice's scope.
final class SherpaASREngine: ASREngine {
    func load(models: URL?) throws { throw ASREngineError.notInstalled }
    func start() throws { throw ASREngineError.notInstalled }
    func submit(_ samples: [Float]) {}
    func peekPartial() -> String { "" }
    func stopAndDecode() throws -> String { throw ASREngineError.notInstalled }
}

/// Picks the engine to record with. Returns the stub today; swap the body to
/// `SherpaASREngine()` once the core is bridged and models are downloaded —
/// nothing else in the app changes.
enum ASREngineFactory {
    static func makeDefault() -> any ASREngine {
        StubASREngine()
    }
}

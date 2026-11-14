import Foundation

/// The real GGUF runtime: llama.cpp behind `LlamaBridge`.
///
/// Not linked yet, on purpose. Two ways to land it, both one-line from here:
///
/// 1. Add llama.cpp as a package dependency (ggml-org/llama.cpp ships a
///    `llama` SPM product) and link it in the app and macOS targets. Then this
///    file compiles for real and `AurinkEngineFactory` starts returning it.
/// 2. Vendor hushkey's C core the way `Vendor/whisper.xcframework` is vendored,
///    add it to the Framework build phase, and call into it from `generate`.
///
/// What the implementation has to do, in order:
///   • load the GGUF (`llama_model_load_from_file`) with mmap on;
///   • apply the model's own chat template to `messages` (ChatML for the Qwen
///     family - the prompt builder never formats tokens itself, see PolishPrompts);
///   • greedy or low-temperature sampling, capped at `maxNewTokens`;
///   • drop the model again before returning, so nothing is resident between
///     takes (hushkey measured ~1.8 GB for a resident 2B on an iPhone).
///
/// Signals so the rest of the app keeps working unchanged:
///   • `throws LlamaCppError.notLinked` until a runtime is linked, which makes
///     `LlamaPolishEngine.isAvailable` false, which sends the pipeline to the
///     rule fallback and shows the reason as a caveat. Nothing invents text.
///   • `isSimulated` stays false: output from here is real inference and must
///     not be labelled 示範.
struct LlamaCppBridge: LlamaBridge {
    var displayName: String { "llama.cpp" }
    var isSimulated: Bool { false }

    func generate(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) async throws -> String {
        #if canImport(llama)
        // Linked build: drive llama.cpp here. Kept as a compile-time branch so the
        // rest of the file (and therefore the whole app) type-checks today.
        return try await LlamaCppRuntime.generate(
            messages: messages, maxNewTokens: maxNewTokens, modelURL: modelURL
        )
        #else
        throw LlamaCppError.notLinked
        #endif
    }
}

enum LlamaCppError: LocalizedError, Equatable {
    /// No llama.cpp in the build: the app runs on the rule fallback.
    case notLinked
    case modelLoadFailed(String)
    case contextFailed(String)
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notLinked:
            return "llama.cpp 執行檔尚未連結,改用規則潤飾"
        case .modelLoadFailed(let why):
            return "模型載入失敗:\(why)"
        case .contextFailed(let why):
            return "模型工作區建立失敗:\(why)"
        case .decodeFailed(let why):
            return "模型推論失敗:\(why)"
        }
    }
}

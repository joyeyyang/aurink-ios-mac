#if AURINK_LLAMA && !AURINK_KEYBOARD
import Foundation
#if os(iOS)
import UIKit
#endif

/// The llama.cpp implementation of `LlamaBridge`, one instance for the app's
/// lifetime.
///
/// The C API lives in `LlamaShim` (Llama/LlamaShim.mm), not here: importing the
/// `llama` headers into Swift collides with the older ggml that
/// whisper.xcframework exports ("'ggml_type' has different definitions in
/// different modules"). The shim keeps those headers in one C++ translation
/// unit and hands back plain strings.
///
/// Warm model: the model stays mapped between calls (mmap pages are reclaimed
/// under pressure), so the multi-second load is paid once per model, not per
/// dictation. The inference CONTEXT is recreated per call by the shim: live
/// testing on the hybrid Qwen3.5 catalog models (M-RoPE + recurrent state)
/// showed that reusing a context across calls nondeterministically corrupts
/// later calls (fluent but wrong polish, worked-pair content leaking in, or
/// unterminated think blocks). Context creation is cheap next to model load.
///
/// `unload()` (result screen reset / background / memory warning) frees the
/// model. Any failure throws so the pipeline falls back to rules.
final class LlamaCppBridge: LlamaBridge, @unchecked Sendable {
    /// Real inference: never simulated. Required by the `LlamaBridge` demo seam.
    var isSimulated: Bool { false }
    var displayName: String { "llama.cpp" }

    func unload() async {
        aurink_llama_unload()
    }

    func generate(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) async throws -> String {
        #if os(iOS)
        // A keyboard take stopped from outside the app finishes while we are
        // backgrounded, where iOS refuses GPU work - and a background Metal
        // attempt can abort in GGML_ASSERT before the shim's CPU retry runs.
        // Tell the shim to load CPU-only up front.
        let backgrounded = await MainActor.run { UIApplication.shared.applicationState != .active }
        aurink_llama_set_force_cpu(backgrounded)
        #endif
        let transcript = messages
        return try await Task.detached(priority: .userInitiated) {
            try Self.run(messages: transcript, maxNewTokens: maxNewTokens, modelURL: modelURL)
        }.value
    }

    private static func run(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) throws -> String {
        var owned: [UnsafeMutablePointer<CChar>] = []
        defer { owned.forEach { free($0) } }
        var roles: [UnsafePointer<CChar>?] = []
        var contents: [UnsafePointer<CChar>?] = []
        for message in messages {
            guard let role = strdup(message.role.rawValue), let content = strdup(message.content) else {
                throw PolishEngineError.inferenceFailed("無法組出提示詞")
            }
            owned.append(role)
            owned.append(content)
            roles.append(UnsafePointer(role))
            contents.append(UnsafePointer(content))
        }

        var error: UnsafeMutablePointer<CChar>?
        let produced = roles.withUnsafeBufferPointer { roleBuffer in
            contents.withUnsafeBufferPointer { contentBuffer in
                aurink_llama_generate(
                    modelURL.path,
                    roleBuffer.baseAddress,
                    contentBuffer.baseAddress,
                    Int32(messages.count),
                    Int32(maxNewTokens),
                    &error
                )
            }
        }

        if let error {
            let message = String(cString: error)
            free(error)
            throw PolishEngineError.inferenceFailed(message)
        }
        guard let produced else {
            throw PolishEngineError.inferenceFailed("模型沒有輸出")
        }
        defer { aurink_llama_free(produced) }
        return String(cString: produced)
    }
}
#endif

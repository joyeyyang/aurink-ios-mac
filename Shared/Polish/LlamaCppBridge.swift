#if canImport(llama) && !AURINK_KEYBOARD
import Foundation
import llama

/// The llama.cpp implementation of `LlamaBridge`, built against the b12413 C
/// API. One instance lives in `PolishModel` for the app's lifetime.
///
/// Warm model: the model stays mapped between calls (the contract in
/// `LlamaBridge` allows this; mmap pages are reclaimed under pressure), so
/// the multi-second load is paid once per model, not per dictation.
///
/// The inference CONTEXT is deliberately recreated per call. Live testing on
/// the hybrid Qwen3.5 catalog models (M-RoPE + recurrent state) showed that
/// reusing a context across calls - whole-sequence `seq_rm`, full
/// `llama_memory_clear`, or checkpoint copy via `llama_memory_seq_cp` -
/// nondeterministically corrupts later calls (fluent but wrong polish,
/// worked-pair content leaking in, or unterminated think blocks). A fresh
/// context per call is the verified-correct path; context creation is cheap
/// next to model load and prompt evaluation, and the worked pairs are never
/// trimmed.
///
/// `unload()` (result screen reset / background / memory warning) frees the
/// model. Any failure throws so the pipeline falls back to rules.
final class LlamaCppBridge: LlamaBridge, @unchecked Sendable {
    /// Real inference: never simulated. Required by the `LlamaBridge` demo seam.
    var isSimulated: Bool { false }
    var displayName: String { "llama.cpp" }

    private let lock = NSLock()
    private var model: OpaquePointer?   // llama_model
    private var loadedURL: URL?

    private enum BridgeError: Error {
        case loadFailed
        case templateFailed
        case tokenizeFailed
        case decodeFailed
    }

    func unload() async {
        lock.lock()
        defer { lock.unlock() }
        dropState()
    }

    func generate(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try self.run(messages: messages, maxNewTokens: maxNewTokens, modelURL: modelURL)
        }.value
    }

    // MARK: - private

    private func run(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        if loadedURL != modelURL { dropState() }
        if model == nil { try load(modelURL) }
        guard let model else { throw BridgeError.loadFailed }
        guard let ctx = makeContext(model) else { throw BridgeError.loadFailed }
        defer { llama_free(ctx) }
        let vocab = llama_model_get_vocab(model)

        // 1. Chat template (ChatML for the Qwen family) + tokenize.
        let tokens = try applyTemplate(model: model, messages: messages, addAssistant: true, vocab: vocab)

        // 2. Fresh context: evaluate the full prompt from position 0.
        try decodeTokens(tokens, startPos: 0, ctx: ctx)

        // 3. Greedy generation (matches the ASR side: deterministic, temp 0).
        let smpl = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy())
        defer { llama_sampler_free(smpl) }
        var out = [UInt8]()
        for i in 0..<maxNewTokens {
            let tok = llama_sampler_sample(smpl, ctx, -1)
            if llama_vocab_is_eog(vocab, tok) { break }
            var piece = [CChar](repeating: 0, count: 64)
            let n = llama_token_to_piece(vocab, tok, &piece, Int32(piece.count), 0, false)
            if n > 0 { out.append(contentsOf: piece.prefix(Int(n)).map { UInt8(bitPattern: $0) }) }
            try decodeTokens([tok], startPos: tokens.count + i, ctx: ctx)
        }
        return Self.stripThinking(String(decoding: out, as: UTF8.self))
    }

    /// Qwen-family templates make the model "think" before answering; the
    /// reasoning is not part of the polished text, so it never reaches the
    /// guardrail or the cursor.
    static func stripThinking(_ text: String) -> String {
        var t = text
        while let open = t.range(of: "<think>") {
            if let close = t.range(of: "</think>", range: open.upperBound..<t.endIndex) {
                t.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                t.removeSubrange(open.lowerBound..<t.endIndex)
                break
            }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Applies the model's chat template and tokenizes, parsing special tokens
    /// (<|im_start|> etc.). Throws when the model's template is not one the C
    /// API supports - the pipeline then falls back to rules.
    private func applyTemplate(model: OpaquePointer, messages: [LlamaMessage], addAssistant: Bool, vocab: OpaquePointer?) throws -> [llama_token] {
        guard let tmpl = llama_model_chat_template(model, nil) else { throw BridgeError.templateFailed }
        var ptrs: [UnsafeMutablePointer<CChar>?] = []
        defer { for p in ptrs { free(p) } }
        var chat: [llama_chat_message] = messages.map { msg in
            let role = strdup(msg.role.rawValue)
            let content = strdup(msg.content)
            ptrs.append(role)
            ptrs.append(content)
            return llama_chat_message(role: UnsafePointer(role), content: UnsafePointer(content))
        }
        var capacity: Int32 = 1 << 16
        var buf = [CChar](repeating: 0, count: Int(capacity))
        var needed = llama_chat_apply_template(tmpl, &chat, chat.count, addAssistant, &buf, capacity)
        if needed >= capacity {
            capacity = needed + 1
            buf = [CChar](repeating: 0, count: Int(capacity))
            needed = llama_chat_apply_template(tmpl, &chat, chat.count, addAssistant, &buf, capacity)
        }
        guard needed > 0 else { throw BridgeError.templateFailed }
        let prompt = String(decoding: buf.prefix(Int(needed)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var tokens = [llama_token](repeating: 0, count: prompt.utf8.count + 16)
        var nTok = prompt.withCString {
            llama_tokenize(vocab, $0, Int32(prompt.utf8.count), &tokens, Int32(tokens.count), true, true)
        }
        if nTok < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-nTok))
            nTok = prompt.withCString {
                llama_tokenize(vocab, $0, Int32(prompt.utf8.count), &tokens, Int32(tokens.count), true, true)
            }
        }
        guard nTok >= 0 else { throw BridgeError.tokenizeFailed }
        return Array(tokens.prefix(Int(nTok)))
    }

    /// Decodes `chunk` at absolute positions startPos..., in batches of 512.
    /// Logits are requested for the final token of the final batch only.
    private func decodeTokens(_ chunk: [llama_token], startPos: Int, ctx: OpaquePointer) throws {
        var offset = 0
        while offset < chunk.count {
            let n = min(512, chunk.count - offset)
            var batch = llama_batch_init(Int32(n), 0, 1)
            batch.n_tokens = Int32(n)
            for i in 0..<n {
                batch.token[i] = chunk[offset + i]
                batch.pos[i] = llama_pos(startPos + offset + i)
                batch.n_seq_id[i] = 1
                batch.seq_id[i]?[0] = 0
                batch.logits[i] = (i == n - 1 && offset + n == chunk.count) ? 1 : 0
            }
            let rc = llama_decode(ctx, batch)
            llama_batch_free(batch)
            guard rc == 0 else { throw BridgeError.decodeFailed }
            offset += n
        }
    }

    private func load(_ url: URL) throws {
        llama_backend_init()
        ggml_backend_load_all() // dynamic CPU/Metal backends; no-op when statically linked
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99 // Metal where the build has it; CPU-only builds ignore it
        guard let m = llama_model_load_from_file(url.path, mp) else { throw BridgeError.loadFailed }
        model = m
        loadedURL = url
    }

    private func makeContext(_ m: OpaquePointer) -> OpaquePointer? {
        var cp = llama_context_default_params()
        cp.n_ctx = 4096
        cp.n_batch = 512
        let cores = Int32(ProcessInfo.processInfo.processorCount)
        cp.n_threads = max(2, cores - 2)
        cp.n_threads_batch = cp.n_threads
        return llama_init_from_model(m, cp)
    }

    private func dropState() {
        if let model { llama_model_free(model) }
        model = nil
        loadedURL = nil
    }

    deinit { dropState() }
}
#endif

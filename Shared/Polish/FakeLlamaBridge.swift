import Foundation

/// Demo-mode stand-in for `LlamaCppBridge`: same protocol, no weights.
///
/// It rewrites the draft the way the real prompt asks for - filler removed,
/// clauses split one per line with a `• ` bullet - which is exactly the shape
/// `PolishPrompts` requests, so the parts that consume the answer (guardrail,
/// keyword post-check, result screen, history, paste) are all exercised for
/// real. Only the language model is missing.
///
/// Deterministic on purpose: no sampling, no randomness, so a screenshot or a
/// test is reproducible. Output is always labelled 示範 by `LlamaPolishEngine`.
struct FakeLlamaBridge: LlamaBridge {
    var displayName: String { "Aurink 1 (fake)" }
    var isSimulated: Bool { true }

    /// Pretend to think for a moment so the 潤飾中 state is visible and the
    /// result screen's 用時 figure is not 0.0s.
    var latency: Duration = .milliseconds(280)

    func generate(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) async throws -> String {
        try await Task.sleep(for: latency)
        // The last user turn is the draft; earlier turns are the worked pairs,
        // exactly as a real chat template would present them.
        guard let draft = messages.last(where: { $0.role == .user })?.content else {
            throw PolishEngineError.emptyInput
        }
        let text = Self.rewrite(draft)
        let capped = String(text.prefix(max(1, maxNewTokens)))
        guard !capped.isEmpty else { throw PolishEngineError.emptyInput }
        return capped
    }

    /// Rule-based "rewrite". Reuses the shipped rule engine so the demo cannot
    /// produce text the real pipeline would never produce, then lays out the
    /// clauses the way the prompt asks (one point per line).
    static func rewrite(_ draft: String) -> String {
        let cleaned = RulePolish.polish(draft).text
        let clauses = cleaned
            .split(whereSeparator: { "，,。;;、".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard clauses.count > 1 else { return cleaned }
        return clauses.map { "• " + $0 }.joined(separator: "\n")
    }
}

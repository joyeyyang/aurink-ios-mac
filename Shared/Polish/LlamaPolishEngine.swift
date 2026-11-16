import Foundation

/// What the Swift side needs from llama.cpp. Implemented once the GGUF runtime
/// is linked (SPM `llama.cpp`, or the hushkey C core) and injected in one line:
/// `PolishModel(bridge: MyLlamaBridge())`.
///
/// Warm rule: hushkey unloaded after every reply because a resident 2B cost it
/// ~1.8 GB. With mmap the OS reclaims those pages under pressure, so a bridge
/// MAY keep the model mapped between calls - dictation polishes come in bursts,
/// and skipping the load + prompt re-eval is the biggest LLM win (see the perf
/// notes: load and the worked-pair prompt dominate a short call). The bridge
/// MUST free the model on `unload()` (result screen dismissed, app background,
/// memory warning) and MUST NOT keep it alive across backgrounding. A stateless
/// bridge that loads per call stays valid: the default `unload()` is a no-op.
protocol LlamaBridge: Sendable {
    func generate(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) async throws -> String
    /// Drop any resident model context. Default no-op for load-per-call bridges.
    func unload() async
    /// True only for demo/fake bridges whose output is not real inference. A
    /// protocol REQUIREMENT, not an extension default: members that exist only
    /// in an extension are statically dispatched on `any LlamaBridge`, so the
    /// demo engine would never be seen.
    var isSimulated: Bool { get }
    /// Short tag for callers that cannot name a catalog tier.
    var displayName: String { get }
}

extension LlamaBridge {
    func unload() async {}
}

/// Finds the GGUF the user actually chose.
///
/// One source of truth: `ModelCatalog` names the file, `ModelManager` downloads
/// it into `AppPaths.modelsDir`, and the selected catalog id lives in the same
/// settings suite the picker writes. An earlier version scanned two directories
/// the downloader never wrote to - and only their top level, while every file
/// sits under `llm/` - so a fully downloaded model was never found and the app
/// fell back to rules forever.
struct PolishModelLocator: Sendable {
    /// App Group shared with the keyboard extension.
    /// Matches the repo's bundle IDs (com.joyeyyang.aurink.*); update together
    /// with them if they change.
    static let suiteName = "group.com.joyeyyang.aurink"
    /// Same key `SettingsStore.llmModelID` persists the model choice under.
    static let selectionKey = "llmModelID"

    /// The GGUF of the selected polish tier, or nil when it is not on disk.
    func activeModelURL() -> URL? {
        if let spec = selectedSpec(), exists(at: url(for: spec)) { return url(for: spec) }
        // Not the selected one: any downloaded polish model still beats rules.
        for spec in ModelCatalog.all where spec.role == .llm {
            if exists(at: url(for: spec)) { return url(for: spec) }
        }
        return nil
    }

    /// Which tier is selected right now (falls back to the catalog default).
    func selectedModel() -> AurinkModelID? {
        AurinkModelID.forSpec(selectedSpec()?.id ?? ModelCatalog.defaultLLMID)
    }

    func url(for spec: ModelSpec) -> URL {
        AppPaths.modelsDir.appendingPathComponent(spec.file)
    }

    /// Path of the selected tier whether or not it has been downloaded, for
    /// callers that need the path rather than the file.
    func selectedSpecURL() -> URL? {
        selectedSpec().map { url(for: $0) }
    }

    private func selectedSpec() -> ModelSpec? {
        let id = AppPaths.defaults.string(forKey: Self.selectionKey) ?? ModelCatalog.defaultLLMID
        guard let spec = ModelCatalog.spec(id), spec.role == .llm else {
            return ModelCatalog.spec(ModelCatalog.defaultLLMID)
        }
        return spec
    }

    private func exists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

/// The real polish engine: on-device GGUF through llama.cpp, prompts ported from
/// hushkey. Until a bridge and a model file both exist it reports unavailable
/// and the pipeline uses the rule fallback - it never invents output.
struct LlamaPolishEngine: PolishEngine {
    let bridge: (any LlamaBridge)?
    let locator: PolishModelLocator
    /// Resolved by the caller (PolishModel reads ModelManager on the main actor).
    /// When nil the locator fallback runs, which looks in the App Group Models
    /// folders - the app's downloader writes to AppPaths.modelsDir/llm, so the
    /// app path always goes through the resolved URL.
    var resolvedModelURL: URL?

    init(bridge: (any LlamaBridge)? = nil, locator: PolishModelLocator = PolishModelLocator()) {
        self.bridge = bridge
        self.locator = locator
    }

    private var modelURL: URL? { resolvedModelURL ?? locator.activeModelURL() }

    /// The tag on the result screen: which Aurink 1 tier produced the text.
    var displayName: String {
        guard let tier = locator.selectedModel() else { return bridge?.displayName ?? "LOCAL GGUF" }
        return "\(tier.displayName) \(tier.parameters)"
    }
    /// Available when a runtime is linked *and* its weights are on disk. The demo
    /// bridge has no weights to find, so it is available as soon as it is injected.
    var isAvailable: Bool {
        guard let bridge else { return false }
        return bridge.isSimulated ? true : modelURL != nil
    }

    func polish(_ request: PolishRequest) async throws -> PolishResult {
        let raw = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw PolishEngineError.emptyInput }
        guard let bridge else { throw PolishEngineError.engineUnavailable("llama.cpp 尚未連結") }
        let modelURL: URL
        if bridge.isSimulated {
            // Nothing to load, but the call still carries the path the real bridge
            // would open, so the seam is exercised with a realistic value.
            modelURL = locator.selectedSpecURL()
                ?? AppPaths.modelsDir.appendingPathComponent("llm/aurink-1-pro.gguf")
        } else {
            guard let found = self.modelURL else { throw PolishEngineError.modelNotInstalled }
            modelURL = found
        }
        let started = Date()
        let output: String
        do {
            output = try await bridge.generate(
                messages: PolishPrompts.messages(for: request),
                maxNewTokens: PolishPrompts.maxNewTokens,
                modelURL: modelURL
            )
        } catch {
            throw PolishEngineError.inferenceFailed(String(describing: error))
        }
        guard let cleaned = PolishGuardrail.validate(output, input: raw) else {
            throw PolishEngineError.inferenceFailed("模型回覆未通過檢查")
        }
        let tier = locator.selectedModel()
        return PolishResult(
            text: cleaned,
            mode: request.mode,
            engineName: bridge.isSimulated
                ? "\(AurinkDemoMode.marker) · \(tier?.displayName ?? displayName)"
                : displayName,
            usedFallback: false,
            removedFillers: 0,   // the model does not count its own edits
            sentenceBreaks: 0,
            elapsed: Date().timeIntervalSince(started),
            caveat: bridge.isSimulated ? AurinkDemoMode.explanation : nil
        )
    }
}

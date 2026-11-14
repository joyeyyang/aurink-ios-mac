import Foundation

/// What the Swift side needs from llama.cpp. This is the seam the whole
/// GGUF layer hangs off: the real runtime is linked once (`LlamaCppBridge`,
/// see `Shared/Polish/LlamaCppBridge.swift`) and injected in one line -
/// `PolishModel(bridge: LlamaCppBridge())` - and nothing else in the app
/// changes. `FakeLlamaBridge` implements the same protocol so the pipeline can
/// be walked end to end with no weights on the device.
///
/// One call = load the model, run the chat, drop the model. hushkey measured
/// why: a resident 2B costs ~1.8 GB on an iPhone, so the worker loads on demand
/// and frees after each reply. Keep that rule here.
protocol LlamaBridge: Sendable {
    /// Shown on the result screen next to the text.
    var displayName: String { get }
    /// True for the demo bridge, whose output the UI must label.
    ///
    /// These two must be *requirements*, not extension-only members: a bridge is
    /// always held as `any LlamaBridge`, and a member declared only in an
    /// extension is dispatched statically against the existential, so every
    /// implementation would silently read back the default (this made the demo
    /// bridge invisible and the app fall back to rules).
    var isSimulated: Bool { get }
    func generate(messages: [LlamaMessage], maxNewTokens: Int, modelURL: URL) async throws -> String
}

extension LlamaBridge {
    var displayName: String { "LOCAL GGUF" }
    var isSimulated: Bool { false }
}

/// Finds the GGUF the user actually chose.
///
/// One source of truth: `ModelCatalog` names the file, `ModelManager` downloads
/// it into `AppPaths.modelsDir`, and the selected catalog id lives in the same
/// settings suitethe picker writes. This used to scan two directories that the
/// downloader never wrote to - and only their top level, while every file sits
/// under `llm/` - so a fully downloaded model was never found and the app fell
/// back to rules forever.
struct PolishModelLocator: Sendable {
    /// App Group shared with the keyboard extension.
    /// Matches the repo's bundle IDs (com.joyeyyang.aurink.*); update together
    /// with them if they change.
    static let suiteName = "group.com.joyeyyang.aurink"
    /// Same key `SettingsStore.llmModelID` persists the model choice under.
    static let selectionKey = "llmModelID"

    private let fileManager = FileManager.default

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
        fileManager.fileExists(atPath: url.path)
    }
}

/// The real polish engine: on-device GGUF through llama.cpp, prompts ported from
/// hushkey. Until a bridge and a model file both exist it reports unavailable
/// and the pipeline uses the rule fallback - it never invents output.
struct LlamaPolishEngine: PolishEngine {
    let bridge: (any LlamaBridge)?
    let locator: PolishModelLocator

    init(bridge: (any LlamaBridge)? = nil, locator: PolishModelLocator = PolishModelLocator()) {
        self.bridge = bridge
        self.locator = locator
    }

    /// The tag on the result screen: which Aurink 1 tier produced the text.
    var displayName: String {
        guard let tier = locator.selectedModel() else { return bridge?.displayName ?? "LOCAL GGUF" }
        return "\(tier.displayName) \(tier.parameters)"
    }
    /// Available when a runtime is linked *and* its weights are on disk. The demo
    /// bridge has no weights to find, so it is available as soon as it is injected.
    var isAvailable: Bool {
        guard let bridge else { return false }
        return bridge.isSimulated ? true : locator.activeModelURL() != nil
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
            guard let found = locator.activeModelURL() else { throw PolishEngineError.modelNotInstalled }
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
        guard let cleaned = PolishGuardrail.validate(output) else {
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

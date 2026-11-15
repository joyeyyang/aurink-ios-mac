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
}

extension LlamaBridge {
    func unload() async {}
}

/// Finds the active GGUF on disk. Models are downloaded on first launch, never
/// bundled (hushkey's manifest rule). The model manager (slice E) writes the
/// chosen filename to `selectionKey` in the App Group defaults; with no choice
/// made, any downloaded .gguf wins over none.
struct PolishModelLocator: Sendable {
    /// App Group shared with the keyboard extension - slices C and E reuse this id.
    /// Matches the repo's placeholder bundle IDs (com.example.aurink.*); update
    /// together with them when the real bundle ID lands.
    static let suiteName = "group.com.joyeyyang.aurink"
    static let selectionKey = "aurink.polish.modelFile"

    func activeModelURL() -> URL? {
        let dirs = candidateDirs()
        let fm = FileManager.default
        if let name = UserDefaults(suiteName: Self.suiteName)?.string(forKey: Self.selectionKey),
           !name.isEmpty {
            for dir in dirs {
                let url = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { return url }
            }
        }
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            let ggufs = files.filter { $0.lowercased().hasSuffix(".gguf") }.sorted()
            if let first = ggufs.first { return dir.appendingPathComponent(first) }
        }
        return nil
    }

    private func candidateDirs() -> [URL] {
        var dirs: [URL] = []
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.suiteName) {
            dirs.append(group.appendingPathComponent("Models", isDirectory: true))
        }
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            dirs.append(docs.appendingPathComponent("Models", isDirectory: true))
        }
        return dirs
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

    var displayName: String { "LOCAL GGUF" }
    var isAvailable: Bool { bridge != nil && modelURL != nil }

    func polish(_ request: PolishRequest) async throws -> PolishResult {
        let raw = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw PolishEngineError.emptyInput }
        guard let bridge else { throw PolishEngineError.engineUnavailable("llama.cpp 尚未連結") }
        guard let modelURL else { throw PolishEngineError.modelNotInstalled }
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
        return PolishResult(
            text: cleaned,
            mode: request.mode,
            engineName: displayName,
            usedFallback: false,
            removedFillers: 0,   // the model does not count its own edits
            sentenceBreaks: 0,
            elapsed: Date().timeIntervalSince(started),
            caveat: nil
        )
    }
}

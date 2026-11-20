import Foundation
import Observation

/// One finished run, handed to history storage (slice E) via `PolishModel.onRecord`.
struct PolishRecord: Identifiable, Equatable, Codable, Sendable {
    var id: UUID
    var date: Date
    var raw: String
    var polished: String
    var modeDescription: String
    var engineName: String
    var usedFallback: Bool
    var audioDuration: Double?
    var elapsed: Double
}

/// The glue between ASR text and the result screen.
///
/// Flow: the recorder flow (slices A/C) calls `polish(raw:audioDuration:)` with
/// the ASR transcript; the model parses a spoken translation command, picks the
/// GGUF engine when a bridge + model exist and rules otherwise, runs it, and the
/// result screen redraws. Storage (E) observes via `onRecord`; the shell (E)
/// owns the single instance and passes it to `ResultScreen(model:)`.
@MainActor @Observable
final class PolishModel {
    enum Phase: Sendable {
        case idle
        case working
        case done
        case failed
    }

    private(set) var phase: Phase = .idle
    /// The ASR transcript as spoken, command included - shown in the 原文 block.
    private(set) var rawText = ""
    private(set) var audioDuration: TimeInterval?
    /// Spots the recogniser flagged as unsure (whisper candidates). Displayed
    /// on the result screen; nothing auto-changes them.
    private(set) var uncertain: [String] = []
    /// The spoken command that was stripped, when one matched (e.g. 「翻成英文」).
    private(set) var lastCommand: String?
    private(set) var failure: String?

    /// Register the polish pass writes in; the settings screen (slice E) sets it
    /// through `setTone`, which also persists the choice for the next launch.
    private(set) var tone: PolishTone
    /// Hotwords / names forwarded into the model prompt.
    var keywordsHint = ""
    /// Substitutions made by the keyword layers in the last run; each can be undone.
    private(set) var keywordChanges: [KeywordChange] = []
    /// Milliseconds spent per layer in the last run.
    private(set) var timings = StageTimings()
    /// Slice E: persist these into history. Called once per finished run.
    var onRecord: ((PolishRecord) -> Void)?

    private var refineResult: PolishResult?
    private var translations: [PolishLanguage: PolishResult] = [:]
    private(set) var showingTranslation: PolishLanguage?
    private var workingText = ""
    private var lastMode: PolishMode = .refine(.normal)

    @ObservationIgnored private let bridgeOverride: (any LlamaBridge)?
    @ObservationIgnored private let locator: PolishModelLocator
    @ObservationIgnored private let fallback = FallbackPolishEngine()

    /// Resolved per run, not once: 示範模式 can be switched on while the app is
    /// running, and the very next take should use it. Building the engine is
    /// cheap (a bridge handle plus a locator); loading the GGUF is not, and that
    /// belongs to the bridge.
    private var llama: LlamaPolishEngine {
        let bridge = bridgeOverride ?? (AurinkDemoMode.isOn ? FakeLlamaBridge() : nil)
        return LlamaPolishEngine(bridge: bridge, locator: locator)
    }

    init(bridge: (any LlamaBridge)? = nil, locator: PolishModelLocator = PolishModelLocator()) {
        // The real app passes LlamaCppBridge() here once llama.cpp is linked, and
        // nothing else moves; demo mode swaps in the fake GGUF runtime.
        bridgeOverride = bridge
        self.locator = locator
        let saved = UserDefaults(suiteName: PolishModelLocator.suiteName)?
            .string(forKey: "aurink.polish.tone")
        tone = PolishTone(raw: saved)
    }

    /// The result to display: the translation while one is selected, else the refine.
    var result: PolishResult? {
        if let lang = showingTranslation { return translations[lang] ?? refineResult }
        return refineResult
    }

    func setTone(_ newTone: PolishTone) {
        tone = newTone
        UserDefaults(suiteName: PolishModelLocator.suiteName)?
            .set(newTone.rawValue, forKey: "aurink.polish.tone")
    }

    /// Entry point for the recorder flow: ASR text in, pipeline runs.
    func polish(raw: String, audioDuration: TimeInterval? = nil, candidates: [String] = []) async {
        rawText = raw
        self.audioDuration = audioDuration
        uncertain = candidates
        refineResult = nil
        translations = [:]
        showingTranslation = nil
        failure = nil
        keywordChanges = []
        timings = StageTimings()
        var corrected = raw
        let settings = SettingsStore.shared
        let keywords = KeywordLayer.texts
        if settings.keywordCorrection, !keywords.isEmpty {
            let t0 = Date()
            let c = KeywordLayer.correct(raw, keywords: keywords, automaticPhonetic: settings.keywordAutoPhonetic)
            timings.correctionMs = Date().timeIntervalSince(t0) * 1000
            corrected = c.text
            keywordChanges = c.changes
        }
        let parsed = PolishCommand.parse(corrected, defaultMode: .refine(tone))
        workingText = parsed.text
        lastCommand = parsed.matched
        await run(mode: parsed.mode)
    }

    /// The EN / 原文 toggle on the result screen. Cached translations do not re-run.
    func translate(_ language: PolishLanguage) async {
        guard !workingText.isEmpty else { return }
        if translations[language] != nil {
            showingTranslation = language
            return
        }
        await run(mode: .translate(language))
    }

    func showOriginal() { showingTranslation = nil }

    func retry() async { await run(mode: lastMode) }

    /// Drops a warm bridge context (load-per-call bridges ignore it). Called
    /// from reset; the shell should also call it on background/memory warning.
    func unloadModel() {
        guard let bridgeOverride else { return }
        Task { await bridgeOverride.unload() }
    }

    func reset() {
        unloadModel()
        phase = .idle
        rawText = ""
        workingText = ""
        audioDuration = nil
        uncertain = []
        lastCommand = nil
        failure = nil
        refineResult = nil
        translations = [:]
        showingTranslation = nil
        keywordChanges = []
        timings = StageTimings()
    }

    /// Puts back what the speaker said at one keyword substitution.
    func undoKeywordChange(_ id: UUID) {
        guard let i = keywordChanges.firstIndex(where: { $0.id == id }) else { return }
        let change = keywordChanges[i]
        if var r = refineResult, let range = r.text.range(of: change.keyword) {
            r.text.replaceSubrange(range, with: change.original)
            refineResult = r
        }
        KeywordLayer.learn(original: change.original, keyword: change.keyword)
        keywordChanges.remove(at: i)
    }

    // MARK: - engine run

    private func run(mode: PolishMode) async {
        let text = workingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            phase = .failed
            failure = "沒有辨識到語音內容"
            return
        }
        phase = .working
        failure = nil
        lastMode = mode
        let settings = SettingsStore.shared
        let keywords = KeywordLayer.texts
        // Keywords are no longer put into the model prompt: the 2B model only
        // copied worked pairs, it never judged meaning, so the prompt hint did
        // more harm than good. Classification happens before polish, in
        // KeywordLayer.correct; the post-check below is the only model-side
        // guard that remains.
        let request = PolishRequest(
            text: text, mode: mode, audioDuration: audioDuration, keywordsHint: ""
        )
        // Model path comes from ModelManager (the catalog the downloader uses);
        // the locator falls back to the selected catalog spec on disk.
        var llamaResolved = llama
        llamaResolved.resolvedModelURL = ModelManager.shared.llmPath(selectedID: settings.llmModelID)
        let engine: any PolishEngine
        if settings.polishWithModel && llamaResolved.isAvailable {
            engine = llamaResolved        } else {
            engine = fallback
        }
        do {
            var result = try await engine.polish(request)
            timings.polishMs = result.elapsed * 1000
            // One line per run: which engine actually produced the text. This is
            // how a silent rule-fallback (model missing, engine not linked) is
            // told apart from a model that ran, without a debugger.
            AurinkBridge.diag("polish",
                              "engine=\(result.engineName) fallback=\(result.usedFallback) ms=\(Int(result.elapsed * 1000)) chars=\(result.text.count)")
            // Say why the model did not run: rule polish only tidies, it never
            // rewrites, and silently showing "規則潤飾" made that look like a bug.
            if result.usedFallback, result.caveat == nil, case .refine = mode {
                if !settings.polishWithModel {
                    result.caveat = "模型潤飾已關閉，只做基本整理（不會改寫句子）"
                } else if !llamaResolved.isAvailable {
                    // Two very different causes: the engine was never linked into
                    // this build (AURINK_LLAMA off) or the GGUF file is missing.
                    // Telling a user with a downloaded model to download it looks
                    // like a bug, so name the real one.
                    result.caveat = llamaResolved.bridge == nil
                        ? "這個版本沒有連結潤飾引擎，只做基本整理（不會改寫句子）"
                        : "尚未下載潤飾模型，只做基本整理（不會改寫句子）"
                }
            }
            if !keywords.isEmpty, case .refine = mode, !result.usedFallback {
                let t1 = Date()
                let check = KeywordPostCheck.verify(input: text, output: result.text, keywords: keywords,
                                                    automaticPhonetic: settings.keywordAutoPhonetic)
                timings.checkMs = Date().timeIntervalSince(t1) * 1000
                if check.rejected {
                    var fb = try await fallback.polish(PolishRequest(text: text, mode: mode, audioDuration: audioDuration))
                    fb.caveat = "模型改動了關鍵字,已撤回,改用規則潤飾"
                    result = fb
                } else {
                    result.text = check.text
                    keywordChanges += check.changes
                }
            }
            if !result.usedFallback, case .refine = mode {
                // Guarded spans: keywords the correction layer put in must survive the model.
                let guarded = keywordChanges.filter { $0.source != "llm" }.map { $0.keyword }
                if !KeywordPostCheck.keepsGuarded(output: result.text, guarded: guarded) {
                    var fb = try await fallback.polish(PolishRequest(text: text, mode: mode, audioDuration: audioDuration))
                    fb.caveat = "模型改掉了已校正的關鍵字,已撤回,改用規則潤飾"
                    result = fb
                }
            }
            finish(result, mode: mode)
        } catch let error as PolishEngineError {
            await recover(error, request: request, mode: mode)
        } catch {
            phase = .failed
            failure = String(describing: error)
        }
    }

    private func recover(_ error: PolishEngineError, request: PolishRequest, mode: PolishMode) async {
        switch error {
        case .emptyInput:
            phase = .failed
            failure = "沒有辨識到語音內容"
        case .engineUnavailable(let reason):
            if case .translate = mode {
                // Never fake a translation: show the raw text with the reason.
                finish(PolishResult(
                    text: request.text, mode: mode, engineName: fallback.displayName,
                    usedFallback: true, removedFillers: 0, sentenceBreaks: 0,
                    elapsed: 0, caveat: "\(reason)\u{FF0C}\u{5148}\u{986f}\u{793a}\u{539f}\u{6587}"
                ), mode: mode)
            } else {
                await fallbackWithCaveat("\u{6a21}\u{578b}\u{66ab}\u{4e0d}\u{53ef}\u{7528}\u{FF0C}\u{4ee5}\u{898f}\u{5247}\u{6f64}\u{98fe}", request: request, mode: mode)
            }
        case .modelNotInstalled:
            if case .translate(let language) = mode {
                finish(PolishResult(
                    text: request.text, mode: mode, engineName: fallback.displayName,
                    usedFallback: true, removedFillers: 0, sentenceBreaks: 0,
                    elapsed: 0, caveat: "\u{5c1a}\u{672a}\u{4e0b}\u{8f09}\u{6a21}\u{578b}\u{FF0C}\u{7121}\u{6cd5}\u{7ffb}\u{8b6f}\u{6210}\(language.label)\u{FF0C}\u{5148}\u{986f}\u{793a}\u{539f}\u{6587}"
                ), mode: mode)
            } else {
                await fallbackWithCaveat("\u{5c1a}\u{672a}\u{4e0b}\u{8f09}\u{6a21}\u{578b}\u{FF0C}\u{4ee5}\u{898f}\u{5247}\u{6f64}\u{98fe}", request: request, mode: mode)
            }
        case .inferenceFailed(let message):
            await fallbackWithCaveat("模型推論失敗\u{FF0C}改用規則潤飾 (\(message))", request: request, mode: mode)
        }
    }

    private func fallbackWithCaveat(_ caveat: String, request: PolishRequest, mode: PolishMode) async {
        do {
            var result = try await fallback.polish(request)
            result.caveat = caveat
            finish(result, mode: mode)
        } catch {
            phase = .failed
            failure = caveat
        }
    }

    private func finish(_ result: PolishResult, mode: PolishMode) {
        switch mode {
        case .refine:
            refineResult = result
            showingTranslation = nil
        case .translate(let language):
            translations[language] = result
            showingTranslation = language
        }
        phase = .done
        onRecord?(PolishRecord(
            id: UUID(),
            date: Date(),
            raw: rawText,
            polished: result.text,
            modeDescription: result.mode.description,
            engineName: result.engineName,
            usedFallback: result.usedFallback,
            audioDuration: audioDuration,
            elapsed: result.elapsed
        ))
    }
}

import Foundation

/// 語氣 (register) the polish pass writes in.
///
/// Mirrors `Tone` in hushkey's rust/core_engine/src/llm.rs: same three values,
/// same "unknown means normal" rule, because the value crosses UserDefaults and,
/// once the model is linked, the bridge to the GGUF worker. Neither boundary is
/// type-checked, and a typo there must not cost the user a dictation.
enum PolishTone: String, CaseIterable, Sendable {
    case casual
    case normal
    case formal

    init(raw: String?) {
        switch raw?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "casual": self = .casual
        case "formal": self = .formal
        default: self = .normal
        }
    }

    var label: String {
        switch self {
        case .casual: return "輕鬆"
        case .normal: return "一般"
        case .formal: return "正式"
        }
    }
}

/// Target of an explicit translation request. zh-TW and en match hushkey's two
/// translation prompts; ja is new here (same prompt shape, no worked pairs yet).
enum PolishLanguage: String, CaseIterable, Sendable {
    case zhTW = "zh-TW"
    case en = "en"
    case ja = "ja"

    var label: String {
        switch self {
        case .zhTW: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        }
    }
}

/// What one run of the pipeline does with the raw ASR text.
enum PolishMode: Equatable, Sendable {
    case refine(PolishTone)
    case translate(PolishLanguage)

    var description: String {
        switch self {
        case .refine(let tone): return "潤飾 · \(tone.label)"
        case .translate(let lang): return "翻譯 · \(lang.label)"
        }
    }
}

struct PolishRequest: Sendable {
    var text: String
    var mode: PolishMode
    /// ASR audio length in seconds, carried only for display ("ASR · 00:42").
    var audioDuration: TimeInterval?
    /// Hotwords / names from settings, forwarded into the model prompt.
    var keywordsHint: String = ""
}

struct PolishResult: Sendable {
    var text: String
    var mode: PolishMode
    /// Human-readable engine tag for the result screen ("LOCAL GGUF" / "規則潤飾").
    var engineName: String
    /// True when the on-device model did NOT produce this text (rule fallback or
    /// untouched raw text). The result screen never hides this.
    var usedFallback: Bool
    /// Filler tokens removed, when the engine can count them (0 = not counted).
    var removedFillers: Int
    /// Sentence breaks in the output, when the engine can count them.
    var sentenceBreaks: Int
    /// Wall time of just the engine call.
    var elapsed: TimeInterval
    /// Set when the run could not fully do what was asked (e.g. translate with no
    /// model installed). Shown on the result screen; the text is never presented
    /// as something it is not.
    var caveat: String?
}

enum PolishEngineError: Error, Equatable, Sendable {
    case emptyInput
    case modelNotInstalled
    case engineUnavailable(String)
    case inferenceFailed(String)
}

/// One polish backend. Implementations: `LlamaPolishEngine` (GGUF via llama.cpp)
/// and `FallbackPolishEngine` (rules, no model). The pipeline prefers the first
/// available one, so the app works today and upgrades itself when the model lands.
protocol PolishEngine: Sendable {
    var displayName: String { get }
    var isAvailable: Bool { get }
    func polish(_ request: PolishRequest) async throws -> PolishResult
}

/// Shared output rule ported from hushkey's `tidy_output`: the text is inserted
/// at a cursor, where a trailing full stop is noise. Interior punctuation is not
/// touched, and a question keeps its ？/?. Every engine's output passes through
/// here exactly once, in the guardrail.
enum PolishOutputTidy {
    static func tidy(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, last == "。" || last == "." {
            t.removeLast()
            t = t.trimmingCharacters(in: .whitespaces)
        }
        return t
    }
}

/// Remark openers a small model emits instead of the text when it gets confused
/// (hushkey's guardrail.rs measured these; an answer starting with one is the
/// model talking about the job, not doing it). A rejected answer makes the
/// pipeline fall back to rules instead of typing "好的,我已經幫你改好了" into
/// the user's document.
enum PolishGuardrail {
    private static let bannedOpeners = [
        "以下是", "很抱歉", "好的", "沒問題", "收到",
        "Sure", "Here is", "I'm sorry", "I am sorry",
    ]

    /// Validates one model reply and returns the text to show, or nil to fall
    /// back to rules. Three reject rules on top of the banned openers:
    ///   - a `<think>` block: with no usable answer after it the reply is
    ///     rejected; a well-formed `<think>...</think>` followed by an answer
    ///     keeps only the answer
    ///   - language flip: the reply's dominant script differs from the input's
    ///     (e.g. Chinese in, English reasoning out)
    ///   - empty after tidying
    static func validate(_ output: String, input: String? = nil) -> String? {
        var t = PolishOutputTidy.tidy(output)
        if t.range(of: "<think>", options: .caseInsensitive) != nil {
            if let close = t.range(of: "</think>", options: .caseInsensitive) {
                t = PolishOutputTidy.tidy(String(t[close.upperBound...]))
            } else {
                return nil   // thinking out loud, never got to the answer
            }
        }
        guard !t.isEmpty else { return nil }
        for opener in bannedOpeners where t.hasPrefix(opener) { return nil }
        if let input, languageFlipped(input: input, output: t) { return nil }
        return t
    }

    /// True when the input is dominated by one script (CJK vs Latin) and the
    /// output by the other. Digits and punctuation don't vote.
    private static func languageFlipped(input: String, output: String) -> Bool {
        let i = scriptCounts(input), o = scriptCounts(output)
        guard i.cjk + i.latin >= 8, o.cjk + o.latin >= 8 else { return false }
        let inputCJK = i.cjk * 2 >= i.cjk + i.latin
        let outputCJK = o.cjk * 2 >= o.cjk + o.latin
        return inputCJK != outputCJK
    }

    private static func scriptCounts(_ s: String) -> (cjk: Int, latin: Int) {
        var cjk = 0, latin = 0
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF: cjk += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        return (cjk, latin)
    }
}

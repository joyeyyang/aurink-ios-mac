import Foundation

// Keyword layers for Aurink. Two independent, conservative layers:
//   1. KeywordCorrector  - post-correction by pinyin, on the raw ASR text.
//   2. KeywordInjector   - hints for the polish prompt, gated by the same pinyin match,
//                          plus KeywordPostCheck that reverts any substitution the model made
//                          that the gate did not allow.
// Rule of both layers: a listed keyword never overrides what was said. Every change is
// recorded as a KeywordChange so the result screen can show it and undo it.

/// One substitution the keyword layers made (or the model made and the check accepted).
struct KeywordChange: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    /// What was said (the ASR text at that spot).
    var original: String
    /// The listed keyword that now stands in the text.
    var keyword: String
    /// "pinyin" for post-correction, "llm" for a model substitution the check accepted.
    var source: String
}

enum KeywordList {
    /// Settings store the list as one string: one keyword per line, or separated by commas.
    static func parse(_ raw: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        let seps = CharacterSet(charactersIn: "\n,\u{FF0C}\u{3001};\u{FF1B}")
        for part in raw.components(separatedBy: seps) {
            let k = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if k.count >= 2, !seen.contains(k) {
                seen.insert(k)
                out.append(k)
            }
        }
        return out
    }
}

/// Bridge to the slice-f keyword engine (Shared/Keywords). One store for the app, filled from
/// the keyword list in settings. The engine decides what is safe; this layer only adapts it.
enum KeywordLayer {
    static let store: KeywordStore = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let s = KeywordStore(fileURL: dir.appendingPathComponent("aurink-keywords.json"))
        // First launch only: the owner's approved, non-common-word seeds.
        if !UserDefaults.standard.bool(forKey: "keywordsSeeded") {
            ObservedKeywordSeeds.seedOwnerDefaults(into: s)
            UserDefaults.standard.set(true, forKey: "keywordsSeeded")
        }
        // One-time migration of the old plain-text list from Settings into the store.
        if !UserDefaults.standard.bool(forKey: "keywordsMigrated") {
            sync(KeywordList.parse(UserDefaults.standard.string(forKey: "keywords") ?? ""), into: s)
            UserDefaults.standard.set(true, forKey: "keywordsMigrated")
        }
        return s
    }()

    /// The store is the single source of truth: enabled keywords only.
    static var texts: [String] { store.entries.filter { $0.isEnabled }.map { $0.text } }

    // MARK: - Usage data (app targets only)

    /// 教育部《國語辭典簡編本》詞目白名單（`iOS/Resources/moe_headwords.txt`）。
    /// 放在 iOS/、macOS/ 底下，所以鍵盤擴充拿不到，拿到的是 `.empty`。
    static let lexicon: KeywordLexicon = {
        guard let url = Bundle.main.url(forResource: "moe_headwords", withExtension: "txt"),
              let data = try? Data(contentsOf: url) else { return .empty }
        return KeywordLexicon(headwords: String(decoding: data, as: UTF8.self))
    }()

    /// 詞性機率查表（`iOS/Resources/aurink_pos_zh.sqlite`），唯讀開啟。
    static let pos: KeywordPOS = {
        guard let url = Bundle.main.url(forResource: "aurink_pos_zh", withExtension: "sqlite"),
              let pos = KeywordPOS(url: url) else { return .empty }
        return pos
    }()

    /// The classifier data. When this is usable, pinyin candidates are decided
    /// by `KeywordUsageClassifier`; otherwise the corrector falls back to the
    /// static guard lexicon.
    static let usageGate = KeywordUsageGate(lexicon: lexicon, pos: pos)

    static func correctorOptions(automaticPhonetic: Bool) -> KeywordCorrector.Options {
        var o = KeywordCorrector.Options()
        o.automaticPhonetic = automaticPhonetic
        if usageGate.isUsable { o.usageGate = usageGate }
        return o
    }

    /// Diagnostic: one line per phonetic candidate (heard -> keyword, cost,
    /// classifier verdict, action). `-aurinkPolishProbe` prints these.
    static func explain(_ text: String, keywords: [String],
                        store: KeywordStore = KeywordLayer.store,
                        automaticPhonetic: Bool = true) -> [String] {
        let opts = correctorOptions(automaticPhonetic: automaticPhonetic)
        let wanted = Set(keywords)
        return KeywordCorrector(store: store, options: opts).explain(text).filter { line in
            guard let arrow = line.range(of: " -> "), let bar = line.range(of: " | ") else { return false }
            return wanted.contains(String(line[arrow.upperBound..<bar.lowerBound]))
        }
    }

    /// Pays the one-off setup cost off the main thread.
    ///
    /// `correct()` runs on the main actor as the first step of every take, and it
    /// is what triggers two lazy tables: the store (read from disk, plus the
    /// one-time seed/migration) and `PinyinTable` (a base64 blob decoded into a
    /// codepoint dictionary). Together they measured ~30 ms on the first
    /// dictation after launch - a visible hitch exactly when the user is waiting
    /// for their words. Calling this from a background task at launch moves it
    /// off that path; by the time anyone speaks, the tables are built.
    ///
    /// Safe to call more than once, and safe off the main actor: `static let`
    /// initialisation is `swift_once`, and nothing here mutates the store.
    static func warmUp() {
        _ = store.entries
        // Touch a few characters that need the full table: a polyphone, a
        // Taiwan reading, and the guard lexicon's first word.
        for ch in "聽重垃公司" { _ = PinyinTable.readings(of: ch) }
        // Open the POS database and load the headword whitelist so the first
        // dictation does not pay for it.
        _ = lexicon.contains("質疑")
        _ = pos.tags(for: "中山")
    }

    /// Fire-and-forget form for the launch path.
    static func warmUpInBackground() {
        Task.detached(priority: .utility) { warmUp() }
    }

    static func sync(_ keywords: [String], into store: KeywordStore = KeywordLayer.store) {
        for k in keywords where !store.entries.contains(where: { $0.text == k }) {
            _ = store.add(text: k)
        }
    }

    /// Layer 1. Automatic replacements only; review-only suggestions stay out of the text.
    static func correct(_ text: String, keywords: [String],
                        store: KeywordStore = KeywordLayer.store,
                        automaticPhonetic: Bool = false) -> (text: String, changes: [KeywordChange]) {
        var opts = KeywordCorrector.Options()
        opts.automaticPhonetic = automaticPhonetic
        if usageGate.isUsable { opts.usageGate = usageGate }
        let r = KeywordCorrector(store: store, options: opts).correct(text)
        let changes = r.spans.map {
            KeywordChange(original: $0.original, keyword: $0.replacement, source: $0.rule.rawValue)
        }
        return (r.corrected, changes)
    }

    /// Spots in `text` where `keyword` sounds like what was said: applied spans plus
    /// review-only suggestions. Used by the gate and the post-check.
    nonisolated(unsafe) private static var cache: (key: String, result: KeywordCorrection)?

    /// One corrector run per text and store state (the gate and post-check share it).
    private static func analysis(of text: String, store: KeywordStore,
                                 automaticPhonetic: Bool = false) -> KeywordCorrection {
        let sig = store.entries.map { "\($0.text)|\($0.isEnabled)|\($0.aliases.count)|\($0.learnedErrors.count)" }.joined(separator: ";") + "|auto=" + String(automaticPhonetic)
        let key = text + "\u{1}" + sig
        if let c = cache, c.key == key { return c.result }
        var opts = KeywordCorrector.Options()
        opts.automaticPhonetic = automaticPhonetic
        if usageGate.isUsable { opts.usageGate = usageGate }
        let r = KeywordCorrector(store: store, options: opts).correct(text)
        cache = (key, r)
        return r
    }

    static func spots(in text: String, keyword: String,
                      store: KeywordStore = KeywordLayer.store,
                      automaticPhonetic: Bool = false) -> [String] {
        let r = analysis(of: text, store: store, automaticPhonetic: automaticPhonetic)
        var out = r.spans.filter { $0.replacement == keyword }.map { $0.original }
        out += r.suppressed.filter { $0.suggested == keyword && $0.reason != .commonWord }.map { $0.original }
        return out
    }

    /// Undo = the user says what was said was right: teach the store this mis-hearing.
    static func learn(original: String, keyword: String, store: KeywordStore = KeywordLayer.store) {
        _ = store.learnFromEdit(original: original, corrected: keyword)
    }
}

struct KeywordSpot { var original: String }

enum KeywordInjector {
    static let cap = 20

    /// Layer 2a. Only keywords that are already in the text or sound like something in it are
    /// passed to the model, at most `cap` of them. Everything else stays out of the prompt, so
    /// the model is never tempted to use a keyword the speaker did not say.
    static func gate(text: String, keywords: [String], cap: Int = KeywordInjector.cap) -> [String] {
        var out: [String] = []
        for k in keywords {
            if out.count >= cap { break }
            if text.range(of: k, options: .caseInsensitive) != nil
                || !KeywordLayer.spots(in: text, keyword: k).isEmpty {
                out.append(k)
            }
        }
        return out
    }

    /// The text placed into the polish prompt. It says hints only, and never to override.
    static func promptLine(_ gated: [String]) -> String {
        gated.joined(separator: "、")
    }
}

struct KeywordCheckResult: Sendable {
    var text: String
    var changes: [KeywordChange]
    /// True when the model's output could not be made safe. The caller falls back to rules.
    var rejected: Bool
}

enum KeywordPostCheck {
    /// Layer 2b. For every listed keyword: the output may contain it at most as often as the input
    /// did, plus once per spot where the gate allowed a swap. An extra occurrence is reverted to
    /// what was said; if it cannot be reverted, the whole model output is rejected.
    static func verify(input: String, output: String, keywords: [String],
                       automaticPhonetic: Bool = false) -> KeywordCheckResult {
        var text = output
        var changes: [KeywordChange] = []
        for k in keywords {
            let inCount = occurrences(of: k, in: input)
            let allowed = KeywordLayer.spots(in: input, keyword: k, automaticPhonetic: automaticPhonetic).map { KeywordSpot(original: $0) }
            var outCount = occurrences(of: k, in: text)
            let budget = inCount + allowed.count
            if outCount <= budget {
                // accepted substitutions are recorded so they can be undone
                var extra = outCount - inCount
                var idx = 0
                while extra > 0, idx < allowed.count {
                    changes.append(KeywordChange(original: allowed[idx].original, keyword: k, source: "llm"))
                    idx += 1
                    extra -= 1
                }
                continue
            }
            // too many: revert the surplus, using what was said at the gated spots when we have it
            var revertPool = allowed.map { $0.original }
            while outCount > budget {
                guard let repl = revertPool.popLast(), let r = text.range(of: k, options: .backwards) else {
                    return KeywordCheckResult(text: output, changes: [], rejected: true)
                }
                text.replaceSubrange(r, with: repl)
                outCount -= 1
            }
        }
        return KeywordCheckResult(text: text, changes: changes, rejected: false)
    }

    /// True when every guarded keyword the correction layer wrote is still in the model output.
    static func keepsGuarded(output: String, guarded: [String]) -> Bool {
        guarded.allSatisfy { output.contains($0) }
    }

    static func occurrences(of needle: String, in hay: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var n = 0
        var from = hay.startIndex
        while let r = hay.range(of: needle, range: from..<hay.endIndex) {
            n += 1
            from = r.upperBound
        }
        return n
    }
}

/// Time spent in each layer of the last dictation, in milliseconds (nil = layer off or not run).
struct StageTimings: Equatable, Sendable {
    var correctionMs: Double?
    var gateMs: Double?
    var polishMs: Double?
    var checkMs: Double?

    var summary: String {
        var parts: [String] = []
        if let v = correctionMs { parts.append(String(format: "校正 %.1fms", v)) }
        if let v = gateMs { parts.append(String(format: "篩選 %.1fms", v)) }
        if let v = polishMs { parts.append(String(format: "潤飾 %.0fms", v)) }
        if let v = checkMs { parts.append(String(format: "檢查 %.1fms", v)) }
        return parts.joined(separator: " · ")
    }
}

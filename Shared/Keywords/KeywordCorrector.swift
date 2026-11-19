import Foundation

/// Pinyin/phonetic post-correction of ASR output against the user's keyword
/// list. Pure Swift, fully offline, millisecond-scale.
///
/// Pipeline position (see README):
///   Dolphin text -> ChineseNormalize-agnostic pinyin match -> this corrector
///   -> protected spans -> LLM polish (keywords as hints only) -> span check
///
/// Design rules that make it safe (user's explicit steering):
/// - only ever rewrite TOWARD the keyword list; general homophone "fixes" are
///   never attempted (的/得/地, 在/再 stay as spoken);
/// - replace only on strong evidence: tone-aware fuzzy pinyin with thresholds
///   that get stricter for shorter and riskier keywords;
/// - a window that is itself a common valid word is never overwritten;
/// - ambiguous matches (two keywords near-tied) are suppressed, not guessed;
/// - every applied correction is returned as a span so the UI can show it and
///   the user can undo it, and every near-miss is returned as a suppressed
///   candidate so nothing happens silently.
final class KeywordCorrector: KeywordCorrecting {

    struct Options: Sendable {
        /// Master switch; binds to the settings toggle.
        var isEnabled = true
        /// Similarity is not semantic evidence. Default to suggestions.
        var automaticPhonetic = false
        /// Single-character keywords only participate when this is true, and
        /// then only on tone-exact matches.
        var allowSingleCharacter = false
        /// Average per-syllable cost ceilings. Stricter for short keywords
        /// (less evidence per match) and for high-risk keywords.
        var thresholdLong = 0.26       // 3+ syllables
        var thresholdTwoSyllable = 0.12
        var thresholdTight = 0.11      // high-risk keywords, learned errors
        /// Best candidate must beat the runner-up for the same span by this.
        var ambiguityMargin = 0.10
        /// When set, pinyin candidates are decided by KeywordUsageClassifier
        /// (syntax + POS table + headword lexicon) instead of the static guard
        /// lexicon. `automaticPhonetic` still narrows which candidates reach
        /// the gate: off = exact homophones only, on = all within threshold.
        var usageGate: KeywordUsageGate?
    }

    let store: KeywordStore
    var options: Options

    init(store: KeywordStore, options: Options = Options()) {
        self.store = store
        self.options = options
    }

    // MARK: - Public

    func correct(_ text: String) -> KeywordCorrection {
        guard options.isEnabled, !text.isEmpty else {
            return KeywordCorrection(original: text, corrected: text, spans: [], suppressed: [])
        }
        let chars = Array(text)
        var candidates = collectCandidates(chars)

        // Best first: lower cost, then longer span.
        candidates.sort { a, b in
            if a.cost != b.cost { return a.cost < b.cost }
            return (a.end - a.start) > (b.end - b.start)
        }

        var used = [Bool](repeating: false, count: chars.count)
        // Existing correct keyword spellings are protected from competing aliases.
        for entry in store.entries where entry.isEnabled {
            let canonical = Array(entry.text)
            guard !canonical.isEmpty, canonical.count <= chars.count else { continue }
            for start in 0...(chars.count - canonical.count) {
                let end = start + canonical.count
                if String(chars[start..<end]) == entry.text {
                    for offset in start..<end { used[offset] = true }
                }
            }
        }
        var chosen: [Candidate] = []
        var suppressed: [SuppressedCandidate] = []

        for c in candidates {
            if (c.start..<c.end).contains(where: { used[$0] }) { continue }
            // Ambiguity: another keyword near-tied on the exact same span.
            let runnerUp = candidates.first { $0.start == c.start && $0.end == c.end && $0.keywordID != c.keywordID }
            if let rival = runnerUp, rival.cost - c.cost < options.ambiguityMargin {
                suppressed.append(SuppressedCandidate(
                    range: c.start..<c.end, original: c.window, suggested: c.replacement,
                    keywordID: c.keywordID, reason: .ambiguous))
                continue
            }
            // Usage gate: the classifier is the only authority for phonetic
            // rewrites. Sound-alike score alone never replaces text.
            if let gate = options.usageGate, c.rule == .pinyin {
                if !options.automaticPhonetic && c.cost > 0.0001 {
                    suppressed.append(SuppressedCandidate(
                        range: c.start..<c.end, original: c.window, suggested: c.replacement,
                        keywordID: c.keywordID, reason: .needsReview,
                        detail: String(format: "音近 cost=%.3f，未開音近自動替換", c.cost)))
                    continue
                }
                let v = KeywordUsageClassifier.classify(
                    text: text, range: c.start..<c.end, spoken: c.window,
                    lexicon: gate.lexicon, pos: gate.pos)
                switch v.usage {
                case .properName:
                    chosen.append(c)
                    for i in c.start..<c.end { used[i] = true }
                case .commonWord:
                    suppressed.append(SuppressedCandidate(
                        range: c.start..<c.end, original: c.window, suggested: c.replacement,
                        keywordID: c.keywordID, reason: .commonWord, detail: v.reason))
                case .abstain:
                    suppressed.append(SuppressedCandidate(
                        range: c.start..<c.end, original: c.window, suggested: c.replacement,
                        keywordID: c.keywordID, reason: .needsReview, detail: v.reason))
                }
                continue
            }
            // Guard lexicon: never overwrite a common valid word.
            if KeywordGuardLexicon.commonWords.contains(ChineseNormalize.toTraditional(c.window)) ||
               KeywordGuardLexicon.commonEnglish.contains(c.window.lowercased()) {
                suppressed.append(SuppressedCandidate(
                    range: c.start..<c.end, original: c.window, suggested: c.replacement,
                    keywordID: c.keywordID, reason: .commonWord))
                continue
            }
            if !options.automaticPhonetic && c.rule != .learned && c.rule != .alias && c.cost > 0.0001 {
                // "Same sound" is not the risky part: an average cost of 0 means
                // every syllable matched exactly, tone included, which is what the
                // 關鍵字校正 switch promises. Near hits (a tone slip, a merged
                // initial) stay suggestions until 音近自動替換 is turned on.
                suppressed.append(SuppressedCandidate(range: c.start..<c.end, original: c.window, suggested: c.replacement, keywordID: c.keywordID, reason: .needsReview))
                continue
            }
            chosen.append(c)
            for i in c.start..<c.end { used[i] = true }
        }

        // Apply back to front so earlier offsets stay valid.
        var out: [Character] = []
        var cursor = 0
        var spans: [CorrectedSpan] = []
        for c in chosen.sorted(by: { $0.start < $1.start }) {
            out.append(contentsOf: chars[cursor..<c.start])
            let offset = out.count
            let replacement = Array(c.replacement)
            out.append(contentsOf: replacement)
            cursor = c.end
            spans.append(CorrectedSpan(
                range: offset..<(offset + replacement.count),
                original: c.window, replacement: c.replacement,
                keywordID: c.keywordID, averageCost: c.cost, rule: c.rule))
        }
        out.append(contentsOf: chars[cursor..<chars.count])
        spans.sort { $0.range.lowerBound < $1.range.lowerBound }

        return KeywordCorrection(
            original: text, corrected: String(out),
            spans: spans, suppressed: suppressed)
    }

    // MARK: - Diagnostics

    /// One line per phonetic candidate: what was heard, what it would become,
    /// the match cost, the classifier verdict, and the action it would take.
    /// Used by `-aurinkPolishProbe`.
    func explain(_ text: String) -> [String] {
        guard let gate = options.usageGate else { return [] }
        let chars = Array(text)
        var lines: [String] = []
        for c in collectCandidates(chars) where c.rule == .pinyin {
            let v = KeywordUsageClassifier.classify(
                text: text, range: c.start..<c.end, spoken: c.window,
                lexicon: gate.lexicon, pos: gate.pos)
            let action: String
            switch v.usage {
            case .properName: action = "replace"
            case .commonWord: action = "keep"
            case .abstain: action = "suggest"
            }
            lines.append("\(c.window) -> \(c.replacement) | cost=\(String(format: "%.3f", c.cost)) | \(v.usage.rawValue)（\(v.reason)）| \(action)")
        }
        return lines
    }

    // MARK: - Candidate collection

    private struct Candidate {
        var start: Int
        var end: Int
        var cost: Double
        var keywordID: UUID
        var rule: CorrectionRule
        var window: String
        var replacement: String
    }

    private struct ChineseForm {
        var lattice: [[PinyinSyllable]]
        var threshold: Double
        var rule: CorrectionRule
    }

    private func collectCandidates(_ chars: [Character]) -> [Candidate] {
        var result: [Candidate] = []
        let entries = store.entries.filter { $0.isEnabled }

        // Text lattices are shared across keywords.
        let textLattices: [[PinyinSyllable]] = chars.map { PinyinTable.readings(of: $0) }

        for entry in entries {
            // Chinese forms: keyword itself, Chinese aliases, learned errors.
            var forms: [ChineseForm] = []
            let baseThreshold = threshold(forLength: entry.pinyinLattice.count, risk: entry.risk)
            if isAllHan(entry.text) {
                forms.append(ChineseForm(lattice: entry.pinyinLattice, threshold: baseThreshold, rule: .pinyin))
            }

            for form in forms {
                let n = form.lattice.count
                guard n > 0 else { continue }
                if n == 1 && !options.allowSingleCharacter { continue }
                guard chars.count >= n else { continue }
                for i in 0...(chars.count - n) {
                    var coversHan = true
                    for j in i..<(i + n) where textLattices[j].isEmpty { coversHan = false; break }
                    guard coversHan else { continue }
                    let window = String(chars[i..<(i + n)])
                    if ChineseNormalize.toTraditional(window) == ChineseNormalize.toTraditional(entry.text) {
                        continue // already correct
                    }
                    if let cost = windowCost(textLattices, at: i, form.lattice, ceiling: form.threshold * Double(n)) {
                        result.append(Candidate(
                            start: i, end: i + n, cost: cost / Double(n),
                            keywordID: entry.id, rule: form.rule,
                            window: window, replacement: entry.text))
                    }
                }
            }

            // Literal user aliases/errors work across scripts and lengths.
            for form in entry.aliases + entry.learnedErrors where !form.isEmpty {
                let f = Array(form)
                if f.count == 1 && !options.allowSingleCharacter { continue }
                guard chars.count >= f.count else { continue }
                for start in 0...(chars.count - f.count) {
                    let end = start + f.count
                    guard ChineseNormalize.toTraditional(String(chars[start..<end])).lowercased() == ChineseNormalize.toTraditional(form).lowercased() else { continue }
                    if ChineseNormalize.isASCIIWordChar(f[0]) {
                        if start > 0 && ChineseNormalize.isASCIIWordChar(chars[start - 1]) { continue }
                        if end < chars.count && ChineseNormalize.isASCIIWordChar(chars[end]) { continue }
                    }
                    let window = String(chars[start..<end])
                    if window == entry.text { continue }
                    result.append(Candidate(start: start, end: end, cost: 0, keywordID: entry.id,
                        rule: entry.learnedErrors.contains(form) ? .learned : .alias, window: window, replacement: entry.text))
                }
            }

            // English forms: keyword itself if ASCII, ASCII aliases/errors.
            var enForms: [(String, CorrectionRule)] = []
            if isAllASCIIWord(entry.text) { enForms.append((entry.text, .english)) }


            for (form, rule) in enForms {
                result.append(contentsOf: englishCandidates(chars, form: form, entry: entry, rule: rule))
            }
        }
        return result
    }

    /// Threshold for a pinyin-path form: tighter for short keywords and for
    /// keywords that sound exactly like a common word.
    private func threshold(forLength n: Int, risk: KeywordEntry.Risk) -> Double {
        if risk == .highRisk { return options.thresholdTight }
        switch n {
        case 1: return 0.0  // tone-exact only, and only when opted in
        case 2: return options.thresholdTwoSyllable
        default: return options.thresholdLong
        }
    }

    /// Average-cost match of equal-length lattices with early exit.
    /// Returns the total cost when within the ceiling, else nil.
    private func windowCost(_ textLattices: [[PinyinSyllable]], at start: Int,
                            _ keywordLattice: [[PinyinSyllable]], ceiling: Double) -> Double? {
        var total = 0.0
        for offset in 0..<keywordLattice.count {
            var best = 1.0
            for a in textLattices[start + offset] {
                for b in keywordLattice[offset] {
                    let c = Pinyin.cost(a, b)
                    if c < best { best = c }
                }
            }
            total += best
            if total > ceiling { return nil }
        }
        return total
    }

    // MARK: - English path

    private func isAllHan(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { ChineseNormalize.isHan($0) }
    }

    private func isAllASCIIWord(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { ChineseNormalize.isASCIIWordChar($0) }
    }

    private func englishCandidates(_ chars: [Character], form: String,
                                   entry: KeywordEntry, rule: CorrectionRule) -> [Candidate] {
        let formLetters = form.lowercased()
        let maxDist: Int = formLetters.count <= 4 ? 0 : (formLetters.count <= 8 ? 1 : 2)

        // ASCII runs (word chars + internal spaces).
        var runs: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            if ChineseNormalize.isASCIIWordChar(chars[i]) {
                var j = i
                while j < chars.count, ChineseNormalize.isASCIIWordChar(chars[j]) || chars[j] == " " { j += 1 }
                runs.append(i..<j)
                i = j
            } else {
                i += 1
            }
        }

        var result: [Candidate] = []
        for run in runs {
            // Word tokens inside the run, with offsets.
            var words: [(offset: Int, text: String)] = []
            var w = run.lowerBound
            while w < run.upperBound {
                if ChineseNormalize.isASCIIWordChar(chars[w]) {
                    var e = w
                    while e < run.upperBound, ChineseNormalize.isASCIIWordChar(chars[e]) { e += 1 }
                    words.append((w, String(chars[w..<e])))
                    w = e
                } else {
                    w += 1
                }
            }
            guard !words.isEmpty else { continue }
            for startIdx in 0..<words.count {
                let lastIdx = min(words.count, startIdx + 3)
                for endIdx in (startIdx + 1)...lastIdx {
                    let spanLetters = words[startIdx..<endIdx].map { $0.text }.joined().lowercased()
                    guard abs(spanLetters.count - formLetters.count) <= maxDist else { continue }
                    let d = levenshtein(spanLetters, formLetters)
                    guard d <= maxDist else { continue }
                    // A real English word the user typed/said stays untouched.
                    if spanLetters != formLetters,
                       KeywordGuardLexicon.commonEnglish.contains(spanLetters) { continue }
                    let s0 = words[startIdx].offset
                    let e0 = words[endIdx - 1].offset + words[endIdx - 1].text.count
                    let window = String(chars[s0..<e0])
                    if window == form { continue } // already exact
                    result.append(Candidate(
                        start: s0, end: e0, cost: Double(d) / Double(max(formLetters.count, 1)),
                        keywordID: entry.id, rule: rule, window: window, replacement: entry.text))
                }
            }
        }
        return result
    }

    private func levenshtein(_ a: String, _ b: String) -> Int {
        let xs = Array(a), ys = Array(b)
        if xs.isEmpty { return ys.count }; if ys.isEmpty { return xs.count }
        if abs(xs.count - ys.count) > 3 { return 99 }
        var dp = [Int](0...ys.count)
        for i in 1...xs.count {
            var prev = dp[0]
            dp[0] = i
            for j in 1...ys.count {
                let tmp = dp[j]
                dp[j] = min(dp[j] + 1, dp[j - 1] + 1, prev + (xs[i - 1] == ys[j - 1] ? 0 : 1))
                prev = tmp
            }
        }
        return dp[ys.count]
    }
}

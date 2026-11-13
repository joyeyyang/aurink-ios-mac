import Foundation

/// Rule-based polish that runs with no model installed: removes clear filler,
/// collapses stuttered repeats, tidies punctuation. It is deliberately
/// conservative - a rule that deletes a real word is worse than a filler left
/// standing, so anything ambiguous (a mid-clause 那個, a mid-sentence "like")
/// stays. Translation is NOT faked: it throws, and the pipeline shows the raw
/// text with a note instead.
struct FallbackPolishEngine: PolishEngine {
    let displayName = "規則潤飾"
    let isAvailable = true

    func polish(_ request: PolishRequest) async throws -> PolishResult {
        let raw = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw PolishEngineError.emptyInput }
        if case .translate(let language) = request.mode {
            throw PolishEngineError.engineUnavailable("翻譯成\(language.label)需要本機模型")
        }
        let started = Date()
        let outcome = RulePolish.polish(raw)
        return PolishResult(
            text: outcome.text,
            mode: request.mode,
            engineName: displayName,
            usedFallback: true,
            removedFillers: outcome.removedFillers,
            sentenceBreaks: outcome.sentenceBreaks,
            elapsed: Date().timeIntervalSince(started),
            caveat: nil
        )
    }
}

/// Pure string transforms behind `FallbackPolishEngine`, kept separate so the
/// rules can be tested without the async engine wrapper.
enum RulePolish {
    struct Outcome: Equatable, Sendable {
        var text: String
        var removedFillers: Int
        var sentenceBreaks: Int
    }

    /// Interjections safe to drop at a clause start (they are never content there).
    private static let zhClauseFillers = ["就是說", "呃", "嗯", "欸", "誒", "齁", "哎", "唉"]
    /// Fillers that are real words unless the speaker paused after them
    /// (「那個,下週三」 is a filler; 「那個案子」 is a demonstrative and stays).
    private static let zhPausedFillers = ["那個呢", "這個呢", "就是", "那個"]
    /// Never real words anywhere.
    private static let zhAnywhereFillers = ["呃呃", "嗯嗯"]
    private static let zhBoundary: Set<Character> = [",", "\u{3002}", "\u{FF0C}", ".", "!", "\u{FF01}", "?", "\u{FF1F}", "\u{3001}", ";", "\u{FF1B}", ":", "\u{FF1A}", " ", "\n", "\t"]
    private static let enAnywhereFillers: Set<String> = ["um", "uh", "umm", "uhh", "erm", "er", "hmm"]
    private static let enClauseFillers: Set<String> = ["basically", "actually", "literally"]
    private static let enClauseBigrams: Set<String> = ["you know", "i mean"]

    static func polish(_ raw: String) -> Outcome {
        var removed = 0
        var text = raw.replacingOccurrences(of: "\u{3000}", with: " ")

        // 1. Anywhere fillers (zh phrases, en whole words).
        for filler in zhAnywhereFillers {
            removed += countOccurrences(of: filler, in: text)
            text = text.replacingOccurrences(of: filler, with: "")
        }

        // 2. Clause-initial zh fillers; removing one can expose another, so loop.
        text = removeClauseFillers(text, removed: &removed)

        // 3. English fillers, word-based so punctuation and case do not matter.
        text = removeEnglishFillers(text, removed: &removed)

        // 4. Stuttered repeats: CJK units with optional inner space (我我 / 我 我),
        //    then English words ("the the").
        text = collapseCJKRepeats(text, removed: &removed)
        text = collapseEnglishRepeats(text, removed: &removed)

        // 5. Punctuation and spacing.
        text = tidyPunctuation(text)

        let breaks = text.filter { "\u{3002}.!?\u{FF01}\u{FF1F}".contains($0) }.count
        return Outcome(text: PolishOutputTidy.tidy(text), removedFillers: removed, sentenceBreaks: breaks)
    }

    private static func countOccurrences(of needle: String, in haystack: String) -> Int {
        var count = 0
        var from = haystack.startIndex
        while let r = haystack.range(of: needle, range: from..<haystack.endIndex) {
            count += 1
            from = r.upperBound
        }
        return count
    }

    private static func removeClauseFillers(_ input: String, removed: inout Int) -> String {
        var chars = Array(input)
        var changed = true
        while changed {
            changed = false
            // Paused fillers first (longer), then plain interjections.
            for filler in zhPausedFillers + zhClauseFillers {
                let f = Array(filler)
                guard !f.isEmpty, chars.count >= f.count else { continue }
                var i = 0
                while i + f.count <= chars.count {
                    let atBoundary = i == 0 || zhBoundary.contains(chars[i - 1])
                    guard atBoundary, Array(chars[i..<i + f.count]) == f else { i += 1; continue }
                    let after = i + f.count
                    let paused = after >= chars.count || zhBoundary.contains(chars[after])
                    let isPausedFiller = zhPausedFillers.contains(filler)
                    // Paused fillers need a pause after them; interjections just the boundary.
                    guard isPausedFiller ? paused : true else { i += 1; continue }
                    chars.removeSubrange(i..<after)
                    // Swallow one separator left behind so "，呃，好" becomes "，好".
                    if i < chars.count, chars[i] == "," || chars[i] == " " { chars.remove(at: i) }
                    removed += 1
                    changed = true
                }
            }
        }
        return String(chars)
    }

    private static func asciiWord(_ token: String) -> String {
        String(token.unicodeScalars.filter { CharacterSet.letters.contains($0) })
    }

    private static func endsClause(_ token: String) -> Bool {
        guard let last = token.last else { return false }
        return ".,!?\u{FF0C}\u{3002}\u{FF01}\u{FF1F}\u{3001};:\u{FF1B}\u{FF1A}".contains(last)
    }

    private static func removeEnglishFillers(_ input: String, removed: inout Int) -> String {
        let words = input.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var out: [String] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            let norm = asciiWord(w).lowercased()
            let atClauseStart = out.isEmpty || endsClause(out.last!) || w.allSatisfy { !$0.isASCII }
            if !norm.isEmpty, enAnywhereFillers.contains(norm) {
                removed += 1
                i += 1
                continue
            }
            if !norm.isEmpty, atClauseStart, enClauseFillers.contains(norm) {
                removed += 1
                i += 1
                continue
            }
            if !norm.isEmpty, atClauseStart, i + 1 < words.count {
                let pair = (norm + " " + asciiWord(words[i + 1]).lowercased())
                if enClauseBigrams.contains(pair) {
                    removed += 1
                    i += 2
                    continue
                }
            }
            out.append(w)
            i += 1
        }
        return out.joined(separator: " ")
    }

    private static func collapseCJKRepeats(_ input: String, removed: inout Int) -> String {
        // First glue "我 我" into "我我" so the repeat check sees it.
        var chars = removeSpacesBetweenCJK(Array(input))
        for unit in 1...4 {
            var i = 0
            while i + 2 * unit <= chars.count {
                let first = Array(chars[i..<i + unit])
                let second = Array(chars[i + unit..<i + 2 * unit])
                if first == second, first.contains(where: PolishPrompts.isCJK) {
                    chars.removeSubrange(i + unit..<i + 2 * unit)
                    removed += 1
                    i += unit // keep one, look past it; 哈哈哈哈 collapses to 哈哈, not 哈
                } else {
                    i += 1
                }
            }
        }
        return String(chars)
    }

    private static func collapseEnglishRepeats(_ input: String, removed: inout Int) -> String {
        let words = input.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var out: [String] = []
        for w in words {
            let norm = asciiWord(w).lowercased()
            if !norm.isEmpty, let last = out.last, asciiWord(last).lowercased() == norm {
                removed += 1
                continue
            }
            out.append(w)
        }
        return out.joined(separator: " ")
    }

    private static func removeSpacesBetweenCJK(_ chars: [Character]) -> [Character] {
        var out: [Character] = []
        for (i, c) in chars.enumerated() {
            if c == " ", i > 0, i + 1 < chars.count,
               PolishPrompts.isCJK(chars[i - 1]), PolishPrompts.isCJK(chars[i + 1]) {
                continue
            }
            out.append(c)
        }
        return out
    }

    private static func tidyPunctuation(_ input: String) -> String {
        var t = input
        for p in ["\u{3002}", ",", "\u{FF0C}", "!", "\u{FF01}", "?", "\u{FF1F}"] {
            while t.contains(p + p) { t = t.replacingOccurrences(of: p + p, with: p) }
        }
        for p in [",", "\u{3002}", "\u{FF0C}", ".", "!", "?", "\u{FF01}", "\u{FF1F}"] {
            t = t.replacingOccurrences(of: " " + p, with: String(p))
        }
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        // Separators stranded at the very start by filler removal.
        while let first = t.first, " ,\u{3001}\u{FF0C}\u{3002};:\u{FF1B}\u{FF1A}".contains(first) { t.removeFirst() }
        // A separator directly before a sentence end (",。") collapses to the end.
            for end in ["\u{3002}", ".", "!", "?", "\u{FF01}", "\u{FF1F}"] {
                for sep in [",", "\u{FF0C}", "\u{3001}", " "] {
                t = t.replacingOccurrences(of: sep + end, with: end)
            }
        }
        return t
    }
}

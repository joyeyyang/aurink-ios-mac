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

enum Pinyin {
    static func isHan(_ c: Character) -> Bool {
        guard let s = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        return (0x4E00...0x9FFF).contains(Int(s.value)) || (0x3400...0x4DBF).contains(Int(s.value))
    }

    /// Toned pinyin of one Han character (lowercase, e.g. "tīng"), nil for anything else.
    /// Uses the system Mandarin transcription, which picks one reading per character:
    /// heteronyms (e.g. 行, 樂) may read differently than the speaker meant, so the matcher
    /// below only ever uses this to ALLOW a match, never to rewrite on weak evidence.
    static func toned(_ c: Character) -> String? {
        guard isHan(c) else { return nil }
        guard let t = String(c).applyingTransform(.mandarinToLatin, reverse: false) else { return nil }
        let s = t.trimmingCharacters(in: .whitespaces).lowercased().precomposedStringWithCanonicalMapping
        return s.isEmpty ? nil : s
    }

    static func stripped(_ toned: String) -> String {
        (toned.applyingTransform(.stripDiacritics, reverse: false) ?? toned).lowercased()
    }

    /// 1...4, or 5 for neutral tone.
    static func tone(_ toned: String) -> Int {
        for ch in toned.unicodeScalars {
            switch ch {
            case "ā", "ē", "ī", "ō", "ū", "ǖ": return 1
            case "á", "é", "í", "ó", "ú", "ǘ": return 2
            case "ǎ", "ě", "ǐ", "ǒ", "ǔ", "ǚ": return 3
            case "à", "è", "ì", "ò", "ù", "ǜ": return 4
            default: continue
            }
        }
        return 5
    }
}

/// A place in the text where a listed keyword sounds the same as what was said.
struct KeywordCandidate: Equatable, Sendable {
    /// Character offset into the text and length in characters.
    var offset: Int
    var length: Int
    var original: String
    var keyword: String
}

enum KeywordMatcher {
    /// Common words that a keyword must never replace. A homophone window that overlaps
    /// one of these is skipped: the speaker most likely meant the common word.
    static let commonWords: [String] = [
        "是的", "事的", "時間", "實踐", "實在", "現在", "先在", "已經", "以經", "因為", "應為", "所以", "可以", "可已",
        "如果", "但是", "然後", "而且", "或者", "還是", "什麼", "怎麼", "這個", "那個", "這樣", "那樣", "一個", "一些",
        "我們", "你們", "他們", "大家", "自己", "知道", "覺得", "認為", "需要", "應該", "可能", "已知", "一直", "一定",
        "工作", "公司", "學校", "老師", "同學", "朋友", "家人", "今天", "明天", "昨天", "早上", "晚上", "下午", "中午",
        "喜歡", "開始", "結束", "問題", "答案", "方法", "結果", "原因", "理由", "意思", "地方", "東西", "事情", "時候",
        "聽說", "聽到", "聽見", "聽寫", "聽筆記", "筆記", "記得", "忘記", "記錄", "紀錄", "測試", "試試", "使用", "用戶",
        "資料", "數據", "檔案", "文件", "網路", "網站", "電話", "手機", "電腦", "程式", "系統", "軟體", "硬體", "設定",
        "看看", "想想", "說說", "做做", "好的", "不是", "沒有", "不要", "不會", "不能", "不用", "不好", "很好", "非常",
        "比賽", "比較", "比如", "比例", "比起", "謝謝", "對不起", "沒關係", "再見", "你好", "早安", "晚安", "請問", "麻煩", "拜託", "抱歉",
    ]

    /// Finds windows in `text` that sound exactly like `keyword` (same syllables AND same
    /// tones) but are not the keyword itself and do not touch a common word.
    /// Non-Han keywords (Latin names such as "Cloudflare") never match by sound: the ASR
    /// writes them in Latin letters or not at all, and guessing would be unsafe.
    static func candidates(in text: String, keyword: String) -> [KeywordCandidate] {
        let kchars = Array(keyword)
        let n = kchars.count
        guard n >= 2, kchars.allSatisfy({ Pinyin.isHan($0) }) else { return [] }
        let ktoned = kchars.compactMap { Pinyin.toned($0) }
        guard ktoned.count == n else { return [] }
        let tchars = Array(text)
        guard tchars.count >= n else { return [] }

        let protected = protectedRanges(tchars: tchars, text: text)
        var out: [KeywordCandidate] = []
        var i = 0
        while i + n <= tchars.count {
            let window = Array(tchars[i..<(i + n)])
            if window.allSatisfy({ Pinyin.isHan($0) }), window != kchars {
                var same = true
                for j in 0..<n {
                    guard let wt = Pinyin.toned(window[j]) else { same = false; break }
                    // same syllable and same tone, character by character
                    if Pinyin.stripped(wt) != Pinyin.stripped(ktoned[j]) || Pinyin.tone(wt) != Pinyin.tone(ktoned[j]) {
                        same = false
                        break
                    }
                }
                if same, !overlaps(i, n, protected) {
                    out.append(KeywordCandidate(offset: i, length: n, original: String(window), keyword: keyword))
                    i += n
                    continue
                }
            }
            i += 1
        }
        return out
    }

    private static func protectedRanges(tchars: [Character], text: String) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        for w in commonWords {
            let wc = Array(w)
            guard wc.count <= tchars.count else { continue }
            var i = 0
            while i + wc.count <= tchars.count {
                if Array(tchars[i..<(i + wc.count)]) == wc { ranges.append(i..<(i + wc.count)) }
                i += 1
            }
        }
        return ranges
    }

    private static func overlaps(_ start: Int, _ len: Int, _ ranges: [Range<Int>]) -> Bool {
        let r = start..<(start + len)
        return ranges.contains { $0.overlaps(r) }
    }
}

enum KeywordCorrector {
    /// Layer 1. Replaces a window with a listed keyword only when the sound matches exactly
    /// (syllables and tones), the window is not part of a common word, and exactly one keyword
    /// claims the window. If two keywords claim the same spot it is ambiguous, so nothing changes.
    static func correct(_ text: String, keywords: [String]) -> (text: String, changes: [KeywordChange]) {
        var claims: [Int: [KeywordCandidate]] = [:]
        for k in keywords {
            for c in KeywordMatcher.candidates(in: text, keyword: k) { claims[c.offset, default: []].append(c) }
        }
        var chosen: [KeywordCandidate] = []
        for (_, list) in claims where list.count == 1 { chosen.append(list[0]) }
        chosen.sort { $0.offset < $1.offset }
        // drop overlaps (keep the earlier one)
        var kept: [KeywordCandidate] = []
        var end = -1
        for c in chosen where c.offset >= end {
            kept.append(c)
            end = c.offset + c.length
        }
        guard !kept.isEmpty else { return (text, []) }
        var chars = Array(text)
        for c in kept.reversed() {
            chars.replaceSubrange(c.offset..<(c.offset + c.length), with: Array(c.keyword))
        }
        let changes = kept.map { KeywordChange(original: $0.original, keyword: $0.keyword, source: "pinyin") }
        return (String(chars), changes)
    }
}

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
                || !KeywordMatcher.candidates(in: text, keyword: k).isEmpty {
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
    static func verify(input: String, output: String, keywords: [String]) -> KeywordCheckResult {
        var text = output
        var changes: [KeywordChange] = []
        for k in keywords {
            let inCount = occurrences(of: k, in: input)
            let allowed = KeywordMatcher.candidates(in: input, keyword: k)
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

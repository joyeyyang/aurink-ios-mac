import Foundation

/// What the matched token is doing in this sentence.
///
/// Pronunciation score alone can never decide this: many name pairs are exact
/// homophones (里奧/李奧, 中山/鐘山, 質疑/知頤 all score 1.00), so a high score
/// is only a filter. This type is the second opinion - syntax and a headword
/// whitelist - and it is the only thing allowed to authorise a rewrite.
enum KeywordUsage: String, Sendable, Equatable {
    /// Name position (person, brand, product, place): safe to rewrite.
    case properName
    /// Ordinary word (verb, degree adverb, passive, ...): never rewrite.
    case commonWord
    /// No evidence either way: keep the text, offer a one-tap suggestion.
    case abstain
}

struct KeywordVerdict: Equatable, Sendable {
    var usage: KeywordUsage
    var reason: String
}

/// What the pipeline should do with one candidate.
enum KeywordDecision: String, Sendable, Equatable {
    case replace
    case keep
    /// Keep the text, but surface the keyword so the user can apply it.
    case suggest
}

/// Headword whitelist built from 教育部《國語辭典簡編本》.
///
/// The dictionary is CC BY-ND 3.0 TW: entries are used byte-for-byte and only
/// the headword column is indexed here (see Vendor/moe-concised). It is a
/// learner's dictionary of ~44k headwords, so "not listed" does NOT mean "not a
/// word" - workplace vocabulary (窗口, 群組, 排程) and all place names are
/// missing. That is why an unlisted token is never rewritten on its own.
struct KeywordLexicon: Sendable {

    private let words: Set<String>

    static let empty = KeywordLexicon(words: [])

    init(words: Set<String>) {
        self.words = words
    }

    /// Loads the generated TSV (`headword \t bopomofo \t pinyin`, sorted).
    /// Only the first column is read; malformed lines are skipped.
    init(tsvContentsOf url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        self.init(tsv: String(decoding: data, as: UTF8.self))
    }

    init(tsv: String) {
        var set = Set<String>()
        set.reserveCapacity(50_000)
        for line in tsv.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            set.insert(String(line[line.startIndex..<tab]))
        }
        self.words = set
    }

    /// Headword-only list, one word per line (moe_headwords.txt).
    init(headwords: String) {
        var set = Set<String>()
        set.reserveCapacity(50_000)
        for line in headwords.split(separator: "\n") {
            set.insert(String(line))
        }
        self.words = set
    }

    var count: Int { words.count }

    var isEmpty: Bool { words.isEmpty }

    func contains(_ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        // ASR may emit simplified characters for a traditional headword.
        return words.contains(ChineseNormalize.toTraditional(word))
    }
}

/// Decides whether a phonetic candidate is a name in this context.
///
/// Rules are ordered strongest first; the first match wins. A false rewrite is
/// worse than a miss, so the default answer is `abstain`.
enum KeywordUsageClassifier {

    /// Candidates below this never reach the classifier at all.
    static let minimumScore = 0.85

    /// Tokens that may only be rewritten when the candidate is not a word.
    /// 「質疑說…」 is a real sentence, 「以安說…」 is a name.
    static let weakSuffixes = ["說"]

    /// Nouns that follow a name being used attributively (「知頤窗口」).
    static let nameSuffixes = [
        "窗口", "那邊", "這裡", "團隊", "公司", "部門", "專案", "合約",
        "會議", "報告", "群組", "手機", "站", "路", "區",
    ]

    /// Verbs and prepositions that take a person/thing as their object
    /// (「寄給知頤」「問知頤」). Strong: they decide even when the token is
    /// itself a known word.
    static let namePrefixes = [
        "寄給", "交給", "問", "找", "通知", "叫", "讓", "請",
    ]

    /// Weaker object markers (「給知頤」「跟知頤說」「用知頤」). These also
    /// precede ordinary words (「對質疑的看法」), so they only count when the
    /// POS table does not know the token as a common word.
    static let weakPrefixes = ["給", "跟", "和", "與", "對", "向", "用"]

    /// Degree adverbs, passive/causative verbs and aspect markers that turn the
    /// token into a predicate (「有點質疑」「受到質疑」「建立威信」).
    /// Deliberately multi-character only: single-character triggers such as 要,
    /// 在, 被 also precede names (「要知頤確認」) and would block real fixes.
    static let verbTriggers = [
        "很", "太", "有點", "有些", "非常", "十分", "受到", "遭到", "提出",
        "予以", "開始", "繼續", "不再", "不要", "別", "建立", "樹立", "喪失", "失去",
        "維持", "引起", "引來", "帶來", "充滿", "沒有", "毫無", "加以",
        "多加", "一直", "已經", "正在",
    ]

    /// Common surnames. A 3+ character token that starts with one is treated as
    /// a real personal name: 陳志遠 and 陳致遠 are both people, so the correct
    /// move is to guess neither.
    static let surnames: Set<Character> = Set(
        "陳林黃張李王吳劉蔡楊許鄭謝洪邱曾廖賴徐周葉蘇潘莊江呂何蕭羅高簡朱鍾游彭詹胡施沈余盧梁趙顏柯翁魏孫戴范方宋鄧杜傅侯曹薛丁卓馬董唐藍蔣石古紀姚連歐耿"
    )

    /// Characters allowed between a trigger and the token: quantity words and
    /// aspect markers that do not change the predicate reading
    /// (「受到〔很多〕質疑」「提出〔了一些〕質疑」).
    private static let triggerFillers: Set<Character> = Set("很多一些不少的過著了有點這那們都也還就才更最要再")

    /// Characters of context inspected on each side. Longest trigger is 2
    /// characters, so 6 leaves slack for punctuation and one filler word.
    private static let contextWindow = 6

    /// True when `before` ends with a trigger, possibly separated by up to
    /// three filler characters.
    private static func endsWithTrigger(_ before: String, trigger: String) -> Bool {
        if before.hasSuffix(trigger) { return true }
        var searchEnd = before.endIndex
        while let r = before.range(of: trigger, options: .backwards,
                                   range: before.startIndex..<searchEnd) {
            let tail = before[r.upperBound...]
            if tail.count <= 3, tail.allSatisfy({ triggerFillers.contains($0) }) {
                return true
            }
            searchEnd = r.lowerBound
        }
        return false
    }

    /// - Parameter range: offsets in `text` (Characters), as produced by
    ///   `KeywordCorrector`.
    /// - Parameter pos: the bundled POS table (empty in the keyboard extension
    ///   and in tests that do not load it).
    static func classify(text: String, range: Range<Int>, spoken: String,
                         lexicon: KeywordLexicon,
                         pos: KeywordPOS = .empty) -> KeywordVerdict {
        let chars = Array(text)
        let lower = max(0, min(range.lowerBound, chars.count))
        let upper = max(lower, min(range.upperBound, chars.count))
        let before = String(chars[max(0, lower - contextWindow)..<lower])
        let after = String(chars[upper..<min(chars.count, upper + contextWindow)])

        // 1. Predicate context: the token is being used as a verb/adjective.
        for trigger in verbTriggers where endsWithTrigger(before, trigger: trigger) {
            return KeywordVerdict(usage: .commonWord, reason: "前接「\(trigger)」")
        }

        // 2. A real full name we cannot tell apart from the keyword.
        if spoken.count >= 3, let first = spoken.first, surnames.contains(first) {
            return KeywordVerdict(usage: .abstain, reason: "常見姓氏的三字姓名")
        }

        // 3. Attributive noun after the token: 「知頤窗口」「才玉合約」.
        //    Strong enough to beat the dictionary: 「質疑窗口」 is a person
        //    plus 窗口, even though 質疑 is a verb in the POS table.
        for suffix in nameSuffixes where after.hasPrefix(suffix) {
            return KeywordVerdict(usage: .properName, reason: "後接「\(suffix)」")
        }

        // 4. Object of a strong verb/preposition: 「寄給知頤」「問才玉」.
        for prefix in namePrefixes where before.hasSuffix(prefix) {
            return KeywordVerdict(usage: .properName, reason: "前接「\(prefix)」")
        }

        let posTags = pos.tags(for: spoken)
        let posKnown = !posTags.isEmpty

        // 5. POS says proper noun (中山 PROPN:100): both readings are names,
        //    so guess neither.
        if pos.isProperNoun(spoken) {
            let top = posTags.first.map { "\($0.0):\($0.1)" } ?? ""
            return KeywordVerdict(usage: .abstain, reason: "詞性表 PROPN（\(top)）")
        }

        // 6. POS knows it as an ordinary word (質疑 VERB:55,NOUN:45): never
        //    overwrite a word the speaker plausibly said.
        if posKnown {
            let top = posTags.first.map { "\($0.0):\($0.1)" } ?? ""
            return KeywordVerdict(usage: .commonWord, reason: "詞性表一般詞（\(top)）")
        }

        let known = lexicon.contains(spoken)

        // 7. Weak object markers / weak suffixes: only when POS did not know
        //    the token (「給以安」「跟家宏」「以安說」「平果的發表會」).
        if !posKnown {
            for prefix in weakPrefixes where before.hasSuffix(prefix) {
                return KeywordVerdict(usage: .properName, reason: "非詞＋前接「\(prefix)」")
            }
            for suffix in weakSuffixes where after.hasPrefix(suffix) {
                return KeywordVerdict(usage: .properName, reason: "非詞＋後接「\(suffix)」")
            }
            // 「平果的發表會」: unlisted token used as an attributive.
            if after.hasPrefix("的") {
                return KeywordVerdict(usage: .properName, reason: "非詞＋後接「的」")
            }
        }

        // 8. A listed headword with no POS entry: valid in both readings, so
        //    do not guess.
        if known {
            return KeywordVerdict(usage: .abstain, reason: "詞典收錄，用法無法判定")
        }

        // 9. Unlisted and no syntax: could be a name or a word the learner's
        //    dictionary does not carry. Keep it.
        return KeywordVerdict(usage: .abstain, reason: "詞典查無，且無語法證據")
    }

    /// Full decision for one candidate: score filter, idempotency, then usage.
    static func decide(spoken: String, keyword: String, score: Double,
                       text: String, range: Range<Int>,
                       lexicon: KeywordLexicon,
                       pos: KeywordPOS = .empty) -> (decision: KeywordDecision, verdict: KeywordVerdict) {
        if ChineseNormalize.toTraditional(spoken) == ChineseNormalize.toTraditional(keyword) {
            return (.keep, KeywordVerdict(usage: .commonWord, reason: "已是正確寫法"))
        }
        if score < minimumScore {
            let reason = String(format: "相似度 %.2f 低於 %.2f", score, minimumScore)
            return (.keep, KeywordVerdict(usage: .abstain, reason: reason))
        }
        let verdict = classify(text: text, range: range, spoken: spoken,
                               lexicon: lexicon, pos: pos)
        switch verdict.usage {
        case .properName: return (.replace, verdict)
        case .commonWord: return (.keep, verdict)
        case .abstain: return (.suggest, verdict)
        }
    }
}

/// The data the classifier needs. When this is set on `KeywordCorrector.Options`,
/// phonetic (pinyin) candidates are decided by `KeywordUsageClassifier` instead
/// of the static guard lexicon - the classifier subsumes it (POS table + MOE
/// headwords) and adds syntax. Learned errors and explicit aliases still bypass
/// it: the user curated those.
struct KeywordUsageGate: Sendable {
    var lexicon: KeywordLexicon
    var pos: KeywordPOS

    init(lexicon: KeywordLexicon = .empty, pos: KeywordPOS = .empty) {
        self.lexicon = lexicon
        self.pos = pos
    }

    var isUsable: Bool { !lexicon.isEmpty || !pos.isEmpty }
}

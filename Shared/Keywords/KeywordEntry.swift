import Foundation

/// One user keyword: the exact spelling to enforce plus the ways the ASR is
/// known to mangle it.
///
/// - `text`: canonical spelling, written back on every correction (keep it
///   traditional; it is what the user sees).
/// - `aliases`: other accepted spellings of the same thing, either direction.
///   A Chinese alias ("克勞德" for "Claude") joins the pinyin path, an ASCII
///   alias joins the English path.
/// - `learnedErrors`: strings the ASR actually produced and the user actually
///   corrected to this keyword (Typeless-style auto-learning). These are the
///   highest-value matching forms because they are observed, not guessed.
struct KeywordEntry: Codable, Equatable, Sendable, Identifiable {

    /// How dangerous it is to auto-rewrite toward this keyword.
    enum Risk: String, Codable, Sendable {
        /// 2+ chars, no common-word homophone. Normal thresholds.
        case normal
        /// Sounds exactly like a common word (知頤 vs 之一/質疑). Tight
        /// threshold: near-exact pinyin matches qualify for review, and the common
        /// word itself is still never overwritten (guard lexicon wins).
        case highRisk
        /// One character. A single syllable has ~15 homophones on average, so
        /// single-char keywords are ignored unless the caller opts in, and
        /// even then only tone-exact matches qualify.
        case singleCharacter
    }

    var id: UUID
    var text: String
    var aliases: [String]
    var learnedErrors: [String]
    var isEnabled: Bool
    var risk: Risk
    var createdAt: Date

    init(id: UUID = UUID(), text: String, aliases: [String] = [], learnedErrors: [String] = [],
         isEnabled: Bool = true, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.aliases = aliases
        self.learnedErrors = learnedErrors
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.risk = KeywordEntry.assessRisk(text)
    }

    /// Reassess after edits; risk depends on the text.
    mutating func refresh() {
        risk = KeywordEntry.assessRisk(text)
    }

    /// A keyword is high-risk when some common word has the same length and a
    /// fully-overlapping toneless pinyin lattice — i.e. there exists a
    /// reading of every character pair that makes them sound identical.
    static func assessRisk(_ text: String) -> Risk {
        let t = ChineseNormalize.toTraditional(text)
        let chars = Array(t)
        if chars.count == 1 { return PinyinTable.hasReading(chars[0]) ? .singleCharacter : .normal }
        let kSets: [Set<String>] = chars.map { Set(PinyinTable.readings(of: $0).map(\.raw)) }
        if kSets.contains(where: { $0.isEmpty }) { return .normal } // not Chinese; English path handles it
        for word in KeywordGuardLexicon.commonWords {
            let w = Array(word)
            guard w.count == chars.count else { continue }
            var collides = true
            for i in 0..<w.count {
                let wSet = Set(PinyinTable.readings(of: w[i]).map(\.raw))
                if kSets[i].isDisjoint(with: wSet) { collides = false; break }
            }
            if collides { return .highRisk }
        }
        return .normal
    }

    /// Pinyin lattice of the keyword itself (one reading list per character).
    /// Empty when the keyword is not Chinese — those match on the English path.
    var pinyinLattice: [[PinyinSyllable]] {
        Array(ChineseNormalize.toTraditional(text)).map { PinyinTable.readings(of: $0) }
    }
}

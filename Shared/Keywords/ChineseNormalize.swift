import Foundation

/// Text classification + simplified -> traditional normalization.
///
/// Dolphin's CTC path cannot be pinned to zh-TW, so its output can mix in
/// simplified characters. Matching itself already works in pinyin space
/// (頤 and 颐 read identically), so normalization is used for the guard
/// lexicon and learned-error comparisons — and is exposed for the app to
/// normalize display text if it wants. The corrector only ever rewrites the
/// spans it matched; untouched text is returned exactly as the ASR produced
/// it, so a wrong-variant conversion can never leak into the user's text.
enum ChineseNormalize {

    /// Char-level simplified -> traditional (OpenCC STCharacters, first
    /// variant). Aligned strings decoded once.
    static let simplifiedToTraditional: [Character: Character] = {
        var map: [Character: Character] = [:]
        let keys = Array(PinyinTableData.simplifiedChars)
        let vals = Array(PinyinTableData.traditionalChars)
        for i in 0..<min(keys.count, vals.count) {
            map[keys[i]] = vals[i]
        }
        return map
    }()

    static func toTraditional(_ s: String) -> String {
        String(s.map { simplifiedToTraditional[$0] ?? $0 })
    }

    /// Han character we can pronounce (covers the whole packed table).
    static func isHan(_ ch: Character) -> Bool {
        PinyinTable.hasReading(ch)
    }

    /// ASCII letters/digits plus the few signs common in product names
    /// (C++, C#, .NET, .claude).
    static func isASCIIWordChar(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "#" || ch == ".")
    }
}

import Foundation

struct ParsedPolishCommand: Equatable, Sendable {
    var mode: PolishMode
    /// The text with the command phrase removed - what the engine should work on.
    var text: String
    /// The phrase that matched, kept for display and debugging.
    var matched: String?
}

/// Spoken translation commands ("翻成英文", "用日文寫", "translate to English").
///
/// hushkey's rule: the language only changes on an EXPLICIT request, and the app
/// (not the model) decides, because a Chinese draft that merely mentions English
/// must stay Chinese. When a command is found, the mode becomes .translate and
/// the phrase is stripped so the model sees only the content. A command with no
/// content left after stripping is ignored - destroying the whole dictation is
/// worse than missing a command.
enum PolishCommand {
    /// Longest / most specific first within each tie; earliest position wins.
    /// Bare 「翻譯」 defaults to English, matching hushkey's translation default.
    private static let rules: [(phrase: String, language: PolishLanguage)] = [
        ("翻譯成繁體中文", .zhTW),
        ("翻成繁體中文", .zhTW),
        ("用繁體中文寫", .zhTW),
        ("翻譯成中文", .zhTW),
        ("翻成中文", .zhTW),
        ("翻譯成英文", .en),
        ("翻成英文", .en),
        ("翻譯成英語", .en),
        ("翻成英語", .en),
        ("翻譯成日文", .ja),
        ("翻成日文", .ja),
        ("翻譯成日語", .ja),
        ("翻成日語", .ja),
        ("幫我翻譯一下", .en),
        ("幫我翻譯", .en),
        ("翻譯一下", .en),
        ("用英文寫", .en),
        ("用英文說", .en),
        ("用日文寫", .ja),
        ("用日文說", .ja),
        ("用中文寫", .zhTW),
        ("translate to english", .en),
        ("translate into english", .en),
        ("translate this to english", .en),
        ("translate to japanese", .ja),
        ("translate into japanese", .ja),
        ("translate to chinese", .zhTW),
        ("translate into chinese", .zhTW),
    ]

    /// Bare 「翻譯」 only counts at the very start or end of the dictation - in
    /// the middle of a sentence it is content (「這句話裡有翻譯兩個字」), and
    /// stripping it there would cut the sentence in half. Defaults to English,
    /// matching hushkey's translation default.
    private static let bareTranslate = "翻譯"

    /// Command lead-ins that become residue once the command phrase is removed
    /// (「幫我把這段翻成英文:X」 leaves 「幫我把這段:X」). Stripped only when a
    /// separator follows, so real content like 「這段程式碼」 is never eaten.
    private static let leadIns = ["幫我把這段話", "幫我把這段", "幫我將這段話", "幫我將這段", "把這段話", "把這段", "這段話", "這段"]

    private static let separators: Set<Character> = [" ", ",", "\u{FF0C}", "\u{3001}", ":", "\u{FF1A}", "\u{3002}", ";", "\u{FF1B}"]

    static func parse(_ raw: String, defaultMode: PolishMode) -> ParsedPolishCommand {
        var bestRange: Range<String.Index>?
        var best: (phrase: String, language: PolishLanguage)?
        for rule in rules {
            var searchFrom = raw.startIndex
            while let r = raw.range(of: rule.phrase, options: .caseInsensitive, range: searchFrom..<raw.endIndex) {
                let better: Bool
                if let current = bestRange {
                    if r.lowerBound != current.lowerBound {
                        better = r.lowerBound < current.lowerBound
                    } else {
                        better = rule.phrase.count > (best?.phrase.count ?? 0)
                    }
                } else {
                    better = true
                }
                if better {
                    bestRange = r
                    best = rule
                }
                searchFrom = r.upperBound
            }
        }
        if let range = bestRange, let rule = best {
            var text = raw
            text.removeSubrange(range)
            let cleaned = clean(text)
            guard !cleaned.isEmpty else {
                return ParsedPolishCommand(mode: defaultMode, text: raw, matched: nil)
            }
            return ParsedPolishCommand(mode: .translate(rule.language), text: cleaned, matched: rule.phrase)
        }
        // Bare 「翻譯」 in a command position (start or end of the dictation).
        var text = raw
        var matched = false
        if text.hasSuffix(bareTranslate),
           text.count > bareTranslate.count,
           separators.contains(text[text.index(text.endIndex, offsetBy: -bareTranslate.count - 1)]) {
            text.removeLast(bareTranslate.count)
            matched = true
        } else if text.hasPrefix(bareTranslate),
                  text.count > bareTranslate.count,
                  separators.contains(text[text.index(text.startIndex, offsetBy: bareTranslate.count)]) {
            text.removeFirst(bareTranslate.count)
            matched = true
        }
        let cleaned = clean(text)
        if matched, !cleaned.isEmpty {
            return ParsedPolishCommand(mode: .translate(.en), text: cleaned, matched: bareTranslate)
        }
        return ParsedPolishCommand(mode: defaultMode, text: raw, matched: nil)
    }

    /// Separators dangling at the cut, then lead-in residue, then separators again.
    private static func clean(_ input: String) -> String {
        var text = input
        while let first = text.first, separators.contains(first) { text.removeFirst() }
        while let last = text.last, separators.contains(last) { text.removeLast() }
        for leadIn in leadIns {
            guard text.hasPrefix(leadIn) else { continue }
            let after = text.index(text.startIndex, offsetBy: leadIn.count)
            guard after == text.endIndex || separators.contains(text[after]) else { continue }
            text.removeFirst(leadIn.count)
            while let first = text.first, separators.contains(first) { text.removeFirst() }
            break
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

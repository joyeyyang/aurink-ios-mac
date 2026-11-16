package com.aurink.core.polish

data class ParsedPolishCommand(
    val mode: PolishMode,
    /** The text with the command phrase removed - what the engine should work on. */
    val text: String,
    /** The phrase that matched, kept for display and debugging. */
    val matched: String?,
)

/**
 * Spoken translation commands ("翻成英文", "用日文寫", "translate to English").
 *
 * hushkey's rule: the language only changes on an EXPLICIT request, and the
 * app (not the model) decides, because a Chinese draft that merely mentions
 * English must stay Chinese. When a command is found, the mode becomes
 * translate and the phrase is stripped so the model sees only the content.
 * A command with no content left after stripping is ignored - destroying the
 * whole dictation is worse than missing a command.
 *
 * Ported from Shared/Polish/PolishCommand.swift.
 */
object PolishCommand {
    /** Longest / most specific first within each tie; earliest position wins. Bare 「翻譯」 defaults to English. */
    private val rules: List<Pair<String, PolishLanguage>> = listOf(
        "翻譯成繁體中文" to PolishLanguage.ZhTW,
        "翻成繁體中文" to PolishLanguage.ZhTW,
        "用繁體中文寫" to PolishLanguage.ZhTW,
        "翻譯成中文" to PolishLanguage.ZhTW,
        "翻成中文" to PolishLanguage.ZhTW,
        "翻譯成英文" to PolishLanguage.En,
        "翻成英文" to PolishLanguage.En,
        "翻譯成英語" to PolishLanguage.En,
        "翻成英語" to PolishLanguage.En,
        "翻譯成日文" to PolishLanguage.Ja,
        "翻成日文" to PolishLanguage.Ja,
        "翻譯成日語" to PolishLanguage.Ja,
        "翻成日語" to PolishLanguage.Ja,
        "幫我翻譯一下" to PolishLanguage.En,
        "幫我翻譯" to PolishLanguage.En,
        "翻譯一下" to PolishLanguage.En,
        "用英文寫" to PolishLanguage.En,
        "用英文說" to PolishLanguage.En,
        "用日文寫" to PolishLanguage.Ja,
        "用日文說" to PolishLanguage.Ja,
        "用中文寫" to PolishLanguage.ZhTW,
        "translate to english" to PolishLanguage.En,
        "translate into english" to PolishLanguage.En,
        "translate this to english" to PolishLanguage.En,
        "translate to japanese" to PolishLanguage.Ja,
        "translate into japanese" to PolishLanguage.Ja,
        "translate to chinese" to PolishLanguage.ZhTW,
        "translate into chinese" to PolishLanguage.ZhTW,
    )

    /**
     * Bare 「翻譯」 only counts at the very start or end of the dictation - in
     * the middle of a sentence it is content, and stripping it there would cut
     * the sentence in half. Defaults to English.
     */
    private const val bareTranslate = "翻譯"

    /**
     * Command lead-ins that become residue once the command phrase is removed
     * (「幫我把這段翻成英文:X」 leaves 「幫我把這段:X」). Stripped only when a
     * separator follows, so real content like 「這段程式碼」 is never eaten.
     */
    private val leadIns = listOf("幫我把這段話", "幫我把這段", "幫我將這段話", "幫我將這段", "把這段話", "把這段", "這段話", "這段")

    private val separators: Set<Char> = setOf(' ', ',', '，', '、', ':', '：', '。', ';', '；')

    fun parse(raw: String, defaultMode: PolishMode): ParsedPolishCommand {
        var bestStart = -1
        var bestEnd = -1
        var best: Pair<String, PolishLanguage>? = null
        for (rule in rules) {
            var searchFrom = 0
            while (true) {
                val i = raw.indexOf(rule.first, searchFrom, ignoreCase = true)
                if (i < 0) break
                val better = when {
                    bestStart < 0 -> true
                    i != bestStart -> i < bestStart
                    else -> rule.first.length > (best?.first?.length ?: 0)
                }
                if (better) {
                    bestStart = i
                    bestEnd = i + rule.first.length
                    best = rule
                }
                searchFrom = i + rule.first.length
            }
        }
        val rule = best
        if (rule != null) {
            val text = raw.removeRange(bestStart, bestEnd)
            val cleaned = clean(text)
            if (cleaned.isEmpty()) {
                return ParsedPolishCommand(mode = defaultMode, text = raw, matched = null)
            }
            return ParsedPolishCommand(mode = PolishMode.Translate(rule.second), text = cleaned, matched = rule.first)
        }
        // Bare 「翻譯」 in a command position (start or end of the dictation).
        var text = raw
        var matched = false
        if (text.endsWith(bareTranslate) &&
            text.length > bareTranslate.length &&
            separators.contains(text[text.length - bareTranslate.length - 1])
        ) {
            text = text.dropLast(bareTranslate.length)
            matched = true
        } else if (text.startsWith(bareTranslate) &&
            text.length > bareTranslate.length &&
            separators.contains(text[bareTranslate.length])
        ) {
            text = text.substring(bareTranslate.length)
            matched = true
        }
        val cleaned = clean(text)
        if (matched && cleaned.isNotEmpty()) {
            return ParsedPolishCommand(mode = PolishMode.Translate(PolishLanguage.En), text = cleaned, matched = bareTranslate)
        }
        return ParsedPolishCommand(mode = defaultMode, text = raw, matched = null)
    }

    /** Separators dangling at the cut, then lead-in residue, then separators again. */
    private fun clean(input: String): String {
        var text = input
        while (text.isNotEmpty() && separators.contains(text.first())) text = text.substring(1)
        while (text.isNotEmpty() && separators.contains(text.last())) text = text.dropLast(1)
        for (leadIn in leadIns) {
            if (!text.startsWith(leadIn)) continue
            val after = leadIn.length
            if (after != text.length && !separators.contains(text[after])) continue
            text = text.substring(leadIn.length)
            while (text.isNotEmpty() && separators.contains(text.first())) text = text.substring(1)
            break
        }
        return text.trim()
    }
}

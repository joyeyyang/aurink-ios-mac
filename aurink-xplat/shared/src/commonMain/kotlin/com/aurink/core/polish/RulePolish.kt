package com.aurink.core.polish

import com.aurink.core.util.cpsJoin
import com.aurink.core.util.nowEpochSeconds
import com.aurink.core.util.toCps

/**
 * Rule-based polish that runs with no model installed: removes clear filler,
 * collapses stuttered repeats, tidies punctuation. It is deliberately
 * conservative - a rule that deletes a real word is worse than a filler left
 * standing, so anything ambiguous (a mid-clause 那個, a mid-sentence "like")
 * stays. Translation is NOT faked: it throws, and the pipeline shows the raw
 * text with a note instead.
 *
 * Ported from Shared/Polish/FallbackPolishEngine.swift.
 */
class FallbackPolishEngine : PolishEngine {
    override val displayName = "規則潤飾"
    override val isAvailable = true

    override suspend fun polish(request: PolishRequest): PolishResult {
        val raw = request.text.trim()
        if (raw.isEmpty()) throw PolishEngineError.EmptyInput
        if (request.mode is PolishMode.Translate) {
            val language = (request.mode as PolishMode.Translate).language
            throw PolishEngineError.EngineUnavailable("翻譯成${language.label}需要本機模型")
        }
        val started = nowEpochSeconds()
        val outcome = RulePolish.polish(raw)
        return PolishResult(
            text = outcome.text,
            mode = request.mode,
            engineName = displayName,
            usedFallback = true,
            removedFillers = outcome.removedFillers,
            sentenceBreaks = outcome.sentenceBreaks,
            elapsed = nowEpochSeconds() - started,
            caveat = null,
        )
    }
}

/**
 * Pure string transforms behind [FallbackPolishEngine], kept separate so the
 * rules can be tested without the async engine wrapper.
 */
object RulePolish {
    data class Outcome(
        val text: String,
        val removedFillers: Int,
        val sentenceBreaks: Int,
    )

    /** Interjections safe to drop at a clause start (they are never content there). */
    private val zhClauseFillers = listOf("就是說", "呃", "嗯", "欸", "誒", "齁", "哎", "唉")

    /** Fillers that are real words unless the speaker paused after them (「那個,下週三」 is a filler; 「那個案子」 stays). */
    private val zhPausedFillers = listOf("那個呢", "這個呢", "就是", "那個")

    /** Never real words anywhere. */
    private val zhAnywhereFillers = listOf("呃呃", "嗯嗯")

    private val zhBoundary: Set<String> = setOf(",", "。", "，", ".", "!", "！", "?", "？", "、", ";", "；", ":", "：", " ", "\n", "\t")

    private val enAnywhereFillers: Set<String> = setOf("um", "uh", "umm", "uhh", "erm", "er", "hmm")
    private val enClauseFillers: Set<String> = setOf("basically", "actually", "literally")
    private val enClauseBigrams: Set<String> = setOf("you know", "i mean")

    fun polish(raw: String): Outcome {
        var removed = 0
        var text = raw.replace("　", " ")

        // 1. Anywhere fillers (zh phrases, en whole words).
        for (filler in zhAnywhereFillers) {
            removed += countOccurrences(of = filler, within = text)
            text = text.replace(filler, "")
        }

        // 2. Clause-initial zh fillers; removing one can expose another, so loop.
        text = removeClauseFillers(text) { removed += 1 }

        // 3. English fillers, word-based so punctuation and case do not matter.
        text = removeEnglishFillers(text) { removed += 1 }

        // 4. Stuttered repeats: CJK units with optional inner space (我我 / 我 我), then English words ("the the").
        text = collapseCJKRepeats(text) { removed += 1 }
        text = collapseEnglishRepeats(text) { removed += 1 }

        // 5. Punctuation and spacing.
        text = tidyPunctuation(text)

        val breaks = text.count { it in "。.!?！？" }
        return Outcome(text = PolishOutputTidy.tidy(text), removedFillers = removed, sentenceBreaks = breaks)
    }

    private fun countOccurrences(of: String, within: String): Int {
        var count = 0
        var from = 0
        while (true) {
            val i = within.indexOf(of, from)
            if (i < 0) break
            count += 1
            from = i + of.length
        }
        return count
    }

    private fun removeClauseFillers(input: String, onRemoved: () -> Unit): String {
        val chars = input.toCps().toMutableList()
        var changed = true
        while (changed) {
            changed = false
            // Paused fillers first (longer), then plain interjections.
            for (filler in zhPausedFillers + zhClauseFillers) {
                val f = filler.toCps()
                if (f.isEmpty() || chars.size < f.size) continue
                var i = 0
                while (i + f.size <= chars.size) {
                    val atBoundary = i == 0 || zhBoundary.contains(chars[i - 1])
                    if (!atBoundary || chars.subList(i, i + f.size) != f) {
                        i += 1
                        continue
                    }
                    val after = i + f.size
                    val paused = after >= chars.size || zhBoundary.contains(chars[after])
                    val isPausedFiller = zhPausedFillers.contains(filler)
                    // Paused fillers need a pause after them; interjections just the boundary.
                    if (isPausedFiller && !paused) {
                        i += 1
                        continue
                    }
                    chars.subList(i, after).clear()
                    // Swallow one separator left behind so "，呃，好" becomes "，好".
                    if (i < chars.size && (chars[i] == "," || chars[i] == " ")) chars.removeAt(i)
                    onRemoved()
                    changed = true
                }
            }
        }
        return chars.cpsJoin()
    }

    private fun asciiWord(token: String): String =
        token.filter { it.isLetter() }

    private fun endsClause(token: String): Boolean {
        val last = token.lastOrNull() ?: return false
        return last in ".,!?，。！？、;:；："
    }

    private fun removeEnglishFillers(input: String, onRemoved: () -> Unit): String {
        val words = input.split(" ")
        val out = ArrayList<String>()
        var i = 0
        while (i < words.size) {
            val w = words[i]
            val norm = asciiWord(w).lowercase()
            val atClauseStart = out.isEmpty() || endsClause(out.last()) || w.none { it.code < 128 }
            if (norm.isNotEmpty() && enAnywhereFillers.contains(norm)) {
                onRemoved()
                i += 1
                continue
            }
            if (norm.isNotEmpty() && atClauseStart && enClauseFillers.contains(norm)) {
                onRemoved()
                i += 1
                continue
            }
            if (norm.isNotEmpty() && atClauseStart && i + 1 < words.size) {
                val pair = norm + " " + asciiWord(words[i + 1]).lowercase()
                if (enClauseBigrams.contains(pair)) {
                    onRemoved()
                    i += 2
                    continue
                }
            }
            out.add(w)
            i += 1
        }
        return out.joinToString(" ")
    }

    private fun collapseCJKRepeats(input: String, onRemoved: () -> Unit): String {
        // First glue "我 我" into "我我" so the repeat check sees it.
        val chars = removeSpacesBetweenCJK(input.toCps()).toMutableList()
        for (unit in 1..4) {
            var i = 0
            while (i + 2 * unit <= chars.size) {
                val first = chars.subList(i, i + unit)
                val second = chars.subList(i + unit, i + 2 * unit)
                if (first == second && first.any { cp -> cp.length == 1 && PolishPrompts.isCJK(cp[0]) }) {
                    chars.subList(i + unit, i + 2 * unit).clear()
                    onRemoved()
                    i += unit // keep one, look past it; 哈哈哈哈 collapses to 哈哈, not 哈
                } else {
                    i += 1
                }
            }
        }
        return chars.cpsJoin()
    }

    private fun collapseEnglishRepeats(input: String, onRemoved: () -> Unit): String {
        val words = input.split(" ")
        val out = ArrayList<String>()
        for (w in words) {
            val norm = asciiWord(w).lowercase()
            if (norm.isNotEmpty() && out.isNotEmpty() && asciiWord(out.last()).lowercase() == norm) {
                onRemoved()
                continue
            }
            out.add(w)
        }
        return out.joinToString(" ")
    }

    private fun removeSpacesBetweenCJK(chars: List<String>): List<String> {
        val out = ArrayList<String>()
        for ((i, c) in chars.withIndex()) {
            if (c == " " && i > 0 && i + 1 < chars.size &&
                chars[i - 1].length == 1 && PolishPrompts.isCJK(chars[i - 1][0]) &&
                chars[i + 1].length == 1 && PolishPrompts.isCJK(chars[i + 1][0])
            ) {
                continue
            }
            out.add(c)
        }
        return out
    }

    private fun tidyPunctuation(input: String): String {
        var t = input
        for (p in listOf("。", ",", "，", "!", "！", "?", "？")) {
            while (t.contains(p + p)) t = t.replace(p + p, p)
        }
        for (p in listOf(",", "。", "，", ".", "!", "?", "！", "？")) {
            t = t.replace(" $p", p)
        }
        while (t.contains("  ")) t = t.replace("  ", " ")
        // Separators stranded at the very start by filler removal.
        while (t.isNotEmpty() && t.first() in " ,、。;；:：") t = t.substring(1)
        // A separator directly before a sentence end (",。") collapses to the end.
        for (end in listOf("。", ".", "!", "?", "！", "？")) {
            for (sep in listOf(",", "，", "、", " ")) {
                t = t.replace(sep + end, end)
            }
        }
        return t
    }
}

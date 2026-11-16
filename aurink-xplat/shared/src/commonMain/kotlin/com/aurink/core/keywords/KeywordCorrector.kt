package com.aurink.core.keywords

import com.aurink.core.util.cpsJoin
import com.aurink.core.util.toCps
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Pinyin/phonetic post-correction of ASR output against the user's keyword
 * list. Pure logic, fully offline, millisecond-scale.
 *
 * Pipeline position (see keywords/README in the iOS repo):
 *   ASR text -> pinyin match -> this corrector -> protected spans
 *   -> LLM polish (keywords as hints only) -> span check
 *
 * Design rules that make it safe (user's explicit steering):
 * - only ever rewrite TOWARD the keyword list; general homophone "fixes" are
 *   never attempted (的/得/地, 在/再 stay as spoken);
 * - replace only on strong evidence: tone-aware fuzzy pinyin with thresholds
 *   that get stricter for shorter and riskier keywords;
 * - a window that is itself a common valid word is never overwritten;
 * - ambiguous matches (two keywords near-tied) are suppressed, not guessed;
 * - every applied correction is returned as a span so the UI can show it and
 *   the user can undo it, and every near-miss is returned as a suppressed
 *   candidate so nothing happens silently.
 *
 * Ported from Shared/Keywords/KeywordCorrector.swift. All indices are code
 * points (Swift Characters), via Cps.kt.
 */
class KeywordCorrector(
    val store: KeywordStore,
    var options: Options = Options(),
) : KeywordCorrecting {

    data class Options(
        /** Master switch; binds to the settings toggle. */
        var isEnabled: Boolean = true,
        /** Similarity is not semantic evidence. Default to suggestions. */
        var automaticPhonetic: Boolean = false,
        /** Single-character keywords only participate when this is true, and then only on tone-exact matches. */
        var allowSingleCharacter: Boolean = false,
        /** Average per-syllable cost ceilings. Stricter for short keywords and for high-risk keywords. */
        var thresholdLong: Double = 0.26, // 3+ syllables
        var thresholdTwoSyllable: Double = 0.12,
        var thresholdTight: Double = 0.11, // high-risk keywords, learned errors
        /** Best candidate must beat the runner-up for the same span by this. */
        var ambiguityMargin: Double = 0.10,
    )

    // MARK: - Public

    override fun correct(text: String): KeywordCorrection {
        if (!options.isEnabled || text.isEmpty()) {
            return KeywordCorrection(original = text, corrected = text, spans = emptyList(), suppressed = emptyList())
        }
        val chars = text.toCps()
        // Best first: lower cost, then longer span.
        val candidates = collectCandidates(chars).sortedWith(
            compareBy<Candidate> { it.cost }.thenByDescending { it.end - it.start }
        )

        val used = BooleanArray(chars.size)
        // Existing correct keyword spellings are protected from competing aliases.
        for (entry in store.entries) {
            if (!entry.isEnabled) continue
            val canonical = entry.text.toCps()
            if (canonical.isEmpty() || canonical.size > chars.size) continue
            for (start in 0..(chars.size - canonical.size)) {
                val end = start + canonical.size
                if (chars.subList(start, end).cpsJoin() == entry.text) {
                    for (offset in start until end) used[offset] = true
                }
            }
        }
        val chosen = ArrayList<Candidate>()
        val suppressed = ArrayList<SuppressedCandidate>()

        for (c in candidates) {
            if ((c.start until c.end).any { used[it] }) continue
            // Ambiguity: another keyword near-tied on the exact same span.
            val rival = candidates.firstOrNull { it.start == c.start && it.end == c.end && it.keywordID != c.keywordID }
            if (rival != null && rival.cost - c.cost < options.ambiguityMargin) {
                suppressed.add(
                    SuppressedCandidate(
                        range = c.start until c.end, original = c.window, suggested = c.replacement,
                        keywordID = c.keywordID, reason = SuppressionReason.Ambiguous,
                    )
                )
                continue
            }
            // Guard lexicon: never overwrite a common valid word.
            if (KeywordGuardLexicon.commonWords.contains(ChineseNormalize.toTraditional(c.window)) ||
                KeywordGuardLexicon.commonEnglish.contains(c.window.lowercase())
            ) {
                suppressed.add(
                    SuppressedCandidate(
                        range = c.start until c.end, original = c.window, suggested = c.replacement,
                        keywordID = c.keywordID, reason = SuppressionReason.CommonWord,
                    )
                )
                continue
            }
            if (!options.automaticPhonetic && c.rule != CorrectionRule.Learned && c.rule != CorrectionRule.Alias) {
                suppressed.add(
                    SuppressedCandidate(
                        range = c.start until c.end, original = c.window, suggested = c.replacement,
                        keywordID = c.keywordID, reason = SuppressionReason.NeedsReview,
                    )
                )
                continue
            }
            chosen.add(c)
            for (i in c.start until c.end) used[i] = true
        }

        // Apply back to front so earlier offsets stay valid. (Swift builds front
        // to back with a cursor; same result.)
        val out = ArrayList<String>()
        var cursor = 0
        val spans = ArrayList<CorrectedSpan>()
        for (c in chosen.sortedBy { it.start }) {
            out.addAll(chars.subList(cursor, c.start))
            val offset = out.size
            val replacement = c.replacement.toCps()
            out.addAll(replacement)
            cursor = c.end
            spans.add(
                CorrectedSpan(
                    range = offset until (offset + replacement.size),
                    original = c.window, replacement = c.replacement,
                    keywordID = c.keywordID, averageCost = c.cost, rule = c.rule,
                )
            )
        }
        out.addAll(chars.subList(cursor, chars.size))
        spans.sortBy { it.range.first }

        return KeywordCorrection(
            original = text, corrected = out.cpsJoin(),
            spans = spans, suppressed = suppressed,
        )
    }

    // MARK: - Candidate collection

    private data class Candidate(
        val start: Int,
        val end: Int,
        val cost: Double,
        val keywordID: String,
        val rule: CorrectionRule,
        val window: String,
        val replacement: String,
    )

    private data class ChineseForm(
        val lattice: List<List<PinyinSyllable>>,
        val threshold: Double,
        val rule: CorrectionRule,
    )

    private fun collectCandidates(chars: List<String>): List<Candidate> {
        val result = ArrayList<Candidate>()
        val entries = store.entries.filter { it.isEnabled }

        // Text lattices are shared across keywords.
        val textLattices: List<List<PinyinSyllable>> = chars.map { PinyinTable.readings(it) }

        for (entry in entries) {
            // Chinese forms: keyword itself, Chinese aliases, learned errors.
            val forms = ArrayList<ChineseForm>()
            val baseThreshold = threshold(forLength = entry.pinyinLattice.size, risk = entry.risk)
            if (isAllHan(entry.text)) {
                forms.add(ChineseForm(lattice = entry.pinyinLattice, threshold = baseThreshold, rule = CorrectionRule.Pinyin))
            }

            for (form in forms) {
                val n = form.lattice.size
                if (n == 0) continue
                if (n == 1 && !options.allowSingleCharacter) continue
                if (chars.size < n) continue
                for (i in 0..(chars.size - n)) {
                    var coversHan = true
                    for (j in i until (i + n)) {
                        if (textLattices[j].isEmpty()) {
                            coversHan = false
                            break
                        }
                    }
                    if (!coversHan) continue
                    val window = chars.subList(i, i + n).cpsJoin()
                    if (ChineseNormalize.toTraditional(window) == ChineseNormalize.toTraditional(entry.text)) {
                        continue // already correct
                    }
                    val cost = windowCost(textLattices, at = i, keywordLattice = form.lattice, ceiling = form.threshold * n)
                    if (cost != null) {
                        result.add(
                            Candidate(
                                start = i, end = i + n, cost = cost / n,
                                keywordID = entry.id, rule = form.rule,
                                window = window, replacement = entry.text,
                            )
                        )
                    }
                }
            }

            // Literal user aliases/errors work across scripts and lengths.
            for (form in entry.aliases + entry.learnedErrors) {
                if (form.isEmpty()) continue
                val f = form.toCps()
                if (f.size == 1 && !options.allowSingleCharacter) continue
                if (chars.size < f.size) continue
                for (start in 0..(chars.size - f.size)) {
                    val end = start + f.size
                    if (ChineseNormalize.toTraditional(chars.subList(start, end).cpsJoin()).lowercase() !=
                        ChineseNormalize.toTraditional(form).lowercase()
                    ) continue
                    if (ChineseNormalize.isASCIIWordChar(f[0])) {
                        if (start > 0 && ChineseNormalize.isASCIIWordChar(chars[start - 1])) continue
                        if (end < chars.size && ChineseNormalize.isASCIIWordChar(chars[end])) continue
                    }
                    val window = chars.subList(start, end).cpsJoin()
                    if (window == entry.text) continue
                    result.add(
                        Candidate(
                            start = start, end = end, cost = 0.0, keywordID = entry.id,
                            rule = if (entry.learnedErrors.contains(form)) CorrectionRule.Learned else CorrectionRule.Alias,
                            window = window, replacement = entry.text,
                        )
                    )
                }
            }

            // English forms: keyword itself if ASCII, ASCII aliases/errors.
            val enForms = ArrayList<Pair<String, CorrectionRule>>()
            if (isAllASCIIWord(entry.text)) enForms.add(entry.text to CorrectionRule.English)

            for ((form, rule) in enForms) {
                result.addAll(englishCandidates(chars, form = form, entry = entry, rule = rule))
            }
        }
        return result
    }

    /**
     * Threshold for a pinyin-path form: tighter for short keywords and for
     * keywords that sound exactly like a common word.
     */
    private fun threshold(forLength: Int, risk: KeywordEntry.Risk): Double {
        if (risk == KeywordEntry.Risk.HighRisk) return options.thresholdTight
        return when (forLength) {
            1 -> 0.0 // tone-exact only, and only when opted in
            2 -> options.thresholdTwoSyllable
            else -> options.thresholdLong
        }
    }

    /**
     * Average-cost match of equal-length lattices with early exit.
     * Returns the total cost when within the ceiling, else null.
     */
    private fun windowCost(
        textLattices: List<List<PinyinSyllable>>, at: Int,
        keywordLattice: List<List<PinyinSyllable>>, ceiling: Double,
    ): Double? {
        var total = 0.0
        for (offset in keywordLattice.indices) {
            var best = 1.0
            for (a in textLattices[at + offset]) {
                for (b in keywordLattice[offset]) {
                    val c = Pinyin.cost(a, b)
                    if (c < best) best = c
                }
            }
            total += best
            if (total > ceiling) return null
        }
        return total
    }

    // MARK: - English path

    private fun isAllHan(s: String): Boolean {
        val cps = s.toCps()
        return cps.isNotEmpty() && cps.all { ChineseNormalize.isHan(it) }
    }

    private fun isAllASCIIWord(s: String): Boolean {
        val cps = s.toCps()
        return cps.isNotEmpty() && cps.all { ChineseNormalize.isASCIIWordChar(it) }
    }

    private fun englishCandidates(
        chars: List<String>, form: String,
        entry: KeywordEntry, rule: CorrectionRule,
    ): List<Candidate> {
        val formLetters = form.lowercase()
        val maxDist = if (formLetters.length <= 4) 0 else if (formLetters.length <= 8) 1 else 2

        // ASCII runs (word chars + internal spaces).
        val runs = ArrayList<IntRange>()
        var i = 0
        while (i < chars.size) {
            if (ChineseNormalize.isASCIIWordChar(chars[i])) {
                var j = i
                while (j < chars.size && (ChineseNormalize.isASCIIWordChar(chars[j]) || chars[j] == " ")) j++
                runs.add(i until j)
                i = j
            } else {
                i += 1
            }
        }

        val result = ArrayList<Candidate>()
        for (run in runs) {
            // Word tokens inside the run, with offsets.
            val words = ArrayList<Pair<Int, String>>() // offset to text
            var w = run.first
            while (w <= run.last) {
                if (ChineseNormalize.isASCIIWordChar(chars[w])) {
                    var e = w
                    while (e <= run.last && ChineseNormalize.isASCIIWordChar(chars[e])) e++
                    words.add(w to chars.subList(w, e).cpsJoin())
                    w = e
                } else {
                    w += 1
                }
            }
            if (words.isEmpty()) continue
            for (startIdx in words.indices) {
                val lastIdx = min(words.size, startIdx + 3)
                for (endIdx in (startIdx + 1)..lastIdx) {
                    val spanLetters = words.subList(startIdx, endIdx).joinToString("") { it.second }.lowercase()
                    if (abs(spanLetters.length - formLetters.length) > maxDist) continue
                    val d = levenshtein(spanLetters, formLetters)
                    if (d > maxDist) continue
                    // A real English word the user typed/said stays untouched.
                    if (spanLetters != formLetters && KeywordGuardLexicon.commonEnglish.contains(spanLetters)) continue
                    val s0 = words[startIdx].first
                    val e0 = words[endIdx - 1].first + words[endIdx - 1].second.toCps().size
                    val window = chars.subList(s0, e0).cpsJoin()
                    if (window == form) continue // already exact
                    result.add(
                        Candidate(
                            start = s0, end = e0, cost = d.toDouble() / max(formLetters.length, 1),
                            keywordID = entry.id, rule = rule, window = window, replacement = entry.text,
                        )
                    )
                }
            }
        }
        return result
    }

    private fun levenshtein(a: String, b: String): Int {
        val xs = a.toCps()
        val ys = b.toCps()
        if (xs.isEmpty()) return ys.size
        if (ys.isEmpty()) return xs.size
        if (abs(xs.size - ys.size) > 3) return 99
        val dp = IntArray(ys.size + 1) { it }
        for (i in 1..xs.size) {
            var prev = dp[0]
            dp[0] = i
            for (j in 1..ys.size) {
                val tmp = dp[j]
                dp[j] = minOf(dp[j] + 1, dp[j - 1] + 1, prev + (if (xs[i - 1] == ys[j - 1]) 0 else 1))
                prev = tmp
            }
        }
        return dp[ys.size]
    }
}

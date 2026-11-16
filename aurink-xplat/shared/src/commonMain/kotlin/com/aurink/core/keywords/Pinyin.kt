package com.aurink.core.keywords

/**
 * One Mandarin syllable reading: initial + final + tone.
 *
 * [raw] is the toneless normalized form ("zhi", "lve" for lüè, tone marks
 * stripped). [tone] is 1-4, or 5 for neutral. Tones are compared separately
 * from the syllable body so a tone slip costs little while a different
 * syllable costs a lot.
 *
 * Ported from Shared/Keywords/Pinyin.swift.
 */
data class PinyinSyllable(
    val raw: String,
    val initial: String,
    val final: String,
    val tone: Int,
)

object Pinyin {

    /** All initials, longest first where prefix-ambiguous (zh before z). */
    private val initials = listOf(
        "zh", "ch", "sh",
        "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h",
        "j", "q", "x", "r", "z", "c", "s", "y", "w",
    )

    /**
     * Split a toneless syllable into initial + final.
     * - iu / ui / un are normalized to iou / uei / uen so the same final
     *   compares equal however it is written.
     * - The apical vowel in zhi/chi/shi/ri/zi/ci/si is marked "i!" so it
     *   never compares equal to the regular "i" of bi/pi/mi etc.
     */
    fun split(raw: String): Pair<String, String> {
        var initial = ""
        for (cand in initials) {
            if (raw.startsWith(cand)) {
                initial = cand
                break
            }
        }
        var final = raw.substring(initial.length)
        when (final) {
            "iu" -> final = "iou"
            "ui" -> final = "uei"
            "un" -> final = "uen"
        }
        if (final == "i" && initial in listOf("z", "c", "s", "zh", "ch", "sh", "r")) {
            final = "i!"
        }
        return Pair(initial, final)
    }

    fun make(raw: String, tone: Int): PinyinSyllable {
        val (i, f) = split(raw)
        return PinyinSyllable(raw = raw, initial = i, final = f, tone = tone)
    }

    // MARK: - Taiwan-accent merge groups

    /** Experimental initial-confusion groups (including owner-observed w/h) (z~zh, c~ch, s~sh, n~l). */
    val mergeInitialGroups: List<List<String>> = listOf(
        listOf("z", "zh"), listOf("c", "ch"), listOf("s", "sh"), listOf("n", "l"), listOf("w", "h"),
    )

    /** Finals a Taiwan Mandarin speaker often merges (in~ing, en~eng, an~ang). */
    val mergeFinalGroups: List<List<String>> = listOf(
        listOf("in", "ing"), listOf("en", "eng"), listOf("an", "ang"),
    )

    private fun inSameGroup(groups: List<List<String>>, a: String, b: String): Boolean =
        groups.any { a in it && b in it }

    // MARK: - Cost table

    /**
     * Weighted distance between two readings of one character.
     *
     *   identical syllable and tone        0.0
     *   identical syllable, different tone 0.1   (ASR tone slips are common)
     *   one side equal, other side merged  0.45  (台灣口音合流對, plus tone slip)
     *   both sides merged                  0.55
     *   same initial XOR same final        0.7
     *   completely different               1.0
     */
    fun cost(a: PinyinSyllable, b: PinyinSyllable): Double {
        if (a.raw == b.raw) {
            return if (a.tone == b.tone) 0.0 else 0.1
        }
        val initEq = a.initial == b.initial
        val finEq = a.final == b.final
        val initMerge = initEq || inSameGroup(mergeInitialGroups, a.initial, b.initial)
        val finMerge = finEq || inSameGroup(mergeFinalGroups, a.final, b.final)
        if (initMerge && finMerge) {
            val toneSlip = if (a.tone == b.tone) 0.0 else 0.1
            return (if (initEq || finEq) 0.45 else 0.55) + toneSlip
        }
        if (initEq || finEq) return 0.7
        return 1.0
    }
}

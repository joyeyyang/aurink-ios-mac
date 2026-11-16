package com.aurink.core.keywords

import com.aurink.core.util.randomUuidString
import com.aurink.core.util.toCps
import kotlinx.serialization.Serializable

/**
 * One user keyword: the exact spelling to enforce plus the ways the ASR is
 * known to mangle it.
 *
 * - [text]: canonical spelling, written back on every correction (keep it
 *   traditional; it is what the user sees).
 * - [aliases]: other accepted spellings of the same thing, either direction.
 * - [learnedErrors]: strings the ASR actually produced and the user actually
 *   corrected to this keyword (Typeless-style auto-learning). Highest-value
 *   matching forms because they are observed, not guessed.
 *
 * Ported from Shared/Keywords/KeywordEntry.swift. JSON field names match the
 * Swift Codable layout so a keyword file written by the iOS app loads here
 * and vice versa (id = UUID string, createdAt = epoch seconds as Double).
 */
@Serializable
data class KeywordEntry(
    val id: String = randomUuidString(),
    var text: String,
    var aliases: List<String> = emptyList(),
    var learnedErrors: List<String> = emptyList(),
    var isEnabled: Boolean = true,
    /** Epoch seconds; Swift's default JSONEncoder writes Date as a Double. */
    val createdAt: Double,
    /**
     * How dangerous it is to auto-rewrite toward this keyword. Swift persists
     * this field (it is a stored Codable property), so it stays in the JSON
     * for file compatibility; it is recomputed by [refreshed] after edits.
     */
    var risk: Risk = assessRisk(text),
) {
    /** How dangerous it is to auto-rewrite toward this keyword. */
    @Serializable
    enum class Risk {
        /** 2+ chars, no common-word homophone. Normal thresholds. */
        @kotlinx.serialization.SerialName("normal") Normal,
        /** Sounds exactly like a common word (知頤 vs 之一/質疑). Tight threshold. */
        @kotlinx.serialization.SerialName("highRisk") HighRisk,
        /** One character. Ignored unless the caller opts in, then tone-exact only. */
        @kotlinx.serialization.SerialName("singleCharacter") SingleCharacter,
    }

    fun refreshed(): KeywordEntry {
        risk = assessRisk(text)
        return this
    }

    /**
     * Pinyin lattice of the keyword itself (one reading list per character).
     * Empty when the keyword is not Chinese — those match on the English path.
     */
    val pinyinLattice: List<List<PinyinSyllable>>
        get() = ChineseNormalize.toTraditional(text).toCps().map { PinyinTable.readings(it) }

    companion object {
        fun create(
            text: String,
            aliases: List<String> = emptyList(),
            learnedErrors: List<String> = emptyList(),
            createdAt: Double = com.aurink.core.util.nowEpochSeconds(),
        ): KeywordEntry = KeywordEntry(
            text = text, aliases = aliases, learnedErrors = learnedErrors, createdAt = createdAt,
        )

        /**
         * A keyword is high-risk when some common word has the same length and
         * a fully-overlapping toneless pinyin lattice — i.e. there exists a
         * reading of every character pair that makes them sound identical.
         */
        fun assessRisk(text: String): Risk {
            val t = ChineseNormalize.toTraditional(text)
            val chars = t.toCps()
            if (chars.size == 1) {
                return if (PinyinTable.hasReading(chars[0])) Risk.SingleCharacter else Risk.Normal
            }
            val kSets: List<Set<String>> = chars.map { ch -> PinyinTable.readings(ch).map { it.raw }.toSet() }
            if (kSets.any { it.isEmpty() }) return Risk.Normal // not Chinese; English path handles it
            for (word in KeywordGuardLexicon.commonWords) {
                val w = word.toCps()
                if (w.size != chars.size) continue
                var collides = true
                for (i in w.indices) {
                    val wSet = PinyinTable.readings(w[i]).map { it.raw }.toSet()
                    if (kSets[i].intersect(wSet).isEmpty()) {
                        collides = false
                        break
                    }
                }
                if (collides) return Risk.HighRisk
            }
            return Risk.Normal
        }
    }
}

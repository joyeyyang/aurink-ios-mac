package com.aurink.core.keywords

/**
 * Result types of the keyword corrector.
 * Ported from Shared/Keywords/KeywordCorrection.swift.
 */

/** Which matching rule produced (or would have produced) a correction. */
enum class CorrectionRule(val wireName: String) {
    /** Fuzzy pinyin match against the keyword's own spelling. */
    Pinyin("pinyin"),
    /** Fuzzy pinyin match against one of the keyword's Chinese aliases. */
    Alias("alias"),
    /** Near-exact pinyin match against an ASR error the user corrected before. */
    Learned("learned"),
    /** Letter-level fuzzy match on the English path. */
    English("english"),
}

/**
 * A span the corrector rewrote. [range] counts code points in the CORRECTED
 * text (Swift counts Characters; identical for CJK/ASCII). The polish layer
 * must not touch these ranges; the result screen can render them as
 * reviewable, undoable corrections using [original].
 */
data class CorrectedSpan(
    val range: IntRange,
    val original: String,
    val replacement: String,
    val keywordID: String,
    val averageCost: Double,
    val rule: CorrectionRule,
)

/** Why a plausible correction was NOT applied. */
enum class SuppressionReason(val wireName: String) {
    /** The text in the window is itself a common, valid word. Never overwrite. */
    NeedsReview("needsReview"),
    CommonWord("commonWord"),
    /** Two keywords matched the same span with near-equal scores. */
    Ambiguous("ambiguous"),
}

/**
 * A match that cleared the similarity bar but was blocked by a guard.
 * [range] counts code points in the ORIGINAL text.
 */
data class SuppressedCandidate(
    val range: IntRange,
    val original: String,
    val suggested: String,
    val keywordID: String,
    val reason: SuppressionReason,
)

/** Result of one correction pass: the new text plus everything the corrector did and deliberately did not do. */
data class KeywordCorrection(
    val original: String,
    val corrected: String,
    val spans: List<CorrectedSpan>,
    val suppressed: List<SuppressedCandidate>,
) {
    val didChange: Boolean get() = original != corrected
}

/**
 * Engine boundary. The pipeline calls [KeywordCorrecting.correct] on the raw
 * ASR text before polish; the returned spans tell the polish layer which
 * character ranges to protect, and the result screen what to show as
 * reviewable edits.
 */
interface KeywordCorrecting {
    fun correct(text: String): KeywordCorrection
}

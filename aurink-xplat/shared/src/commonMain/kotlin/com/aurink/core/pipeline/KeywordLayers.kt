package com.aurink.core.pipeline

import com.aurink.core.keywords.KeywordCorrection
import com.aurink.core.keywords.KeywordCorrector
import com.aurink.core.keywords.KeywordStore
import com.aurink.core.keywords.SuppressionReason

// Keyword layers for Aurink. Two independent, conservative layers:
//   1. KeywordCorrector  - post-correction by pinyin, on the raw ASR text.
//   2. KeywordInjector   - hints for the polish prompt, gated by the same pinyin match,
//                          plus KeywordPostCheck that reverts any substitution the model made
//                          that the gate did not allow.
// Rule of both layers: a listed keyword never overrides what was said. Every change is
// recorded as a KeywordChange so the result screen can show it and undo it.
//
// Ported from Shared/Pipeline/KeywordLayers.swift. App wiring (the shared
// store instance, UserDefaults migration) is platform-side: construct
// KeywordLayerLogic with the app's KeywordStore.

/** One substitution the keyword layers made (or the model made and the check accepted). */
data class KeywordChange(
    val id: String = com.aurink.core.util.randomUuidString(),
    /** What was said (the ASR text at that spot). */
    val original: String,
    /** The listed keyword that now stands in the text. */
    val keyword: String,
    /** "pinyin" for post-correction, "llm" for a model substitution the check accepted. */
    val source: String,
)

object KeywordList {
    /** Settings store the list as one string: one keyword per line, or separated by commas. */
    fun parse(raw: String): List<String> {
        val seen = HashSet<String>()
        val out = ArrayList<String>()
        val seps = charArrayOf('\n', ',', '，', '、', ';', '；')
        for (part in raw.split(*seps)) {
            val k = part.trim()
            if (k.length >= 2 && k !in seen) {
                seen.add(k)
                out.add(k)
            }
        }
        return out
    }
}

/** Bridge to the keyword engine. The store is the single source of truth: enabled keywords only. */
class KeywordLayerLogic(val store: KeywordStore) {

    val texts: List<String> get() = store.entries.filter { it.isEnabled }.map { it.text }

    fun sync(keywords: List<String>) {
        for (k in keywords) {
            if (store.entries.none { it.text == k }) store.add(text = k)
        }
    }

    /** Layer 1. Automatic replacements only; review-only suggestions stay out of the text. */
    fun correct(
        text: String,
        automaticPhonetic: Boolean = false,
    ): Pair<String, List<KeywordChange>> {
        val opts = KeywordCorrector.Options(automaticPhonetic = automaticPhonetic)
        val r = KeywordCorrector(store = store, options = opts).correct(text)
        val changes = r.spans.map {
            KeywordChange(original = it.original, keyword = it.replacement, source = it.rule.wireName)
        }
        return Pair(r.corrected, changes)
    }

    /** One corrector run per text and store state (the gate and post-check share it). */
    private var cache: Pair<String, KeywordCorrection>? = null

    private fun analysis(text: String): KeywordCorrection {
        val sig = store.entries.joinToString(";") { "${it.text}|${it.isEnabled}|${it.aliases.size}|${it.learnedErrors.size}" }
        val key = text + "" + sig
        cache?.let { if (it.first == key) return it.second }
        val opts = KeywordCorrector.Options(automaticPhonetic = false)
        val r = KeywordCorrector(store = store, options = opts).correct(text)
        cache = key to r
        return r
    }

    /**
     * Spots in [text] where [keyword] sounds like what was said: applied spans
     * plus review-only suggestions. Used by the gate and the post-check.
     */
    fun spots(text: String, keyword: String): List<String> {
        val r = analysis(text)
        val out = r.spans.filter { it.replacement == keyword }.map { it.original }.toMutableList()
        out += r.suppressed.filter { it.suggested == keyword && it.reason != SuppressionReason.CommonWord }.map { it.original }
        return out
    }

    /** Undo = the user says what was said was right: teach the store this mis-hearing. */
    fun learn(original: String, keyword: String) {
        store.learnFromEdit(original = original, corrected = keyword)
    }
}

object KeywordInjector {
    const val CAP = 20

    /**
     * Layer 2a. Only keywords that are already in the text or sound like
     * something in it are passed to the model, at most [cap] of them.
     * Everything else stays out of the prompt, so the model is never tempted
     * to use a keyword the speaker did not say.
     */
    fun gate(text: String, keywords: List<String>, layer: KeywordLayerLogic, cap: Int = CAP): List<String> {
        val out = ArrayList<String>()
        for (k in keywords) {
            if (out.size >= cap) break
            if (text.contains(k, ignoreCase = true) || layer.spots(text, k).isNotEmpty()) {
                out.add(k)
            }
        }
        return out
    }

    /** The text placed into the polish prompt. It says hints only, and never to override. */
    fun promptLine(gated: List<String>): String = gated.joinToString("、")
}

data class KeywordCheckResult(
    val text: String,
    val changes: List<KeywordChange>,
    /** True when the model's output could not be made safe. The caller falls back to rules. */
    val rejected: Boolean,
)

object KeywordPostCheck {
    /**
     * Layer 2b. For every listed keyword: the output may contain it at most as
     * often as the input did, plus once per spot where the gate allowed a
     * swap. An extra occurrence is reverted to what was said; if it cannot be
     * reverted, the whole model output is rejected.
     */
    fun verify(input: String, output: String, keywords: List<String>, layer: KeywordLayerLogic): KeywordCheckResult {
        var text = output
        val changes = ArrayList<KeywordChange>()
        for (k in keywords) {
            val inCount = occurrences(of = k, within = input)
            val allowed = layer.spots(input, k)
            var outCount = occurrences(of = k, within = text)
            val budget = inCount + allowed.size
            if (outCount <= budget) {
                // accepted substitutions are recorded so they can be undone
                var extra = outCount - inCount
                var idx = 0
                while (extra > 0 && idx < allowed.size) {
                    changes.add(KeywordChange(original = allowed[idx], keyword = k, source = "llm"))
                    idx += 1
                    extra -= 1
                }
                continue
            }
            // too many: revert the surplus, using what was said at the gated spots when we have it
            val revertPool = allowed.toMutableList()
            while (outCount > budget) {
                val repl = revertPool.removeLastOrNull()
                val r = text.lastIndexOf(k)
                if (repl == null || r < 0) {
                    return KeywordCheckResult(text = output, changes = emptyList(), rejected = true)
                }
                text = text.replaceRange(r, r + k.length, repl)
                outCount -= 1
            }
        }
        return KeywordCheckResult(text = text, changes = changes, rejected = false)
    }

    /** True when every guarded keyword the correction layer wrote is still in the model output. */
    fun keepsGuarded(output: String, guarded: List<String>): Boolean =
        guarded.all { output.contains(it) }

    fun occurrences(of: String, within: String): Int {
        if (of.isEmpty()) return 0
        var n = 0
        var from = 0
        while (true) {
            val i = within.indexOf(of, from)
            if (i < 0) break
            n += 1
            from = i + of.length
        }
        return n
    }
}

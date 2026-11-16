package com.aurink.core.asr

import com.aurink.core.keywords.ChineseNormalize
import com.aurink.core.util.toCps
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

// Model-agnostic pieces around the offline recogniser. Pure logic, no engine
// dependency. Ported from Shared/Audio/ASRCore.swift.

/** Which offline model the recogniser loads. Default: whisper.cpp small q5_1. */
enum class ASRModelKind(val rawValue: String, val requiredFiles: List<String>) {
    DolphinBaseInt8("dolphinBaseInt8", listOf("model.int8.onnx", "tokens.txt")),
    /** sherpa-onnx Whisper (int8 onnx), not used by default */
    WhisperSmall("whisperSmall", listOf("small-encoder.int8.onnx", "small-decoder.int8.onnx", "small-tokens.txt")),
    /** whisper.cpp ggml-small-q5_1, selected for on-device ASR */
    WhisperCppSmallQ5("whisperCppSmallQ5", listOf("ggml-small-q5_1.bin"));

    companion object {
        const val DEFAULTS_KEY = "asrModelKind"
        fun fromRaw(raw: String?): ASRModelKind = entries.firstOrNull { it.rawValue == raw } ?: WhisperCppSmallQ5
    }
}

/**
 * Energy gate before the recogniser: finds the speech inside a recording,
 * drops long silence, and refuses audio with no speech at all (so the model
 * never decodes noise into text).
 */
object EnergyGate {
    const val SAMPLE_RATE = 16000
    const val FRAME = 320 // 20 ms
    const val MIN_SPEECH_FRAMES = 5 // 100 ms of speech
    const val PAD_FRAMES = 10 // 200 ms kept around speech
    const val MIN_MODEL_SAMPLES = 8000 // 0.5 s: never hand the model a tiny clip

    /** Returns the speech part (with padding), or null when there is no speech. */
    fun trim(samples: FloatArray): FloatArray? {
        if (samples.size < FRAME * MIN_SPEECH_FRAMES) return null
        val n = samples.size / FRAME
        val rms = FloatArray(n)
        for (i in 0 until n) {
            var sum = 0f
            for (j in (i * FRAME) until ((i + 1) * FRAME)) sum += samples[j] * samples[j]
            rms[i] = sqrt(sum / FRAME)
        }
        val sorted = rms.sorted()
        val floor = sorted[n / 10]
        val threshold = max(0.008f, floor * 3)
        val active = rms.map { it > threshold }
        // speech = at least 3 frames in a row above the threshold
        var first = -1
        var last = -1
        var run = 0
        var count = 0
        for (i in 0 until n) {
            if (active[i]) run += 1 else run = 0
            if (run >= 3) {
                if (first < 0) first = i - 2
                last = i
            }
            if (active[i]) count += 1
        }
        if (first < 0 || count < MIN_SPEECH_FRAMES) return null
        val lo = max(0, first - PAD_FRAMES) * FRAME
        val hi = min(n, last + 1 + PAD_FRAMES) * FRAME
        return samples.copyOfRange(lo, hi)
    }

    /** Pads with silence up to the minimum length the model accepts safely. */
    fun padForModel(samples: FloatArray): FloatArray {
        if (samples.size >= MIN_MODEL_SAMPLES) return samples
        return samples + FloatArray(MIN_MODEL_SAMPLES - samples.size)
    }
}

object ASRPostprocess {
    /**
     * Lowercase, with punctuation, symbols and whitespace removed. Operates on
     * UTF-16 chars; code points above the BMP (rare CJK ext chars) are kept,
     * matching how Swift's CharacterSet treats letters.
     */
    private fun normalized(s: String): String =
        s.lowercase().filter { c ->
            val cat = c.category
            !(isPunctuation(cat) || isSymbol(cat) || c.isWhitespace())
        }

    private fun isPunctuation(cat: CharCategory): Boolean = when (cat) {
        CharCategory.CONNECTOR_PUNCTUATION, CharCategory.DASH_PUNCTUATION,
        CharCategory.START_PUNCTUATION, CharCategory.END_PUNCTUATION,
        CharCategory.INITIAL_QUOTE_PUNCTUATION, CharCategory.FINAL_QUOTE_PUNCTUATION,
        CharCategory.OTHER_PUNCTUATION -> true
        else -> false
    }

    private fun isSymbol(cat: CharCategory): Boolean = when (cat) {
        CharCategory.MATH_SYMBOL, CharCategory.CURRENCY_SYMBOL,
        CharCategory.MODIFIER_SYMBOL, CharCategory.OTHER_SYMBOL -> true
        else -> false
    }

    /** True when the output is empty or only repeats (part of) the keyword prompt. */
    fun isPromptEcho(text: String, prompt: String): Boolean {
        val t = normalized(text)
        if (t.isEmpty()) return true
        val p = normalized(prompt)
        return t.length >= 2 && p.contains(t)
    }

    /** True when one short phrase repeats many times (Whisper's typical hallucination). */
    fun isRepetitionLoop(text: String): Boolean {
        val c = normalized(text).toCps()
        val n = c.size
        if (n < 8) return false
        for (start in 0 until n) {
            val maxU = min(12, (n - start) / 4)
            if (maxU < 1) break
            for (u in 1..maxU) {
                var reps = 1
                var pos = start + u
                while (pos + u <= n && c.subList(pos, pos + u) == c.subList(start, start + u)) {
                    reps += 1
                    pos += u
                }
                if (reps >= 4 && reps * u >= max(8, n / 2)) return true
            }
        }
        return false
    }

    /** Punctuation, symbols or whitespace only: treated as "no text recognised". */
    fun isPunctuationOnly(s: String): Boolean =
        s.all { c -> isPunctuation(c.category) || isSymbol(c.category) || c.isWhitespace() }

    /**
     * Final transcript: null when nothing real was heard, otherwise
     * Traditional Chinese (Dolphin and Whisper both return mostly Simplified).
     */
    fun finalText(raw: String): String? {
        val t = raw.trim()
        if (t.isEmpty() || isPunctuationOnly(t)) return null
        return ChineseNormalize.toTraditional(t)
    }
}

/** The sentence handed to Whisper as its prompt. Hints only; echoes are dropped after decode. */
object WhisperPrompt {
    const val MAX_KEYWORDS = 20
    const val MAX_CHARS = 200

    fun make(keywords: List<String>): String {
        val base = "以下是繁體中文的語音內容"
        val picked = ArrayList<String>()
        var len = base.length + 8
        for (k in keywords.take(MAX_KEYWORDS)) {
            val t = k.trim()
            if (t.isEmpty() || picked.contains(t) || len + t.length + 1 > MAX_CHARS) continue
            picked.add(t)
            len += t.length + 1
        }
        return if (picked.isEmpty()) "$base。" else base + ",可能提到:" + picked.joinToString("、") + "。"
    }
}

/** Splits long audio into 15 s windows with 1 s overlap (one window up to 28 s). */
object ChunkPlanner {
    const val RATE = 16000
    const val SINGLE = 28 * RATE
    const val WINDOW = 15 * RATE
    const val OVERLAP = RATE

    fun chunks(count: Int): List<IntRange> {
        if (count <= SINGLE) return listOf(0 until count)
        val out = ArrayList<IntRange>()
        var start = 0
        while (start < count) {
            val end = min(count, start + WINDOW)
            out.add(start until end)
            if (end == count) break
            start = end - OVERLAP
        }
        if (out.size > 1 && out.last().last - out.last().first + 1 < 2 * RATE) {
            out.removeAt(out.size - 1)
            val prev = out.removeAt(out.size - 1)
            out.add(prev.first until count)
        }
        return out
    }
}

/** Joins chunk transcripts, dropping text the 1 s overlap decoded twice. */
object TextStitcher {
    fun join(parts: List<String>): String {
        var acc = (parts.firstOrNull() ?: "").toCps()
        for (part in parts.drop(1)) {
            val next = part.toCps()
            var cut = 0
            var k = min(30, min(acc.size, next.size))
            while (k >= 3) {
                if (acc.subList(acc.size - k, acc.size) == next.subList(0, k)) {
                    cut = k
                    break
                }
                k -= 1
            }
            acc = acc + next.subList(cut, next.size)
        }
        return buildString { for (s in acc) append(s) }
    }
}

/**
 * CTC keyword spotting hook: a no-op until a real spotter is wired to the
 * engine's log-probs. Kept for parity with the Swift side (same test).
 */
object CTCSpotting {
    data class LogProbs(val frames: Int, val vocabSize: Int, val data: FloatArray, val tokens: List<String>)

    var current: (keywords: List<String>, logProbs: LogProbs) -> List<Pair<String, Double>> =
        { _, _ -> emptyList() }
}

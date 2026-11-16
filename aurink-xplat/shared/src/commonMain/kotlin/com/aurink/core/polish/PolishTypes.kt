package com.aurink.core.polish

/**
 * Polish engine types + output guardrails.
 * Ported from Shared/Polish/PolishEngine.swift.
 */

/** 語氣 (register) the polish pass writes in. "Unknown means normal". */
enum class PolishTone(val wireName: String, val label: String) {
    Casual("casual", "輕鬆"),
    Normal("normal", "一般"),
    Formal("formal", "正式");

    companion object {
        fun fromRaw(raw: String?): PolishTone = when (raw?.trim()?.lowercase()) {
            "casual" -> Casual
            "formal" -> Formal
            else -> Normal
        }
    }
}

/** Target of an explicit translation request. */
enum class PolishLanguage(val wireName: String, val label: String) {
    ZhTW("zh-TW", "繁體中文"),
    En("en", "English"),
    Ja("ja", "日本語"),
}

/** What one run of the pipeline does with the raw ASR text. */
sealed interface PolishMode {
    data class Refine(val tone: PolishTone) : PolishMode
    data class Translate(val language: PolishLanguage) : PolishMode

    val description: String
        get() = when (this) {
            is Refine -> "潤飾 · ${tone.label}"
            is Translate -> "翻譯 · ${language.label}"
        }
}

data class PolishRequest(
    val text: String,
    val mode: PolishMode,
    /** ASR audio length in seconds, carried only for display ("ASR · 00:42"). */
    val audioDuration: Double? = null,
    /** Hotwords / names from settings, forwarded into the model prompt. */
    val keywordsHint: String = "",
)

data class PolishResult(
    val text: String,
    val mode: PolishMode,
    /** Human-readable engine tag for the result screen ("LOCAL GGUF" / "規則潤飾"). */
    val engineName: String,
    /** True when the on-device model did NOT produce this text. The result screen never hides this. */
    val usedFallback: Boolean,
    /** Filler tokens removed, when the engine can count them (0 = not counted). */
    val removedFillers: Int,
    /** Sentence breaks in the output, when the engine can count them. */
    val sentenceBreaks: Int,
    /** Wall time of just the engine call, seconds. */
    val elapsed: Double,
    /** Set when the run could not fully do what was asked. Shown on the result screen. */
    val caveat: String? = null,
)

sealed class PolishEngineError(message: String) : Exception(message) {
    object EmptyInput : PolishEngineError("empty input")
    object ModelNotInstalled : PolishEngineError("model not installed")
    data class EngineUnavailable(val reason: String) : PolishEngineError(reason)
    data class InferenceFailed(val reason: String) : PolishEngineError(reason)
}

/**
 * One polish backend. Implementations: a llama.cpp GGUF engine (Phase 2) and
 * [FallbackPolishEngine] (rules, no model). The pipeline prefers the first
 * available one, so the app works today and upgrades itself when the model
 * lands.
 */
interface PolishEngine {
    val displayName: String
    val isAvailable: Boolean
    suspend fun polish(request: PolishRequest): PolishResult
}

/**
 * Shared output rule ported from hushkey's `tidy_output`: the text is inserted
 * at a cursor, where a trailing full stop is noise. Interior punctuation is
 * not touched, and a question keeps its ？/?. Every engine's output passes
 * through here exactly once, in the guardrail.
 */
object PolishOutputTidy {
    fun tidy(text: String): String {
        var t = text.trim()
        while (t.isNotEmpty() && (t.last() == '。' || t.last() == '.')) {
            t = t.dropLast(1).trimEnd()
        }
        return t
    }
}

/**
 * Remark openers a small model emits instead of the text when it gets
 * confused. A rejected answer makes the pipeline fall back to rules instead
 * of typing "好的,我已經幫你改好了" into the user's document.
 */
object PolishGuardrail {
    private val bannedOpeners = listOf(
        "以下是", "很抱歉", "好的", "沒問題", "收到",
        "Sure", "Here is", "I'm sorry", "I am sorry",
    )

    /** Returns the validated, tidied output, or null when the answer is the model talking about the job. */
    fun validate(output: String): String? {
        val t = PolishOutputTidy.tidy(output)
        if (t.isEmpty()) return null
        for (opener in bannedOpeners) {
            if (t.startsWith(opener)) return null
        }
        return t
    }
}

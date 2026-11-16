package com.aurink.core.polish

import com.aurink.core.util.nowEpochSeconds

/** Completion callback the platform binds to its llama.cpp bridge. */
fun interface LlamaCompletion {
    /** Runs one fully chat-formatted prompt; null on native failure. */
    fun complete(prompt: String, maxTokens: Int): String?
}

/**
 * On-device GGUF polish through llama.cpp ("LOCAL GGUF" in the UI). All prompt
 * building is Kotlin ([PolishPrompts]); the platform only supplies the native
 * completion. Output goes through [PolishGuardrail] exactly like the Swift
 * engine: a rejected answer throws InferenceFailed so the pipeline falls back
 * to rules instead of typing model chatter into the user's document.
 */
class LlamaPolishEngine(
    /** Local path of the selected GGUF, null until downloaded (ModelManager.llmPath). */
    private val modelPathProvider: () -> String?,
    private val completion: LlamaCompletion,
    private val maxTokens: Int = 512,
) : PolishEngine {

    override val displayName = "LOCAL GGUF"
    override val isAvailable: Boolean get() = modelPathProvider() != null

    override suspend fun polish(request: PolishRequest): PolishResult {
        if (request.text.trim().isEmpty()) throw PolishEngineError.EmptyInput
        if (!isAvailable) throw PolishEngineError.ModelNotInstalled
        val started = nowEpochSeconds()
        val raw = completion.complete(chatML(PolishPrompts.messages(request)), maxTokens)
            ?: throw PolishEngineError.InferenceFailed("llama.cpp 推論失敗")
        val text = PolishGuardrail.validate(stripThinkBlock(raw))
            ?: throw PolishEngineError.InferenceFailed("模型輸出未通過檢查")
        return PolishResult(
            text = text,
            mode = request.mode,
            engineName = displayName,
            usedFallback = false,
            removedFillers = 0,
            sentenceBreaks = text.count { it in "。.!?!?" },
            elapsed = nowEpochSeconds() - started,
            caveat = null,
        )
    }

    /** Qwen3.5-family models can open with an (often empty) <think>...</think> block; it is never user text. */
    private fun stripThinkBlock(text: String): String {
        val t = text.trimStart()
        if (!t.startsWith("<think>")) return text
        val end = t.indexOf("</think>")
        return if (end < 0) text else t.substring(end + "</think>".length).trimStart()
    }

    companion object {
        /**
         * ChatML, the template of every catalog model (Qwen family). Matches
         * what llama_chat_apply_template produces for these models, so the
         * shim stays free of template logic.
         */
        fun chatML(messages: List<LlamaMessage>): String = buildString {
            for (m in messages) {
                append("<|im_start|>")
                append(
                    when (m.role) {
                        LlamaMessage.Role.System -> "system"
                        LlamaMessage.Role.User -> "user"
                        LlamaMessage.Role.Assistant -> "assistant"
                    },
                )
                append('\n')
                append(m.content)
                append("<|im_end|>\n")
            }
            append("<|im_start|>assistant\n")
        }
    }
}

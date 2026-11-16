package com.aurink.core.polish

import com.aurink.core.util.NativeBridge

/**
 * Desktop llama.cpp engine via libaurink_bridge (JNI).
 * The identical JNI class name is used on Android, so one native shim serves both.
 */
class LlamaBridge(
    private val nCtx: Int = 2048,
    private val nThreads: Int = 0,
    private val nGpuLayers: Int = 0,
    /** 0 = greedy; the polish models are fine-tuned for greedy decoding. */
    private val temperature: Float = 0f,
) {

    @Volatile private var handle: Long = 0

    val isLoaded: Boolean get() = handle != 0L

    fun load(modelPath: String): Boolean {
        if (handle != 0L) return true
        if (!NativeBridge.ensureLoaded()) return false
        handle = nativeLoad(modelPath, nCtx, nThreads, nGpuLayers, temperature)
        return handle != 0L
    }

    /** One completion of a fully ChatML-formatted prompt ([LlamaPolishEngine.chatML]). */
    fun complete(prompt: String, maxTokens: Int): String? {
        if (handle == 0L) return null
        return nativeComplete(handle, prompt, maxTokens)
    }

    fun close() {
        if (handle != 0L) {
            nativeFree(handle)
            handle = 0
        }
    }

    /** Binds this bridge to [LlamaPolishEngine]'s completion callback. */
    val completion: LlamaCompletion
        get() = LlamaCompletion { prompt, maxTokens -> complete(prompt, maxTokens) }

    // JNI: native/src/aurink_bridge.cpp (Java_com_aurink_core_polish_LlamaBridge_*)
    private external fun nativeLoad(path: String, nCtx: Int, nThreads: Int, nGpuLayers: Int, temperature: Float): Long
    private external fun nativeFree(ptr: Long)
    private external fun nativeComplete(ptr: Long, prompt: String, maxTokens: Int): String?
}

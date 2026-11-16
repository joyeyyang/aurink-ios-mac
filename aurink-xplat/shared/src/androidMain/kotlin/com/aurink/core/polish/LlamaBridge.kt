package com.aurink.core.polish

/**
 * Android llama.cpp engine via libaurink_bridge.so (JNI, built with the NDK
 * in the app module, Phase 3). Same JNI class name as the desktop bridge, so
 * one native shim (native/src/aurink_bridge.cpp) serves both platforms.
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

    private external fun nativeLoad(path: String, nCtx: Int, nThreads: Int, nGpuLayers: Int, temperature: Float): Long
    private external fun nativeFree(ptr: Long)
    private external fun nativeComplete(ptr: Long, prompt: String, maxTokens: Int): String?

    companion object {
        init {
            System.loadLibrary("aurink_bridge")
        }
    }
}

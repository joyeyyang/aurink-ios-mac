package com.aurink.core.asr

/**
 * Android whisper.cpp engine via libaurink_bridge.so (JNI, built with the NDK
 * in the app module, Phase 3). Same JNI class name as the desktop bridge, so
 * one native shim (native/src/aurink_bridge.cpp) serves both platforms.
 */
class WhisperBridge : AsrEngine {

    @Volatile private var ctx: Long = 0

    override val isLoaded: Boolean get() = ctx != 0L

    override fun load(modelPath: String): Boolean {
        if (ctx != 0L) return true
        ctx = nativeLoad(modelPath)
        return ctx != 0L
    }

    override fun transcribe(samples: FloatArray, prompt: String, language: String?): String? {
        if (ctx == 0L) return null
        return nativeTranscribe(ctx, samples, prompt, language ?: "", 0)
    }

    override fun close() {
        if (ctx != 0L) {
            nativeFree(ctx)
            ctx = 0
        }
    }

    private external fun nativeLoad(path: String): Long
    private external fun nativeFree(ptr: Long)
    private external fun nativeTranscribe(ptr: Long, samples: FloatArray, prompt: String, language: String, nThreads: Int): String?

    companion object {
        init {
            System.loadLibrary("aurink_bridge")
        }
    }
}

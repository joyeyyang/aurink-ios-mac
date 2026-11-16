package com.aurink.core.asr

import com.aurink.core.util.NativeBridge

/**
 * Desktop whisper.cpp engine via libaurink_bridge (JNI).
 * The identical JNI class name is used on Android, so one native shim serves both.
 */
class WhisperBridge : AsrEngine {

    @Volatile private var ctx: Long = 0

    override val isLoaded: Boolean get() = ctx != 0L

    override fun load(modelPath: String): Boolean {
        if (ctx != 0L) return true
        if (!NativeBridge.ensureLoaded()) return false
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

    // JNI: native/src/aurink_bridge.cpp (Java_com_aurink_core_asr_WhisperBridge_*)
    private external fun nativeLoad(path: String): Long
    private external fun nativeFree(ptr: Long)
    private external fun nativeTranscribe(ptr: Long, samples: FloatArray, prompt: String, language: String, nThreads: Int): String?
}

package com.aurink.core.asr

/**
 * On-device ASR engine boundary. whisper.cpp sits behind this on every
 * platform (same JNI shim, native/src/aurink_bridge.cpp); tests can substitute
 * a fake. All policy around the decode (energy gate, prompt building, echo and
 * repetition gates, chunking, stitching) lives in ASRCore.kt.
 */
interface AsrEngine {
    val isLoaded: Boolean

    /** Load the ggml model file. False when the file cannot be opened. */
    fun load(modelPath: String): Boolean

    /**
     * One full decode of 16 kHz mono float samples. Returns the raw joined
     * segment text (the caller runs ASRPostprocess.finalText on it), or null
     * when the engine itself failed.
     */
    fun transcribe(samples: FloatArray, prompt: String, language: String?): String?

    fun close()
}

package com.aurink.core.util

/**
 * Loads libaurink_bridge (the JNI shim over whisper.cpp + llama.cpp) once per
 * process. Search order:
 *   1. -Daurink.bridge=/absolute/path/to/libaurink_bridge.so (or .dll/.dylib)
 *   2. $AURINK_BRIDGE (same meaning)
 *   3. System.loadLibrary("aurink_bridge") (java.library.path / OS default)
 * The ggml/whisper/llama sibling libraries must sit next to the shim or on
 * the OS loader path.
 */
object NativeBridge {
    @Volatile private var attempted = false
    @Volatile private var loadError: String? = null

    @Synchronized
    fun ensureLoaded(): Boolean {
        if (attempted) return loadError == null
        attempted = true
        val explicit = System.getProperty("aurink.bridge") ?: System.getenv("AURINK_BRIDGE")
        loadError = try {
            if (!explicit.isNullOrEmpty()) System.load(explicit) else System.loadLibrary("aurink_bridge")
            null
        } catch (t: Throwable) {
            t.message ?: t.toString()
        }
        return loadError == null
    }

    fun lastError(): String? = loadError
}

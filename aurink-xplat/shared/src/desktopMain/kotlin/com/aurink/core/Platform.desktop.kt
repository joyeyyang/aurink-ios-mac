package com.aurink.core.util

import java.io.File
import java.security.MessageDigest

actual object PlatformFiles {
    actual fun readText(path: String): String? =
        File(path).takeIf { it.exists() }?.readText(Charsets.UTF_8)

    actual fun writeText(path: String, text: String) {
        val f = File(path)
        f.parentFile?.mkdirs()
        val tmp = File(f.parentFile, f.name + ".tmp")
        tmp.writeText(text, Charsets.UTF_8)
        if (f.exists()) f.delete()
        tmp.renameTo(f)
    }

    actual fun writeBytes(path: String, data: ByteArray) {
        val f = File(path)
        f.parentFile?.mkdirs()
        f.writeBytes(data)
    }

    actual fun mkdirs(path: String) {
        File(path).mkdirs()
    }

    actual fun delete(path: String) {
        File(path).deleteRecursively()
    }

    actual fun exists(path: String): Boolean = File(path).exists()

    actual fun fileSize(path: String): Long? =
        File(path).takeIf { it.exists() }?.length()

    actual fun move(from: String, to: String) {
        val dest = File(to)
        dest.parentFile?.mkdirs()
        if (dest.exists()) dest.delete()
        if (!File(from).renameTo(dest)) {
            File(from).copyTo(dest, overwrite = true)
            File(from).delete()
        }
    }

    actual fun sha256Hex(path: String): String? {
        val f = File(path)
        if (!f.exists()) return null
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { input ->
            val buf = ByteArray(1 shl 20)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    actual fun tempDir(): String = System.getProperty("java.io.tmpdir")
}

/** OS-appropriate per-user data dir (Windows: %APPDATA%\Aurink, Linux: ~/.config/aurink, macOS: ~/Library/Application Support). */
actual fun appSupportDir(): String {
    val os = System.getProperty("os.name").lowercase()
    return when {
        os.contains("win") -> System.getenv("APPDATA") ?: "${System.getProperty("user.home")}/AppData/Roaming"
        os.contains("mac") -> "${System.getProperty("user.home")}/Library/Application Support"
        else -> System.getenv("XDG_CONFIG_HOME") ?: "${System.getProperty("user.home")}/.config"
    } + "/aurink"
}

actual fun nowEpochSeconds(): Double = System.currentTimeMillis() / 1000.0

package com.aurink.core.util

/**
 * Swift's `Character` is an extended grapheme cluster; Kotlin's `Char` is a
 * UTF-16 code unit. All ported text logic operates on code-point strings
 * (one or two Chars each), which matches Swift `Array(text)` for CJK and
 * ASCII text and keeps surrogate-pair characters intact.
 */

/** Split into code points, each as a String of one or two Chars. */
fun String.toCps(): List<String> {
    val out = ArrayList<String>(length)
    var i = 0
    while (i < length) {
        val c = this[i]
        if (c.isHighSurrogate() && i + 1 < length && this[i + 1].isLowSurrogate()) {
            out.add(substring(i, i + 2))
            i += 2
        } else {
            out.add(substring(i, i + 1))
            i += 1
        }
    }
    return out
}

fun List<String>.cpsJoin(): String = buildString { for (s in this@cpsJoin) append(s) }

/** First (and expected only) code point, or null. Mirrors Swift `ch.unicodeScalars.first`. */
fun String.firstScalar(): Int? {
    if (isEmpty()) return null
    val c = this[0]
    return if (c.isHighSurrogate() && length >= 2) {
        (c.code - 0xD800) * 0x400 + (this[1].code - 0xDC00) + 0x10000
    } else c.code
}

/** UUID-format id, uppercase to match Swift's UUID.uuidString in JSON files. */
fun randomUuidString(): String {
    val b = ByteArray(16)
    kotlin.random.Random.Default.nextBytes(b)
    b[6] = (b[6].toInt() and 0x0F or 0x40).toByte() // version 4
    b[8] = (b[8].toInt() and 0x3F or 0x80).toByte() // variant 1
    val hex = b.joinToString("") { "%02X".format(it) }
    return buildString(36) {
        append(hex, 0, 8); append('-')
        append(hex, 8, 12); append('-')
        append(hex, 12, 16); append('-')
        append(hex, 16, 20); append('-')
        append(hex, 20, 32)
    }
}

/**
 * The only file IO the common logic needs. Actuals use java.io on both
 * Android and the desktop JVM.
 */
expect object PlatformFiles {
    fun readText(path: String): String?
    fun writeText(path: String, text: String)
    /** Binary write (model files, test fixtures). */
    fun writeBytes(path: String, data: ByteArray)
    fun mkdirs(path: String)
    fun delete(path: String)
    fun exists(path: String): Boolean
    /** File size in bytes, or null when the file does not exist. */
    fun fileSize(path: String): Long?
    /** Atomic-ish move (replace destination). */
    fun move(from: String, to: String)
    fun sha256Hex(path: String): String?
    fun tempDir(): String
}

/** Directory the app keeps its files in (models/, history.json, keywords). */
expect fun appSupportDir(): String

/** Current wall-clock time in epoch seconds (Double, like Swift's Date.timeIntervalSince1970). */
expect fun nowEpochSeconds(): Double

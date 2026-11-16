package com.aurink.core.keywords

import com.aurink.core.util.PlatformFiles
import kotlinx.serialization.json.Json
import kotlinx.serialization.builtins.ListSerializer

/**
 * The user's keyword list: load/save as JSON, plus the Typeless-style
 * "learn from the user's own corrections" hook.
 *
 * Whole-file JSON, written on every mutation (same persistence pattern as
 * HistoryStore). The JSON layout matches the Swift KeywordStore byte for
 * byte semantically (array of KeywordEntry, UUID strings, epoch-second
 * dates), so files move between the iOS app and this port.
 *
 * Ported from Shared/Keywords/KeywordStore.swift.
 */
class KeywordStore(private val filePath: String) {

    private val json = Json { ignoreUnknownKeys = true }

    var entries: List<KeywordEntry> = emptyList()
        private set

    var persistenceError: String? = null
        private set

    init {
        val text = PlatformFiles.readText(filePath)
        if (text != null) {
            entries = try {
                json.decodeFromString(ListSerializer(KeywordEntry.serializer()), text)
            } catch (e: Exception) {
                emptyList()
            }
        }
    }

    private fun save() {
        try {
            val parent = filePath.substringBeforeLast('/', "")
            if (parent.isNotEmpty()) PlatformFiles.mkdirs(parent)
            PlatformFiles.writeText(filePath, json.encodeToString(ListSerializer(KeywordEntry.serializer()), entries))
            persistenceError = null
        } catch (e: Exception) {
            persistenceError = e.message
        }
    }

    fun add(text: String, aliases: List<String> = emptyList()): KeywordEntry? {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return null
        if (entries.any { it.text == trimmed }) return null
        val entry = KeywordEntry.create(text = trimmed, aliases = aliases)
        entries = entries + entry
        save()
        return entry
    }

    fun update(entry: KeywordEntry) {
        val i = entries.indexOfFirst { it.id == entry.id }
        if (i < 0) return
        val e = entry.refreshed()
        entries = entries.toMutableList().also { it[i] = e }
        save()
    }

    fun remove(id: String) {
        entries = entries.filterNot { it.id == id }
        save()
    }

    /**
     * The user just fixed dictation output: they replaced [original] with
     * [corrected]. When [corrected] is a keyword (or one of its aliases),
     * record [original] as a learned error for that keyword. Returns the
     * updated entry when something was learned.
     *
     * This is the offline equivalent of Typeless's auto-added dictionary
     * entries: observed ASR errors are the best alias source there is.
     */
    fun learnFromEdit(original: String, corrected: String): KeywordEntry? {
        val o = original.trim()
        val c = corrected.trim()
        if (o.isEmpty() || c.isEmpty() || o == c) return null
        val i = entries.indexOfFirst { it.text == c || it.aliases.contains(c) }
        if (i < 0) return null
        val e = entries[i]
        if (e.text == o || e.learnedErrors.contains(o) || e.aliases.contains(o)) return null
        e.learnedErrors = e.learnedErrors + o
        entries = entries.toMutableList().also { it[i] = e }
        save()
        return e
    }
}

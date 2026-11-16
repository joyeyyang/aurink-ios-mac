package com.aurink.core.store

import java.util.prefs.Preferences

/** java.util.prefs-backed settings on the desktop JVM (replaces UserDefaults). */
class DesktopKeyValueStore(
    private val prefs: Preferences = Preferences.userRoot().node("aurink/settings"),
) : KeyValueStore {
    override fun getString(key: String): String? = prefs.get(key, null)
    override fun getInt(key: String): Int? =
        if (prefs.keys().contains(key)) prefs.getInt(key, 0) else null

    override fun getBool(key: String): Boolean? =
        if (prefs.keys().contains(key)) prefs.getBoolean(key, false) else null

    override fun put(key: String, value: String) = prefs.put(key, value)
    override fun put(key: String, value: Int) = prefs.putInt(key, value)
    override fun put(key: String, value: Boolean) = prefs.putBoolean(key, value)
}

/** In-memory settings for tests. */
class MemoryKeyValueStore : KeyValueStore {
    private val strings = HashMap<String, String>()
    private val ints = HashMap<String, Int>()
    private val bools = HashMap<String, Boolean>()

    override fun getString(key: String): String? = strings[key]
    override fun getInt(key: String): Int? = ints[key]
    override fun getBool(key: String): Boolean? = bools[key]
    override fun put(key: String, value: String) { strings[key] = value }
    override fun put(key: String, value: Int) { ints[key] = value }
    override fun put(key: String, value: Boolean) { bools[key] = value }
}

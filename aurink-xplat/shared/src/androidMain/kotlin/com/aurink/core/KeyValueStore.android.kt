package com.aurink.core.store

import android.content.Context
import com.aurink.core.util.AndroidPlatform

/** SharedPreferences-backed settings (replaces UserDefaults on Android). */
class AndroidKeyValueStore(
    context: Context? = AndroidPlatform.appContext,
    name: String = "aurink.settings",
) : KeyValueStore {
    private val prefs = requireNotNull(context) {
        "AndroidPlatform.appContext must be set before creating SettingsStore"
    }.getSharedPreferences(name, Context.MODE_PRIVATE)

    override fun getString(key: String): String? = prefs.getString(key, null)
    override fun getInt(key: String): Int? = if (prefs.contains(key)) prefs.getInt(key, 0) else null
    override fun getBool(key: String): Boolean? = if (prefs.contains(key)) prefs.getBoolean(key, false) else null

    override fun put(key: String, value: String) = prefs.edit().putString(key, value).apply()
    override fun put(key: String, value: Int) = prefs.edit().putInt(key, value).apply()
    override fun put(key: String, value: Boolean) = prefs.edit().putBoolean(key, value).apply()
}

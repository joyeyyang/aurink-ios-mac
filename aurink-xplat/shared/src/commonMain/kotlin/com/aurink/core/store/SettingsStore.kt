package com.aurink.core.store

/**
 * Minimal key/value persistence behind [SettingsStore], replacing
 * UserDefaults. Actuals: SharedPreferences on Android, java.util.prefs on
 * desktop. Nullable getters distinguish "never set" from a stored value,
 * matching `defaults.object(forKey:) == nil`.
 */
interface KeyValueStore {
    fun getString(key: String): String?
    fun getInt(key: String): Int?
    fun getBool(key: String): Boolean?
    fun put(key: String, value: String)
    fun put(key: String, value: Int)
    fun put(key: String, value: Boolean)
}

/**
 * User settings. Option indexes match the segmented controls in the settings
 * screen. Ported from Shared/Store/SettingsStore.swift; same keys, same
 * defaults, so a future settings migration reads the same values.
 */
class SettingsStore(private val defaults: KeyValueStore) {

    /** 0 自動, 1 繁中, 2 EN */
    var language: Int = defaults.getInt("language") ?: 0
        set(value) { field = value; defaults.put("language", value) }

    /** 0 輕, 1 中, 2 重 */
    var strength: Int = defaults.getInt("strength") ?: 1
        set(value) { field = value; defaults.put("strength", value) }

    var offlineOnly: Boolean = defaults.getBool("offlineOnly") ?: true
        set(value) { field = value; defaults.put("offlineOnly", value) }

    /** 0 = 7 days, 1 = 30 days, 2 = forever */
    var keepIndex: Int = defaults.getInt("keepIndex") ?: 1
        set(value) { field = value; defaults.put("keepIndex", value) }

    var autoPaste: Boolean = defaults.getBool("autoPaste") ?: true
        set(value) { field = value; defaults.put("autoPaste", value) }

    /** Chosen polish model (ModelSpec.id). */
    var llmModelID: String = defaults.getString("llmModelID") ?: ModelCatalog.defaultLLMID
        set(value) { field = value; defaults.put("llmModelID", value) }

    /** Layer 1: pinyin post-correction of the ASR text with the keyword list. */
    var keywordCorrection: Boolean = defaults.getBool("keywordCorrection") ?: true
        set(value) { field = value; defaults.put("keywordCorrection", value) }

    /** Layer 2: matching keywords are given to the polish model as hints, then checked. */
    var keywordInjection: Boolean = defaults.getBool("keywordInjection") ?: true
        set(value) { field = value; defaults.put("keywordInjection", value) }

    var keywordAutoPhonetic: Boolean = defaults.getBool("keywordAutoPhonetic") ?: false
        set(value) { field = value; defaults.put("keywordAutoPhonetic", value) }

    /** Layer 3: the on-device polish model itself (off = rules only). */
    var polishWithModel: Boolean = defaults.getBool("polishWithModel") ?: true
        set(value) { field = value; defaults.put("polishWithModel", value) }

    /** Desktop only: meetings also capture the system audio (the other side of a call). */
    var meetingSystemAudio: Boolean = defaults.getBool("meetingSystemAudio") ?: false
        set(value) { field = value; defaults.put("meetingSystemAudio", value) }

    /** In-person meetings: split different speakers apart when the meeting ends. */
    var meetingDiarization: Boolean = defaults.getBool("meetingDiarization") ?: true
        set(value) { field = value; defaults.put("meetingDiarization", value) }

    /** One keyword per line (or comma separated). */
    var keywords: String = defaults.getString("keywords") ?: ""
        set(value) { field = value; defaults.put("keywords", value) }

    var onboardingDone: Boolean = defaults.getBool("onboardingDone") ?: false
        set(value) { field = value; defaults.put("onboardingDone", value) }

    /** 0 means keep forever. */
    val keepDays: Int
        get() = when (keepIndex) { 0 -> 7; 1 -> 30; else -> 0 }

    /** Language hint for recognition: null = auto-detect. */
    val languageCode: String?
        get() = when (language) { 1 -> "zh"; 2 -> "en"; else -> null }

    val strengthName: String
        get() = listOf("light", "medium", "strong")[strength.coerceIn(0, 2)]
}

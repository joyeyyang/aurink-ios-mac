package com.aurink.core.store

import com.aurink.core.util.PlatformFiles
import com.aurink.core.util.appSupportDir

/**
 * Where Aurink keeps its files and defaults.
 * Ported from Shared/Store/AppPaths.swift. The iOS App Group concept has no
 * equivalent here; each platform supplies its app-support directory via
 * [appSupportDir] (Android: filesDir; desktop: ~/.aurink or OS equivalent).
 */
object AppPaths {

    /** Overridable so tests can point the store at a temp folder. */
    var overrideRoot: String? = null

    val root: String
        get() {
            val r = overrideRoot ?: "${appSupportDir()}/Aurink"
            PlatformFiles.mkdirs(r)
            return r
        }

    val modelsDir: String
        get() {
            val m = "$root/models"
            PlatformFiles.mkdirs(m)
            return m
        }

    val historyFile: String get() = "$root/history.json"
    val keywordsFile: String get() = "$root/aurink-keywords.json"
}

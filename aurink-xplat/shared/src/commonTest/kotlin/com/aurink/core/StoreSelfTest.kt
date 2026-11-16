package com.aurink.core

import com.aurink.core.store.HistoryRecord
import com.aurink.core.store.HistoryStore
import com.aurink.core.store.KeyValueStore
import com.aurink.core.store.ModelCatalog
import com.aurink.core.store.ModelManager
import com.aurink.core.store.ModelStatus
import com.aurink.core.store.SettingsStore
import com.aurink.core.util.PlatformFiles
import com.aurink.core.util.nowEpochSeconds
import com.aurink.core.util.randomUuidString
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Store self-test (history, settings, model manager),
 * ported from Tests/StoreSelfTest/main.swift.
 */
class StoreSelfTest {

    private class MemKV : KeyValueStore {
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

    @Test
    fun history() {
        val tmp = "${PlatformFiles.tempDir()}/aurink-test-${randomUuidString()}"
        val file = "$tmp/history.json"
        val h = HistoryStore(filePath = file)
        val now = nowEpochSeconds()

        assertNull(h.add(text = "   "), "empty text is rejected")
        h.add(text = "今天的第一句", atEpochSeconds = now)
        h.add(text = "Old note", atEpochSeconds = now - 40 * 86_400)
        h.add(text = "會議紀錄", kind = HistoryRecord.Kind.Meeting, duration = 60.0, atEpochSeconds = now - 86_400)
        assertEquals(3, h.records.size, "three records added")
        assertEquals("今天的第一句", h.records.first().text, "newest first")

        val h2 = HistoryStore(filePath = file)
        assertEquals(3, h2.records.size, "records survive reload")
        assertEquals("Old note", h2.records.last().text, "order survives reload")
        assertTrue(h2.records.any { it.kind == HistoryRecord.Kind.Meeting && it.duration == 60.0 },
            "kind and duration survive reload")
        assertEquals(1, h2.search("note").size, "search finds English, case-insensitive")
        assertEquals(1, h2.search("第一").size, "search finds Chinese")

        val g = h2.groups(nowEpoch = now)
        assertEquals(3, g.size, "three day groups")
        assertTrue(g[0].title.startsWith("今天"), "first group titled 今天")
        assertTrue(g[1].title.startsWith("昨天"), "second group titled 昨天")

        h2.prune(keepDays = 30, nowEpoch = now)
        assertEquals(2, h2.records.size, "prune 30 days drops the 40-day-old record")
        h2.prune(keepDays = 0, nowEpoch = now)
        assertEquals(2, h2.records.size, "prune 0 keeps everything")

        val id = h2.records[0].id
        h2.delete(id)
        assertEquals(1, HistoryStore(filePath = file).records.size, "delete persists")
        h2.clear()
        assertTrue(HistoryStore(filePath = file).records.isEmpty(), "clear persists")
    }

    @Test
    fun settings() {
        val d = MemKV()
        val s = SettingsStore(d)
        assertTrue(
            s.language == 0 && s.strength == 1 && s.offlineOnly && s.keepIndex == 1 && s.autoPaste,
            "settings defaults",
        )
        assertEquals(ModelCatalog.defaultLLMID, s.llmModelID, "model default")
        assertFalse(s.onboardingDone, "onboarding default")

        s.language = 1
        s.strength = 2
        s.keepIndex = 0
        s.autoPaste = false
        s.onboardingDone = true
        s.llmModelID = "llm-qwen3.5-0.8b-q4-k-m"

        val s2 = SettingsStore(d)
        assertTrue(s2.language == 1 && s2.strength == 2 && s2.keepIndex == 0 && !s2.autoPaste, "settings persist")
        assertTrue(s2.onboardingDone && s2.llmModelID == "llm-qwen3.5-0.8b-q4-k-m", "model choice and onboarding persist")
        assertEquals(7, s2.keepDays, "derived keepDays")
        assertEquals("zh", s2.languageCode, "derived languageCode")
        assertEquals("strong", s2.strengthName, "derived strengthName")
    }

    @Test
    fun modelManager() {
        val tmp = "${PlatformFiles.tempDir()}/aurink-test-${randomUuidString()}"
        val root = "$tmp/models"
        val m = ModelManager(rootProvider = { root })
        val tokens = ModelCatalog.spec("asr-whisper-cpp-small-q5")!!
        assertEquals(ModelStatus.NotDownloaded, m.status(of = tokens), "model starts not downloaded")
        assertFalse(m.asrReady, "asr not ready")

        val blob = "$tmp/blob"
        PlatformFiles.writeBytes(blob, "hello".encodeToByteArray())
        val helloHash = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        assertEquals(helloHash, PlatformFiles.sha256Hex(blob), "sha256 matches known value")

        val dest = "$root/x/y.bin"
        assertNotNull(ModelManager.verifyAndInstall(tmp = blob, dest = dest, bytes = 5, sha256 = "00"),
            "bad checksum is rejected")
        PlatformFiles.writeBytes(blob, "hello".encodeToByteArray())
        assertNull(ModelManager.verifyAndInstall(tmp = blob, dest = dest, bytes = 5, sha256 = helloHash),
            "good file verifies")
        assertTrue(PlatformFiles.exists(dest), "good file is installed")

        // Wrong-size file on disk is not "ready".
        val tokPath = m.filePath(tokens)
        PlatformFiles.mkdirs(tokPath.substringBeforeLast('/'))
        PlatformFiles.writeText(tokPath, "short")
        m.refresh()
        assertEquals(ModelStatus.NotDownloaded, m.status(of = tokens), "wrong size is not ready")
        PlatformFiles.writeBytes(tokPath, ByteArray(tokens.bytes.toInt()))
        m.refresh()
        assertEquals(ModelStatus.Ready, m.status(of = tokens), "right size is ready")

        m.delete(tokens)
        assertEquals(ModelStatus.NotDownloaded, m.status(of = tokens), "deleted")
        assertFalse(PlatformFiles.exists(tokPath), "delete removes the file")
        assertTrue(m.asrDirectory.endsWith("asr/whisper-cpp"), "asr directory points at the whisper.cpp folder")
        assertTrue(
            ModelCatalog.activeASR(null).size == 1 &&
                ModelCatalog.activeASR(null).none { it.file.startsWith("asr/dolphin/") },
            "dolphin files do not block asrReady",
        )
        assertNull(m.llmPath(ModelCatalog.defaultLLMID), "no llm path before download")
    }
}

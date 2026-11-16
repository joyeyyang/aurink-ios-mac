package com.aurink.core.store

import com.aurink.core.util.PlatformFiles
import com.aurink.core.util.nowEpochSeconds
import com.aurink.core.util.randomUuidString
import kotlinx.datetime.Instant
import kotlinx.datetime.TimeZone
import kotlinx.datetime.atStartOfDayIn
import kotlinx.datetime.toLocalDateTime
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/**
 * Persistent history, a single JSON file written atomically.
 * Slices that produce text (recorder, keyboard, meeting) call [add].
 *
 * Ported from Shared/Store/HistoryStore.swift. JSON matches Swift's layout:
 * date as ISO8601 string, kind as its raw value, duration in seconds.
 */
@Serializable
data class HistoryRecord(
    val id: String = randomUuidString(),
    /** ISO8601, matching Swift's .iso8601 date strategy. */
    val date: String,
    /** Text straight from speech recognition (may be empty). */
    val raw: String = "",
    /** Final text (polished, or the meeting title/summary). */
    val text: String,
    val kind: Kind = Kind.Plain,
    val duration: Double? = null,
) {
    @Serializable
    enum class Kind {
        @kotlinx.serialization.SerialName("plain") Plain,
        @kotlinx.serialization.SerialName("meeting") Meeting,
        @kotlinx.serialization.SerialName("todo") Todo,
    }

    val instant: Instant get() = Instant.parse(date)

    companion object {
        fun create(
            text: String,
            raw: String = "",
            kind: Kind = Kind.Plain,
            duration: Double? = null,
            atEpochSeconds: Double = nowEpochSeconds(),
        ): HistoryRecord = HistoryRecord(
            date = Instant.fromEpochSeconds(atEpochSeconds.toLong(), ((atEpochSeconds % 1) * 1e9).toInt()).toString(),
            raw = raw, text = text, kind = kind, duration = duration,
        )
    }
}

/** One day of history for the list screen. */
data class HistoryGroup(
    val dayStart: Instant,
    val title: String,
    val records: List<HistoryRecord>,
)

class HistoryStore(
    private val filePath: String? = null,
    autoload: Boolean = true,
) {
    private val json = Json { ignoreUnknownKeys = true }

    var records: List<HistoryRecord> = emptyList()
        private set

    private val url: String get() = filePath ?: AppPaths.historyFile

    init {
        if (autoload) load()
    }

    fun load() {
        val text = PlatformFiles.readText(url)
        records = if (text == null) {
            emptyList()
        } else {
            try {
                json.decodeFromString(ListSerializer(HistoryRecord.serializer()), text)
            } catch (e: Exception) {
                emptyList()
            }.sortedByDescending { it.instant }
        }
    }

    fun save() {
        val parent = url.substringBeforeLast('/', "")
        if (parent.isNotEmpty()) PlatformFiles.mkdirs(parent)
        PlatformFiles.writeText(url, json.encodeToString(ListSerializer(HistoryRecord.serializer()), records))
    }

    fun add(
        text: String,
        raw: String = "",
        kind: HistoryRecord.Kind = HistoryRecord.Kind.Plain,
        duration: Double? = null,
        atEpochSeconds: Double = nowEpochSeconds(),
    ): HistoryRecord? {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return null
        val rec = HistoryRecord.create(text = trimmed, raw = raw, kind = kind, duration = duration, atEpochSeconds = atEpochSeconds)
        records = (records + rec).sortedByDescending { it.instant }
        save()
        return rec
    }

    fun delete(id: String) {
        records = records.filterNot { it.id == id }
        save()
    }

    fun clear() {
        records = emptyList()
        save()
    }

    /** Drops records older than [keepDays]. 0 keeps everything. */
    fun prune(keepDays: Int, nowEpoch: Double = nowEpochSeconds()) {
        if (keepDays <= 0) return
        val cutoff = nowEpoch - keepDays * 86_400.0
        val before = records.size
        records = records.filter { it.instant.epochSeconds >= cutoff }
        if (records.size != before) save()
    }

    fun search(query: String): List<HistoryRecord> {
        val q = query.trim()
        if (q.isEmpty()) return records
        return records.filter { it.text.contains(q, ignoreCase = true) || it.raw.contains(q, ignoreCase = true) }
    }

    /** Groups records by calendar day, newest first. Titles: 今天 / 昨天 / M月D日. */
    fun groups(
        query: String = "",
        nowEpoch: Double = nowEpochSeconds(),
        tz: TimeZone = TimeZone.currentSystemDefault(),
    ): List<HistoryGroup> {
        val order = ArrayList<Instant>()
        val buckets = HashMap<Instant, MutableList<HistoryRecord>>()
        for (r in search(query)) {
            val day = r.instant.toLocalDateTime(tz).date.atStartOfDayIn(tz)
            val bucket = buckets.getOrPut(day) {
                order.add(day)
                ArrayList()
            }
            bucket.add(r)
        }
        val today = Instant.fromEpochSeconds(nowEpoch.toLong()).toLocalDateTime(tz).date.atStartOfDayIn(tz)
        return order.map { day ->
            val ld = day.toLocalDateTime(tz)
            val md = "${ld.monthNumber}月${ld.dayOfMonth}日"
            val diffDays = ((today.epochSeconds - day.epochSeconds) / 86_400).toInt()
            val title = when (diffDays) {
                0 -> "今天 — $md"
                1 -> "昨天 — $md"
                else -> md
            }
            HistoryGroup(dayStart = day, title = title, records = buckets[day] ?: emptyList())
        }
    }
}

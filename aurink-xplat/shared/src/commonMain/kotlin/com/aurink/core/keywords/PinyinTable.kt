package com.aurink.core.keywords

import com.aurink.core.util.firstScalar
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi

/**
 * Character -> pinyin readings lookup, decoded once from [PinyinTableData].
 *
 * The packed table (mozillazg/pinyin-data, MIT) carries every listed reading
 * of each character, so polyphones (重/行/長/樂) match whichever reading the
 * speaker used. [extraReadings] adds regional/colloquial pronunciations the
 * mainland-centric Unihan data is missing (垃圾 = lèsè, 和 = hàn, ...).
 * Additive, never replacing: the more readings we accept, the better recall,
 * and the guards in [KeywordCorrector] carry the precision burden.
 *
 * Ported from Shared/Keywords/PinyinTable.swift. Keys are code-point strings
 * (see Cps.kt) instead of Swift Characters.
 *
 * Packed format (little-endian):
 *   u16 syllableCount, then per syllable: u8 length + ASCII bytes (toneless, ü -> v)
 *   u32 entryCount, then per entry: LEB128 codepoint delta, u8 readingCount,
 *   readingCount x u16 of (syllableIndex << 3 | tone), tone 1-4, 5 = neutral.
 */
object PinyinTable {

    /** Taiwan / extra readings, char -> [(toneless syllable, tone)]. Curated; extend as real dictation errors show up. */
    val extraReadings: Map<String, List<Pair<String, Int>>> = mapOf(
        "垃" to listOf("le" to 4), "圾" to listOf("se" to 4), // 垃圾 lèsè
        "和" to listOf("han" to 4), // 和你 hàn
        "法" to listOf("fa" to 4), // 法國 fàguó
        "蝸" to listOf("gua" to 1), // 蝸牛 guāniú
        "液" to listOf("yi" to 4), // 液體 yìtǐ
        "夕" to listOf("xi" to 4), // 夕陽 xìyáng
        "期" to listOf("qi" to 2), // 期限 qíxiàn
        "危" to listOf("wei" to 2), // 危險 wéixiǎn
        "微" to listOf("wei" to 2), // 微笑 wéixiào
        "凸" to listOf("tu" to 2), // 凸出 túchū
        "說" to listOf("shui" to 4), // 遊說 yóushuì
        "角" to listOf("jiao" to 3, "jue" to 2), // 角度 / 角色
        "腳" to listOf("jue" to 2), // 腳色
        "給" to listOf("gei" to 3, "ji" to 3), // 給你 / 給予
        "色" to listOf("shai" to 3), // 色子 shǎizi
        "著" to listOf("zhe" to 5, "zhao" to 2), // 看著 / 著火
        "得" to listOf("de" to 5, "dei" to 3), // 跑得快 / 得虧
        "沒" to listOf("mo" to 2), // 沉沒
        "癌" to listOf("yan" to 2), // 癌症 yánzhèng (TW)
    )

    private class Table {
        var syllables: List<String> = emptyList()
        var packed: Map<Int, IntArray> = emptyMap() // codepoint -> [(syllableIndex << 3) | tone]
        var syllableCache: List<PinyinSyllable> = emptyList()
    }

    @OptIn(ExperimentalEncodingApi::class)
    private val table: Table by lazy {
        val t = Table()
        val bytes = Base64.decode(PinyinTableData.pinyinBlob)
        var pos = 0
        fun u8(): Int = bytes[pos++].toInt() and 0xFF
        fun u16(): Int {
            val v = u8() or (u8() shl 8)
            return v
        }
        fun u32(): Long {
            val v = u8().toLong() or (u8().toLong() shl 8) or (u8().toLong() shl 16) or (u8().toLong() shl 24)
            return v
        }

        val ns = u16()
        val syllables = ArrayList<String>(ns)
        repeat(ns) {
            val ln = u8()
            syllables.add(String(bytes, pos, ln, Charsets.UTF_8))
            pos += ln
        }
        t.syllables = syllables
        t.syllableCache = syllables.map { Pinyin.make(it, tone = 5) } // tone patched per reading below
        val ne = u32().toInt()
        val packed = HashMap<Int, IntArray>(ne)
        var prev = 0
        repeat(ne) {
            var delta = 0
            var shift = 0
            while (true) {
                val b = u8()
                delta = delta or ((b and 0x7F) shl shift)
                shift += 7
                if (b and 0x80 == 0) break
            }
            val cp = prev + delta
            prev = cp
            val count = u8()
            val rs = IntArray(count) { u16() }
            packed[cp] = rs
        }
        t.packed = packed
        t
    }

    /**
     * All known readings of a character (packed table + curated extras).
     * Unknown characters (rare, emoji, Latin) return an empty list.
     * [ch] is a code-point string (see Cps.kt).
     */
    fun readings(of: String): List<PinyinSyllable> {
        if (of.isEmpty()) return emptyList()
        // Only single code points have readings.
        val isPair = of.length == 2 && of[0].isHighSurrogate() && of[1].isLowSurrogate()
        if (of.length > 1 && !isPair) return emptyList()
        val scalar = of.firstScalar() ?: return emptyList()
        val result = ArrayList<PinyinSyllable>()
        val packed = table.packed[scalar]
        if (packed != null) {
            for (p in packed) {
                val idx = p shr 3
                val tone = p and 7
                if (idx >= table.syllables.size) continue
                val s = table.syllableCache[idx]
                result.add(PinyinSyllable(raw = s.raw, initial = s.initial, final = s.final, tone = tone))
            }
        }
        val extra = extraReadings[of]
        if (extra != null) {
            for ((raw, tone) in extra) {
                val s = Pinyin.make(raw, tone)
                if (s !in result) result.add(s)
            }
        }
        return result
    }

    /** True when the character has at least one known Mandarin reading. */
    fun hasReading(ch: String): Boolean {
        if (ch.isEmpty()) return false
        val scalar = ch.firstScalar() ?: return false
        return table.packed.containsKey(scalar) || extraReadings.containsKey(ch)
    }
}

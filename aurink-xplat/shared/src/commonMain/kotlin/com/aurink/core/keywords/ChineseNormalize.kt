package com.aurink.core.keywords

import com.aurink.core.util.toCps

/**
 * Text classification + simplified -> traditional normalization.
 *
 * Matching itself already works in pinyin space (頤 and 颐 read identically),
 * so normalization is used for the guard lexicon and learned-error
 * comparisons — and is exposed for the app to normalize display text if it
 * wants. The corrector only ever rewrites the spans it matched; untouched
 * text is returned exactly as the ASR produced it, so a wrong-variant
 * conversion can never leak into the user's text.
 *
 * Ported from Shared/Keywords/ChineseNormalize.swift. Keys are code-point
 * strings; the aligned OpenCC strings contain surrogate-pair characters,
 * so the map is built by code point, never by UTF-16 unit.
 */
object ChineseNormalize {

    /** Char-level simplified -> traditional (OpenCC STCharacters, first variant). Aligned strings decoded once. */
    val simplifiedToTraditional: Map<String, String> by lazy {
        val keys = PinyinTableData.simplifiedChars.toCps()
        val vals = PinyinTableData.traditionalChars.toCps()
        val map = HashMap<String, String>(minOf(keys.size, vals.size))
        for (i in 0 until minOf(keys.size, vals.size)) {
            map[keys[i]] = vals[i]
        }
        map
    }

    fun toTraditional(s: String): String =
        buildString(s.length) { for (ch in s.toCps()) append(simplifiedToTraditional[ch] ?: ch) }

    /** Han character we can pronounce (covers the whole packed table). */
    fun isHan(ch: String): Boolean = PinyinTable.hasReading(ch)

    /**
     * ASCII letters/digits plus the few signs common in product names
     * (C++, C#, .NET, .claude).
     */
    fun isASCIIWordChar(ch: String): Boolean {
        if (ch.length != 1) return false
        val c = ch[0]
        if (c.code > 0x7F) return false
        return c.isLetterOrDigit() || c == '+' || c == '#' || c == '.'
    }
}

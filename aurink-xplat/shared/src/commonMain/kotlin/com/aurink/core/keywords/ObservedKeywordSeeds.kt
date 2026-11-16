package com.aurink.core.keywords

/**
 * Speaker-specific observations, not a universal pronunciation dictionary.
 * Display for review; do not silently append these to an active alias list.
 * Only an explicit per-alias user choice should activate one. Common words
 * remain blocked even after insertion; context-aware approval belongs in UI.
 *
 * Ported verbatim from Shared/Keywords/ObservedKeywordSeeds.swift.
 */
object ObservedKeywordSeeds {
    data class Suggestion(val keyword: String, val heardAs: String, val note: String)

    val suggestions: List<Suggestion> = listOf(
        Suggestion(keyword = "楊知頤", heardAs = "楊之怡", note = "exact_pinyin"),
        Suggestion(keyword = "聽筆", heardAs = "聽比", note = "exact_pinyin"),
        Suggestion(keyword = "聽筆", heardAs = "天筆", note = "fuzzy(t-ian vs t-ing, bi same)"),
        Suggestion(keyword = "霧峰", heardAs = "悟蜂", note = "exact_pinyin"),
        Suggestion(keyword = "未途", heardAs = "繪圖", note = "alias(risky real word, require context/low priority)"),
        Suggestion(keyword = "Aurink", heardAs = "馬慧見", note = "alias"),
        Suggestion(keyword = "Hushkey", heardAs = "Qki", note = "alias"),
        Suggestion(keyword = "Kaggle", heardAs = "Cgo掃", note = "alias"),
        Suggestion(keyword = "TestFlight", heardAs = "cath lights", note = "alias(latin edit distance)"),
        Suggestion(keyword = "Qwen", heardAs = "串", note = "alias"),
        Suggestion(keyword = "Dolphin", heardAs = "兜水", note = "alias"),
        Suggestion(keyword = "楊紫怡", heardAs = "楊子的的", note = "alias/prefix(楊子+junk)"),
        Suggestion(keyword = "楊紫怡", heardAs = "楊芝怡", note = "exact_pinyin(from earlier clip: zhi vs zi needs fuzzy z/zh)"),
        Suggestion(keyword = "Cloudflare", heardAs = "Clofair", note = "alias(latin edit distance)"),
        Suggestion(keyword = "OpenRouter", heardAs = "Operter", note = "alias(latin edit distance)"),
    )

    /**
     * Owner-specific opt-in seeding hook. Call only for this owner's profile,
     * never for new/general users. Existing aliases are preserved.
     *
     * NOTE: the Swift source calls this on first launch, guarded by a comment
     * claiming the owner approved these seeds. That approval could not be
     * verified from user-channel evidence during the port, so nothing calls
     * this automatically on the new platforms yet; wire it up only after the
     * owner confirms.
     */
    fun seedOwnerDefaults(store: KeywordStore) {
        val disabled: Set<String> = setOf("繪圖", "串", "兜水", "天筆", "至於", "楊芝怡")
        for (seed in suggestions) {
            if (disabled.contains(seed.heardAs)) continue
            val entry = store.entries.firstOrNull { it.text == seed.keyword }
            if (entry != null) {
                if (!entry.aliases.contains(seed.heardAs)) {
                    entry.aliases = entry.aliases + seed.heardAs
                    store.update(entry)
                }
            } else {
                store.add(text = seed.keyword, aliases = listOf(seed.heardAs))
            }
        }
    }
}

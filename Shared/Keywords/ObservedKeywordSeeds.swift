import Foundation

/// Speaker-specific observations, not a universal pronunciation dictionary.
/// Display for review; do not silently append these to an active alias list.
/// Only an explicit per-alias user choice should activate one. Common words
/// remain blocked even after insertion; context-aware approval belongs in UI.
enum ObservedKeywordSeeds {
    struct Suggestion: Sendable {
        let keyword: String
        let heardAs: String
        let note: String
    }
    static let suggestions: [Suggestion] = [
        Suggestion(keyword: "楊知頤", heardAs: "楊之怡", note: "exact_pinyin"),
        Suggestion(keyword: "聽筆", heardAs: "聽比", note: "exact_pinyin"),
        Suggestion(keyword: "聽筆", heardAs: "天筆", note: "fuzzy(t-ian vs t-ing, bi same)"),
        Suggestion(keyword: "霧峰", heardAs: "悟蜂", note: "exact_pinyin"),
        Suggestion(keyword: "未途", heardAs: "繪圖", note: "alias(risky real word, require context/low priority)"),
        Suggestion(keyword: "Aurink", heardAs: "馬慧見", note: "alias"),
        Suggestion(keyword: "Hushkey", heardAs: "Qki", note: "alias"),
        Suggestion(keyword: "Kaggle", heardAs: "Cgo掃", note: "alias"),
        Suggestion(keyword: "TestFlight", heardAs: "cath lights", note: "alias(latin edit distance)"),
        Suggestion(keyword: "Qwen", heardAs: "串", note: "alias"),
        Suggestion(keyword: "Dolphin", heardAs: "兜水", note: "alias"),
        Suggestion(keyword: "楊紫怡", heardAs: "楊子的的", note: "alias/prefix(\u694a\u5b50+junk)"),
        Suggestion(keyword: "楊紫怡", heardAs: "楊芝怡", note: "exact_pinyin(from earlier clip: zhi vs zi needs fuzzy z/zh)"),
        Suggestion(keyword: "Cloudflare", heardAs: "Clofair", note: "alias(latin edit distance)"),
        Suggestion(keyword: "OpenRouter", heardAs: "Operter", note: "alias(latin edit distance)"),
    ]
    /// Owner-specific opt-in seeding hook. Call only for this owner's profile,
    /// never for new/general users. Existing aliases are preserved.
    static func seedOwnerDefaults(into store: KeywordStore) {
        let disabled: Set<String> = ["繪圖", "串", "兜水", "天筆", "至於", "楊芝怡"]
        for seed in suggestions where !disabled.contains(seed.heardAs) {
            if var entry = store.entries.first(where: { $0.text == seed.keyword }) {
                if !entry.aliases.contains(seed.heardAs) {
                    entry.aliases.append(seed.heardAs); store.update(entry)
                }
            } else { store.add(text: seed.keyword, aliases: [seed.heardAs]) }
        }
    }

}

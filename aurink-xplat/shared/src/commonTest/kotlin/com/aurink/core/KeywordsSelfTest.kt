package com.aurink.core

import com.aurink.core.keywords.ChineseNormalize
import com.aurink.core.keywords.KeywordCorrector
import com.aurink.core.keywords.KeywordEntry
import com.aurink.core.keywords.KeywordStore
import com.aurink.core.keywords.ObservedKeywordSeeds
import com.aurink.core.keywords.PinyinTable
import com.aurink.core.keywords.SuppressionReason
import com.aurink.core.util.PlatformFiles
import com.aurink.core.util.cpsJoin
import com.aurink.core.util.randomUuidString
import com.aurink.core.util.toCps
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Keyword post-correction self-test, ported from Tests/KeywordsSelfTest/main.swift.
 *
 * Two suites, matching the two ways this layer can fail:
 *   RECALL - ASR mishearings of a keyword must be corrected.
 *   TRAP   - ordinary speech (including homophone traps) must pass through
 *            byte-for-byte unchanged. A false rewrite is worse than a miss.
 */
class KeywordsSelfTest {

    private fun tmpDir(): String =
        "${PlatformFiles.tempDir()}/aurink-kwtest-${randomUuidString()}"

    @Test
    fun recallTrapAndBehavior() {
        val dir = tmpDir()
        fun p(name: String) = "$dir/$name"
        val store = KeywordStore(p("keywords.json"))
        val zy = store.add(text = "知頤")!!
        zy.learnedErrors = zy.learnedErrors + "意頤"
        store.update(zy)
        store.add(text = "紀靜怡")
        store.add(text = "奕翔")
        store.add(text = "以琳")
        store.add(text = "聽筆", aliases = listOf("Aurink"))
        store.add(text = "Cloudflare", aliases = listOf("克勞夫雷爾"))
        store.add(text = "OpenRouter")
        store.add(text = "Claude", aliases = listOf("克勞德"))
        store.add(text = "Colab")

        // risk classification sanity
        assertEquals(KeywordEntry.Risk.HighRisk, store.entries.first { it.text == "知頤" }.risk,
            "知頤 is flagged high-risk (homophone of 之一/質疑)")
        assertEquals(KeywordEntry.Risk.Normal, store.entries.first { it.text == "以琳" }.risk,
            "以琳 is normal risk")

        val corrector = KeywordCorrector(store = store, options = KeywordCorrector.Options(automaticPhonetic = true))

        // Recall set: ASR mishearings must be corrected.
        val recall = listOf(
            "我明天要跟知儀開會" to "我明天要跟知頤開會",
            "知意說的沒錯" to "知頤說的沒錯",
            "明天找義翔討論一下" to "明天找奕翔討論一下",
            "依琳的報告我看過了" to "以琳的報告我看過了",
            "我用聽比記了會議重點" to "我用聽筆記了會議重點",
            "這個功能要用 cloudflare 的 workers" to "這個功能要用 Cloudflare 的 workers",
            "你試試看 open router" to "你試試看 OpenRouter",
            "claude 寫的程式碼品質不錯" to "Claude 寫的程式碼品質不錯",
            "把檔案傳到克勞德那邊" to "把檔案傳到Claude那邊",
            "我用 colab 跑實驗" to "我用 Colab 跑實驗",
            "知頤跟義翔明天都會來" to "知頤跟奕翔明天都會來",
            "紀金怡的簡報做得很好" to "紀靜怡的簡報做得很好", // Taiwan in/ing merge on a 3-char keyword
            "我跟知仪开会" to "我跟知頤开会", // simplified input -> traditional keyword spelling
            "待會意頤會打給你" to "待會知頤會打給你", // learned error (not pinyin-close)
            "openrouter 設定好了" to "OpenRouter 設定好了",
        )
        for ((input, expect) in recall) {
            val r = corrector.correct(input)
            assertEquals(expect, r.corrected, "recall: $input")
        }

        // Trap set: must pass through unchanged (false-rewrite checks).
        val traps = listOf(
            "這是原因之一,不要再質疑了", // 之一 / 質疑 sound like 知頤
            "語音輸入真的很好用",
            "他們之間的友誼很深厚",
            "我先去倒垃圾再出門", // Taiwan reading lèsè in table, no keyword collision
            "法國的治安最近不太好",
            "這件衣服穿起來很舒適",
            "會議的重點我已經記下來了",
            "請把門關上,外面很吵",
            "這個方案的效益評估做完了",
            "我覺得這樣做比較好",
            "the cloud server is down again", // cloud vs Claude
            "we should collaborate on this", // collaborate vs Colab
            "could you open the door",
            "知頤本人已經知道了", // already correct stays correct
            "我明天下午有會議,後天上午也有",
            "記得把錄音檔案刪掉",
            "他說明天會下雨,要帶傘",
            "這件事跟他沒有關係",
        )
        for (t in traps) {
            val r = corrector.correct(t)
            assertEquals(t, r.corrected, "trap must pass through: $t")
        }

        // Ambiguity: two keywords equally plausible -> no rewrite, suppressed instead.
        val ambStore = KeywordStore(p("amb.json"))
        ambStore.add(text = "知頤")
        ambStore.add(text = "知儀")
        val amb = KeywordCorrector(store = ambStore, options = KeywordCorrector.Options(automaticPhonetic = true))
            .correct("知意說的沒錯")
        assertEquals("知意說的沒錯", amb.corrected, "ambiguous match is not rewritten")
        assertTrue(amb.suppressed.any { it.reason == SuppressionReason.Ambiguous },
            "ambiguous match reported as suppressed")

        // Toggle off: pass through.
        val off = KeywordCorrector(store = store, options = KeywordCorrector.Options(isEnabled = false))
        assertEquals("我明天要跟知儀開會", off.correct("我明天要跟知儀開會").corrected,
            "correction disabled passes text through")

        // Spans: reported with original + replacement for undo/display.
        val r = corrector.correct("我明天要跟知儀開會")
        assertEquals(1, r.spans.size, "one span")
        assertEquals("知儀", r.spans[0].original, "span records original")
        assertEquals("知頤", r.spans[0].replacement, "span records replacement")
        assertEquals(5..6, r.spans[0].range, "span range counts code points in corrected text")

        // Common-word suppression is reported, not silent.
        val sup = corrector.correct("這是原因之一")
        assertEquals("這是原因之一", sup.corrected, "common word not overwritten")
        assertTrue(sup.suppressed.any { it.reason == SuppressionReason.CommonWord && it.suggested == "知頤" },
            "common-word guard suppresses and reports")

        // Single-char keyword ignored by default.
        val single = KeywordStore(p("single.json"))
        single.add(text = "陳")
        assertEquals("早晨的陽光", KeywordCorrector(store = single).correct("早晨的陽光").corrected,
            "single-char keyword off by default")

        // learnFromEdit records an observed ASR error.
        val learnStore = KeywordStore(p("learn.json"))
        learnStore.add(text = "知頤")
        val learned = learnStore.learnFromEdit(original = "之頤", corrected = "知頤")
        assertEquals(listOf("之頤"), learned?.learnedErrors, "learnFromEdit records the observed error")
        assertEquals("知頤明天會來", KeywordCorrector(store = learnStore).correct("之頤明天會來").corrected,
            "learned error matches tightly")

        // Persistence.
        assertEquals(listOf("之頤"), KeywordStore(p("learn.json")).entries.firstOrNull()?.learnedErrors,
            "store persists learned errors")
    }

    @Test
    fun tableSanityAndDefaults() {
        // Polyphones and Taiwan readings survive the packed round trip.
        assertTrue(PinyinTable.readings("重").any { it.raw == "chong" }, "polyphone 重 has chong2")
        assertTrue(PinyinTable.readings("垃").any { it.raw == "le" && it.tone == 4 }, "Taiwan reading 垃 le4 present")
        assertTrue(PinyinTable.readings("頤").any { it.raw == "yi" && it.tone == 2 }, "頤 reads yi2")
        assertEquals("知儀開會", ChineseNormalize.toTraditional("知仪开会"), "simplified input normalizes")
    }

    @Test
    fun defaultModeIsReviewOnly() {
        val store = KeywordStore("${tmpDir()}/review.json")
        store.add(text = "知頤")
        // Default mode: fuzzy/phonetic evidence alone is review-only.
        val safe = KeywordCorrector(store = store).correct("我明天要跟知儀開會")
        assertFalse(safe.didChange, "default phonetic matches do not rewrite")
        assertTrue(safe.suppressed.any { it.reason == SuppressionReason.NeedsReview },
            "default phonetic matches require review")
    }

    @Test
    fun observedAliases() {
        // Real speaker observations: explicit aliases may recover arbitrary scripts.
        val realStore = KeywordStore("${tmpDir()}/real.json")
        for (seed in ObservedKeywordSeeds.suggestions) {
            val existing = realStore.entries.firstOrNull { it.text == seed.keyword }
            if (existing != null) {
                existing.aliases = existing.aliases + seed.heardAs
                realStore.update(existing)
            } else {
                realStore.add(text = seed.keyword, aliases = listOf(seed.heardAs))
            }
        }
        val real = KeywordCorrector(store = realStore)
        for ((source, target) in listOf(
            "Qki" to "Hushkey", "cath lights" to "TestFlight", "Clofair" to "Cloudflare",
            "Operter" to "OpenRouter", "馬慧見" to "Aurink", "Cgo掃" to "Kaggle", "楊子的的" to "楊紫怡",
        )) {
            assertEquals(target, real.correct(source).corrected, "explicit reviewed alias: $source")
        }
        for (t in listOf("繪圖", "串", "至於", "公司", "公式", "今天才會開始", "這是原因之一", "不要質疑語音")) {
            assertEquals(t, real.correct(t).corrected, "real-word trap: $t")
        }
        for (text in listOf(
            "今天天氣很好我們晚上去吃火鍋吧",
            "這份報告的公式要再檢查一次",
            "我覺得這家公司的服務還不錯",
            "下禮拜三下午三點開會記得帶電腦",
            "他說明天可能會下雨所以我們改到室內",
        )) {
            assertEquals(text, real.correct(text).corrected, "owner no-keyword clip unchanged: $text")
        }

        // Two length-changing aliases: protected ranges must refer to FINAL text.
        val multiple = real.correct("Qki 和 cath lights")
        val chars = multiple.corrected.toCps()
        for (span in multiple.spans) {
            assertEquals(span.replacement,
                chars.subList(span.range.first, span.range.last + 1).cpsJoin(),
                "final replacement range remains valid")
        }

        val protectStore = KeywordStore("${tmpDir()}/protect.json")
        protectStore.add(text = "Hushkey")
        protectStore.add(text = "Aurink", aliases = listOf("Hushkey"))
        assertEquals("Hushkey", KeywordCorrector(store = protectStore).correct("Hushkey").corrected,
            "existing canonical keyword is protected from an alias collision")
    }
}

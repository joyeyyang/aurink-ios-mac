import Foundation

// Keyword post-correction self-test. Built and run by the keywords-selftest
// job in build.yml:
//   swiftc -swift-version 5 -o keywordstest Shared/Keywords/*.swift Tests/KeywordsSelfTest/main.swift
//
// Two suites, matching the two ways this layer can fail:
//   RECALL — ASR mishearings of a keyword must be corrected.
//   TRAP   — ordinary speech (including homophone traps) must pass through
//            byte-for-byte unchanged. A false rewrite is worse than a miss.
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "PASS " : "FAIL ") + name)
    if !ok { failures += 1 }
}

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aurink-kwtest-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
let store = KeywordStore(fileURL: tmp.appendingPathComponent("keywords.json"))
var zy = store.add(text: "知頤")!
zy.learnedErrors.append("意頤")
store.update(zy)
store.add(text: "紀靜怡")
store.add(text: "奕翔")
store.add(text: "以琳")
store.add(text: "聽筆", aliases: ["Aurink"])
store.add(text: "Cloudflare", aliases: ["克勞夫雷爾"])
store.add(text: "OpenRouter")
store.add(text: "Claude", aliases: ["克勞德"])
store.add(text: "Colab")

// risk classification sanity
check(store.entries.first { $0.text == "知頤" }?.risk == .highRisk, "知頤 is flagged high-risk (homophone of 之一/質疑)")
check(store.entries.first { $0.text == "以琳" }?.risk == .normal, "以琳 is normal risk")

var experimental = KeywordCorrector.Options()
experimental.automaticPhonetic = true
let corrector = KeywordCorrector(store: store, options: experimental)

// MARK: - Recall set: ASR mishearings must be corrected
let recall: [(String, String)] = [
    ("我明天要跟知儀開會", "我明天要跟知頤開會"),
    ("知意說的沒錯", "知頤說的沒錯"),
    ("明天找義翔討論一下", "明天找奕翔討論一下"),
    ("依琳的報告我看過了", "以琳的報告我看過了"),
    ("我用聽比記了會議重點", "我用聽筆記了會議重點"),
    ("這個功能要用 cloudflare 的 workers", "這個功能要用 Cloudflare 的 workers"),
    ("你試試看 open router", "你試試看 OpenRouter"),
    ("claude 寫的程式碼品質不錯", "Claude 寫的程式碼品質不錯"),
    ("把檔案傳到克勞德那邊", "把檔案傳到Claude那邊"),
    ("我用 colab 跑實驗", "我用 Colab 跑實驗"),
    ("知頤跟義翔明天都會來", "知頤跟奕翔明天都會來"),
    ("紀金怡的簡報做得很好", "紀靜怡的簡報做得很好"),   // Taiwan in/ing merge on a 3-char keyword
    ("我跟知仪开会", "我跟知頤开会"),                  // simplified input -> traditional keyword spelling
    ("待會意頤會打給你", "待會知頤會打給你"),          // learned error (not pinyin-close)
    ("openrouter 設定好了", "OpenRouter 設定好了"),
]
var recallHits = 0
for (input, expect) in recall {
    let r = corrector.correct(input)
    if r.corrected == expect {
        recallHits += 1
    } else {
        check(false, "recall: \(input) -> got \(r.corrected), want \(expect)")
    }
}
print("recall: \(recallHits)/\(recall.count)")

// MARK: - Trap set: must pass through unchanged (false-rewrite checks)
let traps: [String] = [
    "這是原因之一,不要再質疑了",       // 之一 / 質疑 sound like 知頤
    "語音輸入真的很好用",
    "他們之間的友誼很深厚",
    "我先去倒垃圾再出門",               // Taiwan reading lèsè in table, no keyword collision
    "法國的治安最近不太好",
    "這件衣服穿起來很舒適",
    "會議的重點我已經記下來了",
    "請把門關上,外面很吵",
    "這個方案的效益評估做完了",
    "我覺得這樣做比較好",
    "the cloud server is down again",  // cloud vs Claude
    "we should collaborate on this",   // collaborate vs Colab
    "could you open the door",
    "知頤本人已經知道了",               // already correct stays correct
    "我明天下午有會議,後天上午也有",
    "記得把錄音檔案刪掉",
    "他說明天會下雨,要帶傘",
    "這件事跟他沒有關係",
]
var trapClean = 0
for t in traps {
    let r = corrector.correct(t)
    if r.corrected == t {
        trapClean += 1
    } else {
        check(false, "trap: \(t) was rewritten to \(r.corrected)")
    }
}
print("traps unchanged: \(trapClean)/\(traps.count)")

// MARK: - Behavior checks
// Ambiguity: two keywords equally plausible -> no rewrite, suppressed instead.
let ambStore = KeywordStore(fileURL: tmp.appendingPathComponent("amb.json"))
ambStore.add(text: "知頤")
ambStore.add(text: "知儀")
let amb = KeywordCorrector(store: ambStore, options: experimental).correct("知意說的沒錯")
check(amb.corrected == "知意說的沒錯", "ambiguous match is not rewritten")
check(amb.suppressed.contains { $0.reason == .ambiguous }, "ambiguous match reported as suppressed")

// Toggle off: pass through.
var off = KeywordCorrector.Options()
off.isEnabled = false
check(KeywordCorrector(store: store, options: off).correct("我明天要跟知儀開會").corrected == "我明天要跟知儀開會",
      "correction disabled passes text through")

// Spans: reported with original + replacement for undo/display.
let r = corrector.correct("我明天要跟知儀開會")
check(r.spans.count == 1 && r.spans[0].original == "知儀" && r.spans[0].replacement == "知頤",
      "span records original and replacement")
check(r.spans.first?.range == 5..<7, "span range counts Characters in corrected text")

// Common-word suppression is reported, not silent.
let sup = corrector.correct("這是原因之一")
check(sup.corrected == "這是原因之一" && sup.suppressed.contains { $0.reason == .commonWord && $0.suggested == "知頤" },
      "common-word guard suppresses and reports")

// Single-char keyword ignored by default.
let single = KeywordStore(fileURL: tmp.appendingPathComponent("single.json"))
single.add(text: "陳")
check(KeywordCorrector(store: single).correct("早晨的陽光").corrected == "早晨的陽光",
      "single-char keyword off by default")

// learnFromEdit records an observed ASR error.
let learnStore = KeywordStore(fileURL: tmp.appendingPathComponent("learn.json"))
learnStore.add(text: "知頤")
let learned = learnStore.learnFromEdit(original: "之頤", corrected: "知頤")
check(learned?.learnedErrors == ["之頤"], "learnFromEdit records the observed error")
check(KeywordCorrector(store: learnStore).correct("之頤明天會來").corrected == "知頤明天會來",
      "learned error matches tightly")

// Persistence.
check(KeywordStore(fileURL: tmp.appendingPathComponent("learn.json")).entries.first?.learnedErrors == ["之頤"],
      "store persists learned errors")

// Table sanity: polyphones and Taiwan readings survive the packed round trip.
check(PinyinTable.readings(of: "重").contains { $0.raw == "chong" }, "polyphone 重 has chong2")
check(PinyinTable.readings(of: "垃").contains { $0.raw == "le" && $0.tone == 4 }, "Taiwan reading 垃 le4 present")
check(PinyinTable.readings(of: "頤").contains { $0.raw == "yi" && $0.tone == 2 }, "頤 reads yi2")
check(ChineseNormalize.toTraditional("知仪开会") == "知儀開會", "simplified input normalizes")

// Default mode: an identical reading (same syllables AND tones) is applied,
// because that is what the 關鍵字校正 switch promises. A near miss (a tone slip)
// is still only a suggestion until 音近自動替換 is turned on.
let exactSound = KeywordCorrector(store: store).correct("我明天要跟知儀開會")
check(exactSound.corrected == "我明天要跟知頤開會" && exactSound.spans.count == 1,
      "identical pinyin is applied by default")
let nearSound = KeywordCorrector(store: store).correct("我明天要跟知意開會")
check(!nearSound.didChange && nearSound.suppressed.contains { $0.reason == .needsReview },
      "near phonetic matches still require review")

// Owner's report: the ASR wrote the name's homophone (楊知怡 for 楊知頤).
let nameStore = KeywordStore(fileURL: tmp.appendingPathComponent("name.json"))
nameStore.add(text: "楊知頤")
let name = KeywordCorrector(store: nameStore).correct("我是楊知怡，昨天開會")
check(name.corrected == "我是楊知頤，昨天開會", "a listed name's homophone is corrected by default")

// Real speaker observations: explicit aliases may recover arbitrary scripts.
let realStore = KeywordStore(fileURL: tmp.appendingPathComponent("real.json"))
for seed in ObservedKeywordSeeds.suggestions {
    if let existing = realStore.entries.first(where: { $0.text == seed.keyword }) {
        var e = existing; e.aliases.append(seed.heardAs); realStore.update(e)
    } else { realStore.add(text: seed.keyword, aliases: [seed.heardAs]) }
}
let real = KeywordCorrector(store: realStore)
for (source, target) in [("Qki", "Hushkey"), ("cath lights", "TestFlight"), ("Clofair", "Cloudflare"), ("Operter", "OpenRouter"), ("馬慧見", "Aurink"), ("Cgo掃", "Kaggle"), ("楊子的的", "楊紫怡")] {
    check(real.correct(source).corrected == target, "explicit reviewed alias: \(source)")
}
for t in ["繪圖", "串", "至於", "公司", "公式", "今天才會開始", "這是原因之一", "不要質疑語音"] {
    check(real.correct(t).corrected == t, "real-word trap: \(t)")
}
for text in ["今天天氣很好我們晚上去吃火鍋吧", "這份報告的公式要再檢查一次", "我覺得這家公司的服務還不錯", "下禮拜三下午三點開會記得帶電腦", "他說明天可能會下雨所以我們改到室內"] {
    check(real.correct(text).corrected == text, "owner no-keyword clip unchanged: \(text)")
}
// Two length-changing aliases: protected ranges must refer to FINAL text.
let multiple = real.correct("Qki 和 cath lights")
for span in multiple.spans {
    let chars = Array(multiple.corrected)
    check(String(chars[span.range]) == span.replacement, "final replacement range remains valid")
}

let protectStore = KeywordStore(fileURL: tmp.appendingPathComponent("protect.json"))
protectStore.add(text: "Hushkey")
protectStore.add(text: "Aurink", aliases: ["Hushkey"])
check(KeywordCorrector(store: protectStore).correct("Hushkey").corrected == "Hushkey", "existing canonical keyword is protected from an alias collision")

print(failures == 0 ? "ALL OK (recall \(recallHits)/\(recall.count), traps \(trapClean)/\(traps.count))" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)

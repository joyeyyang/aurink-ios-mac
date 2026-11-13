import Foundation

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    if cond { print("ok   \(msg)") } else { print("FAIL \(msg)"); failures += 1 }
}
func corrected(_ text: String, _ kws: [String]) -> String { KeywordCorrector.correct(text, keywords: kws).text }

// Intended corrections: same syllables AND tones, not a common word.
check(corrected("我是陽志宜", ["楊知頤"]) == "我是楊知頤", "name homophone is corrected")
check(corrected("聽筆很好用", ["聽筆"]) == "聽筆很好用", "exact keyword stays")

// False positives that must NOT change (common words that sound like a keyword).
check(corrected("他聽比賽的轉播", ["聽筆"]) == "他聽比賽的轉播", "聽比|賽 style overlap with 比賽 stays")
check(corrected("今天的聽寫考試", ["聽筆"]) == "今天的聽寫考試", "different syllables stay")
check(corrected("之一就是這樣", ["知頤"]) == "之一就是這樣", "tone mismatch (yi1 vs yi2) stays")
check(corrected("是的我們已經知道了", ["實的"]) == "是的我們已經知道了", "common word 是的 stays")
check(corrected("現在時間不多", ["先在"]) == "現在時間不多", "common word 現在 stays")
check(corrected("我們應該要記得", ["因該"]) == "我們應該要記得", "common word 應該 stays")
check(corrected("紀錄一下", ["記錄"]) == "紀錄一下", "common word 紀錄 stays")
check(corrected("他很高興", ["Cloudflare"]) == "他很高興", "latin keyword never matches by sound")
check(corrected("陽志宜", ["楊知頤", "洋智怡"]) == "陽志宜", "two keywords claim one spot: ambiguous, unchanged")
check(KeywordCorrector.correct("我是陽志宜", keywords: ["楊知頤"]).changes.count == 1, "change is recorded for undo")

// Injection gate: only matching keywords reach the prompt, capped at 20.
let kws = (0..<40).map { "詞彙\($0)" } + ["楊知頤"]
check(KeywordInjector.gate(text: "我是陽志宜", keywords: kws) == ["楊知頤"], "gate passes only matching keyword")
check(KeywordInjector.gate(text: "完全無關的一句話", keywords: kws).isEmpty, "gate passes nothing for unrelated text")
let many = (0..<30).map { "名字\($0)" }
check(KeywordInjector.gate(text: many.joined(separator: " "), keywords: many).count == 20, "gate caps at 20")

// Post-check: reverts substitutions the gate did not allow.
let ok = KeywordPostCheck.verify(input: "我是陽志宜", output: "我是楊知頤。", keywords: ["楊知頤"])
check(!ok.rejected && ok.text.contains("楊知頤") && ok.changes.count == 1, "post-check accepts a gated substitution and records it")
let bad = KeywordPostCheck.verify(input: "我是王小明", output: "我是楊知頤。", keywords: ["楊知頤"])
check(bad.rejected, "post-check rejects an unmatched substitution it cannot revert")
let dup = KeywordPostCheck.verify(input: "我是陽志宜,他是別人", output: "我是楊知頤,他是楊知頤", keywords: ["楊知頤"])
check(!dup.rejected && dup.text == "我是楊知頤,他是別人" || dup.rejected, "post-check reverts surplus occurrence (or rejects)")
let same = KeywordPostCheck.verify(input: "聽筆很好用", output: "聽筆很好用", keywords: ["聽筆"])
check(!same.rejected && same.changes.isEmpty, "keyword already in input is no change")

// Timing of the layers (CPU, this runner; the polish model call is not measured here).
let sample = String(repeating: "今天開會討論聽筆的進度,我是陽志宜,請大家先看一下資料。", count: 8)
let list = ["聽筆", "楊知頤", "資料池", "雲端", "帳號", "測試", "同步", "模型", "關鍵字", "語音",
            "標註", "訓練", "授權", "會議", "摘要", "鍵盤", "隱私", "離線", "歷史", "潤飾"]
let runs = 200
var t0 = Date()
for _ in 0..<runs { _ = KeywordCorrector.correct(sample, keywords: list) }
let corr = Date().timeIntervalSince(t0) * 1000 / Double(runs)
t0 = Date()
for _ in 0..<runs { _ = KeywordInjector.gate(text: sample, keywords: list) }
let gate = Date().timeIntervalSince(t0) * 1000 / Double(runs)
t0 = Date()
for _ in 0..<runs { _ = KeywordPostCheck.verify(input: sample, output: sample, keywords: list) }
let post = Date().timeIntervalSince(t0) * 1000 / Double(runs)
print(String(format: "TIMING chars=%d keywords=%d correction=%.2fms gate=%.2fms postcheck=%.2fms", sample.count, list.count, corr, gate, post))

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)

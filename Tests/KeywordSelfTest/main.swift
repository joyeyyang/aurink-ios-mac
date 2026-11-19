import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) { if !ok { failures += 1; print("FAIL \(name)") } }

let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kw-\(UUID().uuidString).json")
let store = KeywordStore(fileURL: tmp)
let kws = ["聽筆", "霧峰"]
for k in kws { _ = store.add(text: k) }

// plain text with no keywords must be untouched
for s in ["今天我們開會討論公司的公式", "至於這個問題我覺得可以", "請把繪圖和串流的部分做完"] {
    let r = KeywordLayer.correct(s, keywords: kws, store: store)
    check("untouched: \(s)", r.text == s && r.changes.isEmpty)
}
// post-check never lets the model add a keyword that was not said
let v = KeywordPostCheck.verify(input: "今天天氣很好", output: "今天聽筆天氣很好", keywords: ["聽筆"])
check("post-check reverts or rejects an unlicensed keyword", v.rejected || !v.text.contains("聽筆"))
// gate keeps only keywords that are in the text
let g = KeywordInjector.gate(text: "我用聽筆記錄", keywords: ["聽筆", "霧峰", "Cloudflare"])
check("gate only matching", g.contains("聽筆") && !g.contains("Cloudflare"))
// cap
let many = (0..<40).map { "詞語\($0)" }
check("gate cap", KeywordInjector.gate(text: many.joined(), keywords: many).count <= 20)

check("guarded keyword kept", KeywordPostCheck.keepsGuarded(output: "我用聽筆記錄", guarded: ["聽筆"]))
check("guarded keyword dropped is caught", !KeywordPostCheck.keepsGuarded(output: "我用聽比記錄", guarded: ["聽筆"]))

// ASR core: energy gate, punctuation-only, simplified -> traditional
check("gate: silence has no speech", EnergyGate.trim([Float](repeating: 0, count: 16000)) == nil)
var burst = [Float](repeating: 0, count: 16000)
for i in 6000..<10000 { burst[i] = 0.2 * sinf(Float(i) * 0.3) }
let trimmed = EnergyGate.trim(burst)
check("gate: finds the speech and drops silence", trimmed != nil && trimmed!.count < burst.count && trimmed!.count >= 4000)
check("gate: pads tiny clip", EnergyGate.padForModel([Float](repeating: 0.1, count: 100)).count == EnergyGate.minModelSamples)
check("punctuation-only is no text", ASRPostprocess.finalText(raw: " 。，… ") == nil)
check("empty is no text", ASRPostprocess.finalText(raw: "") == nil)
check("s2t on output", ASRPostprocess.finalText(raw: "开会") == "開會")
check("ctc default hook is a no-op", CTCSpotting.current.spot(keywords: ["聽筆"], logProbs: CTCLogProbs(frames: 0, vocabSize: 0, data: [], tokens: [])).isEmpty)

// Phone link: pairing URL round trip, framing, bad input
let pr = LinkPairing(host: "192.168.1.20", port: 51234, token: LinkPairing.makeToken(), name: "Joy Mac")
check("pairing url round trip", pr.url.flatMap { LinkPairing.parse($0) } == pr)
check("pairing rejects bad token", LinkPairing.parse(URL(string: "aurink://pair?h=1.2.3.4&p=80&t=zz&n=x")!) == nil)
check("pairing rejects other host", LinkPairing.parse(URL(string: "aurink://record")!) == nil)
let msg = LinkMessage.text(LinkText(id: "1", raw: "听笔", text: "聽筆", candidates: [LinkCandidate(word: "聽筆", start: 0.1, end: 0.6, score: -2.0)], duration: 1.2))
var dec = LinkFraming.Decoder()
let frame = LinkFraming.encode(msg)!
let both = frame + LinkFraming.encode(.ack(id: "1"))!
var got: [LinkMessage] = []
for byte in both { got += dec.feed(Data([byte])) }   // one byte at a time
check("framing survives byte-by-byte delivery", got == [msg, .ack(id: "1")])
var bad = LinkFraming.Decoder()
_ = bad.feed(Data([0xFF, 0xFF, 0xFF, 0xFF, 0x00]))
check("framing rejects an oversized frame", bad.failed)

// Whisper support: prompt, echo and loop gates, chunking, stitching
let wp = WhisperPrompt.make(keywords: ["聽筆", "Aurink"])
check("prompt names keywords", wp.contains("聽筆、Aurink") && wp.count <= WhisperPrompt.maxChars)
check("prompt without keywords", WhisperPrompt.make(keywords: []) == "以下是繁體中文的語音內容。")
check("prompt caps at 20 keywords", WhisperPrompt.make(keywords: (0..<40).map { "詞\($0)" }).components(separatedBy: "、").count <= 20)
check("echo of the prompt is rejected", ASRPostprocess.isPromptEcho("聽筆、Aurink。", prompt: wp))
check("empty output is an echo", ASRPostprocess.isPromptEcho(" 。", prompt: wp))
check("real sentence is not an echo", !ASRPostprocess.isPromptEcho("我今天用聽筆開會", prompt: wp))
check("repetition loop is caught", ASRPostprocess.isRepetitionLoop("謝謝謝謝謝謝謝謝謝謝謝謝"))
check("phrase loop is caught", ASRPostprocess.isRepetitionLoop("好的好的好的好的好的好的好的好的"))
check("normal text is not a loop", !ASRPostprocess.isRepetitionLoop("今天天氣很好我們去公園散步然後吃飯"))
let rate = ChunkPlanner.rate
check("short audio is one chunk", ChunkPlanner.chunks(count: 20 * rate) == [0..<(20 * rate)])
let longPlan = ChunkPlanner.chunks(count: 40 * rate)
check("long audio is covered with overlap", longPlan.first!.lowerBound == 0 && longPlan.last!.upperBound == 40 * rate
      && zip(longPlan, longPlan.dropFirst()).allSatisfy { $0.upperBound - $1.lowerBound >= rate }
      && longPlan.allSatisfy { $0.count <= 17 * rate })
check("tiny tail is merged", ChunkPlanner.chunks(count: 29 * rate + 3000).last!.count >= 2 * rate)
check("stitch drops duplicated overlap", TextStitcher.join(["今天天氣很好我們去", "我們去公園玩"]) == "今天天氣很好我們去公園玩")
check("stitch keeps unrelated parts", TextStitcher.join(["你好", "世界"]) == "你好世界")

// MARK: - Keyword usage classifier
//
// Headwords mirror 教育部《國語辭典簡編本》 coverage: it lists these ordinary
// words but no place names, brands or personal names - the same gap the real
// TSV has (窗口, 群組, 中山, 小蜜 are absent), so the corpus stays honest.
// Set AURINK_MOE_HEADWORDS / AURINK_MOE_TSV / AURINK_POS_DB to run the same
// corpus against the real bundled data instead of the stubs below.
let moeLexicon: KeywordLexicon = {
    if let path = ProcessInfo.processInfo.environment["AURINK_MOE_HEADWORDS"],
       let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
        return KeywordLexicon(headwords: String(decoding: data, as: UTF8.self))
    }
    return KeywordLexicon(words: ["質疑", "威信", "徵信", "建議", "進行", "完成", "討論"])
}()

// POS stub mirroring the bundled aurink_pos_zh.sqlite rows for the corpus words
// (威信/小蜜/平果/南港/才玉/家宏 are absent there too, as in the real table).
let posStub = KeywordPOS(memory: [
    "質疑": "VERB:55,NOUN:45",
    "徵信": "NOUN:100",
    "建議": "NOUN:53,VERB:47",
    "進行": "VERB:100",
    "完成": "VERB:100",
    "討論": "VERB:59,NOUN:41",
    "中山": "PROPN:100",
    "窗口": "NOUN:100",
    "群組": "NOUN:100",
])
let posTable: KeywordPOS = {
    if let path = ProcessInfo.processInfo.environment["AURINK_POS_DB"],
       let p = KeywordPOS(url: URL(fileURLWithPath: path)) { return p }
    return posStub
}()

func classifyCase(_ id: String, _ text: String, _ spoken: String) -> KeywordVerdict {
    let chars = Array(text)
    let spokenChars = Array(spoken)
    guard !spokenChars.isEmpty, spokenChars.count <= chars.count,
          let start = (0...(chars.count - spokenChars.count)).first(where: {
              String(chars[$0..<($0 + spokenChars.count)]) == spoken
          }) else {
        failures += 1
        print("FAIL \(id): span not found for \(spoken) in \(text)")
        return KeywordVerdict(usage: .abstain, reason: "span not found")
    }
    return KeywordUsageClassifier.classify(text: text, range: start..<(start + spokenChars.count),
                                           spoken: spoken, lexicon: moeLexicon, pos: posTable)
}

func expectUsage(_ id: String, _ text: String, _ spoken: String, _ want: KeywordUsage) {
    let v = classifyCase(id, text, spoken)
    check("\(id) \(want.rawValue): \(text) [\(v.reason)]", v.usage == want)
}

let usageCases: [(String, String, String, KeywordUsage)] = [
    // A. verb vs name (same word). Name slots rewrite, predicates do not.
    ("A1", "這個專案的質疑窗口先給業務確認", "質疑", .properName),
    ("A2", "質疑窗口那邊的合約要重簽", "質疑", .properName),
    ("A3", "我明天會跟質疑窗口確認", "質疑", .properName),
    ("A4", "合約寄給質疑", "質疑", .properName),
    ("A5", "這件事要問質疑", "質疑", .properName),
    ("A6", "質疑那邊的戴爾專案要跟里奧對一下", "質疑", .properName),
    ("A7", "我對這件事有點質疑，先不要簽", "質疑", .commonWord),
    ("A8", "質疑這個做法不合理", "質疑", .commonWord),
    ("A9", "他很質疑這個安排", "質疑", .commonWord),
    ("A10", "這個做法受到很多質疑", "質疑", .commonWord),
    ("A11", "客戶提出了一些質疑", "質疑", .commonWord),
    ("A12", "不要再質疑了", "質疑", .commonWord),
    ("A13", "這個決定引來不少質疑", "質疑", .commonWord),
    ("A14", "質疑這兩個字怎麼寫？", "質疑", .commonWord),
    // B. name vs name (neither is a word).
    ("B1", "請才玉那邊先準備", "才玉", .properName),
    ("B2", "才玉的合約要重簽", "才玉", .properName),
    ("B3", "知頤窗口那邊的才玉合約要重簽", "才玉", .properName),
    ("B4", "以安說明天要交", "以安", .properName),
    ("B5", "這個案子給以安處理", "以安", .properName),
    ("B6", "開文說下週要交", "開文", .properName),
    ("B7", "把文件交給開文", "開文", .properName),
    // C. noun vs noun: only clear collocations decide.
    ("C1", "用威信傳給我", "威信", .properName),
    ("C2", "他在公司建立威信", "威信", .commonWord),
    ("C3", "威信那個群組加我一下", "威信", .abstain),
    ("C4", "這件事有點徵信問題", "徵信", .commonWord),
    // D. place vs place: 南港 is not a headword, so no automatic rewrite.
    ("D1", "明天去內胡站集合", "內胡", .properName),
    ("D2", "他住中山北路", "中山", .abstain),
    // E. brand vs everyday word.
    ("E1", "小蜜手機什麼時候出", "小蜜", .properName),
    ("E2", "她是他的小蜜", "小蜜", .abstain),
    ("E3", "平果的發表會", "平果", .properName),
    // F. exact homophone of a name.
    ("F2", "里奧說明天要交報告", "里奧", .properName),
    // G. traps.
    ("G2", "陳志遠說下週交", "陳志遠", .abstain),
    // H. held-out families (not used while tuning the lists).
    ("H1", "請進行那邊先報價", "進行", .properName),
    ("H2", "這個專案要進行確認", "進行", .commonWord),
    ("H3", "完成說明天要交", "完成", .commonWord),
    ("H4", "這件事已經完成", "完成", .commonWord),
    ("H5", "請建議窗口處理", "建議", .properName),
    ("H6", "我建議這樣做", "建議", .commonWord),
    ("H7", "家宏的合約要重簽", "家宏", .properName),
    ("H8", "嘉宏跟家宏都要來", "家宏", .properName),
    ("H9", "亞婷說下週交", "亞婷", .properName),
    ("H10", "平果電腦什麼時候出", "平果", .abstain),
    ("H11", "南港展覽館", "南港", .abstain),
    ("H12", "討論一下這個案子", "討論", .commonWord),
    ("H13", "質疑的團隊明天到", "質疑", .commonWord),
    ("H14", "才玉的團隊明天到", "才玉", .properName),
    ("H15", "合約寄給亞婷", "亞婷", .properName),
    ("H16", "已經完成了", "完成", .commonWord),
    ("H17", "進行的窗口要換人", "進行", .commonWord),
]
for c in usageCases { expectUsage(c.0, c.1, c.2, c.3) }

func decideCase(_ text: String, _ spoken: String, _ keyword: String, _ score: Double) -> KeywordDecision {
    let chars = Array(text)
    let spokenChars = Array(spoken)
    guard let start = (0...(chars.count - spokenChars.count)).first(where: {
        String(chars[$0..<($0 + spokenChars.count)]) == spoken
    }) else { return .keep }
    return KeywordUsageClassifier.decide(spoken: spoken, keyword: keyword, score: score,
                                         text: text, range: start..<(start + spokenChars.count),
                                         lexicon: moeLexicon, pos: posTable).decision
}

check("score gate blocks a low-similarity candidate",
      decideCase("把 report 寄給 Kevn", "Kevn", "Kevin", 0.80) == .keep)
check("name in name slot replaces",
      decideCase("里奧說明天要交報告", "里奧", "李奧", 1.0) == .replace)
check("predicate is never rewritten",
      decideCase("我對這件事有點質疑，先不要簽", "質疑", "知頤", 1.0) == .keep)
check("idempotent on the canonical spelling",
      decideCase("知頤說明天要交報告", "知頤", "知頤", 1.0) == .keep)
check("uncertain case becomes a suggestion, not a rewrite",
      decideCase("她是他的小蜜", "小蜜", "小米", 0.95) == .suggest)
// End-to-end through KeywordCorrector with the usage gate on.
func gateCorrect(_ text: String, keywords: [String]) -> String {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kw-gate-\(UUID().uuidString).json")
    let st = KeywordStore(fileURL: tmp)
    for k in keywords { _ = st.add(text: k) }
    var opts = KeywordCorrector.Options()
    opts.automaticPhonetic = true
    opts.usageGate = KeywordUsageGate(lexicon: moeLexicon, pos: posTable)
    return KeywordCorrector(store: st, options: opts).correct(text).corrected
}
check("gate replaces a name in a name slot", gateCorrect("合約寄給質疑", keywords: ["知頤"]) == "合約寄給知頤")
check("gate replaces an exact homophone name", gateCorrect("里奧說明天要交", keywords: ["李奧"]) == "李奧說明天要交")
check("gate keeps a predicate", gateCorrect("我對這件事有點質疑", keywords: ["知頤"]) == "我對這件事有點質疑")
check("gate keeps a PROPN place name", gateCorrect("他住中山北路", keywords: ["鐘山"]) == "他住中山北路")
check("gate only suggests an ambiguous noun", gateCorrect("威信那個群組加我一下", keywords: ["為信"]) == "威信那個群組加我一下")
check("gate leaves unrelated text alone", gateCorrect("今天開會討論公司的公式", keywords: ["知頤"]) == "今天開會討論公司的公式")

// POS table alone decides when there is no syntax evidence.
let posOnly = KeywordUsageClassifier.classify(text: "質疑這個做法不合理", range: 0..<2,
                                              spoken: "質疑", lexicon: .empty, pos: posStub)
check("POS-known word is commonWord even with an empty lexicon",
      posOnly.usage == .commonWord && posOnly.reason.contains("詞性表"))
let propnOnly = KeywordUsageClassifier.classify(text: "他住中山北路", range: 2..<4,
                                                spoken: "中山", lexicon: .empty, pos: posStub)
check("POS PROPN is abstain (both readings are names)", propnOnly.usage == .abstain && propnOnly.reason.contains("PROPN"))
check("empty POS + empty lexicon still uses syntax",
      KeywordUsageClassifier.classify(text: "里奧說明天要交", range: 0..<2, spoken: "里奧",
                                      lexicon: .empty, pos: .empty).usage == .properName)
check("POS stub: 威信 is unknown, like the real table", !posStub.isKnown("威信"))


// Lexicon parsing: first column only, malformed lines skipped, s2t matching.
let tsvLexicon = KeywordLexicon(tsv: "質疑\tㄓˊ ㄧˊ\tzhí yí\n壞行\n\n威信\tㄨㄟ ㄒㄧㄣˋ\twēi xìn\n")
check("lexicon reads headwords only", tsvLexicon.count == 2 && tsvLexicon.contains("質疑"))
check("lexicon matches simplified input", tsvLexicon.contains("质疑"))
check("lexicon rejects empty and unknown", !tsvLexicon.contains("") && !tsvLexicon.contains("窗口"))
check("empty lexicon", KeywordLexicon.empty.count == 0)

// Optional: the generated dictionary, when present (not in CI).
if let path = ProcessInfo.processInfo.environment["AURINK_MOE_TSV"] {
    let t0 = Date()
    let loaded = try? KeywordLexicon(tsvContentsOf: URL(fileURLWithPath: path))
    let ms = Date().timeIntervalSince(t0) * 1000
    check("MOE lexicon loads", loaded != nil)
    if let lex = loaded {
        print(String(format: "MOE lexicon: %d headwords, load %.0fms", lex.count, ms))
        check("MOE lexicon is the full export", lex.count > 40_000)
        check("MOE corpus ran against the real headwords", moeLexicon.count == lex.count)
        check("MOE gap: 窗口 is absent", !lex.contains("窗口"))
    }
}

// Optional: the real bundled tables, when paths are given (not in CI).
if let path = ProcessInfo.processInfo.environment["AURINK_POS_DB"] {
    let t0 = Date()
    let loaded = KeywordPOS(url: URL(fileURLWithPath: path))
    let openMs = Date().timeIntervalSince(t0) * 1000
    check("POS db opens read-only", loaded != nil)
    if let p = loaded {
        print(String(format: "POS db open %.0fms", openMs))
        check("POS has 質疑 as VERB first", p.tags(for: "質疑").first?.0 == "VERB")
        check("POS PROPN 中山", p.isProperNoun("中山"))
        check("POS gap: 威信 absent", !p.isKnown("威信"))
        check("POS matches simplified input", p.isKnown("质疑"))
        let t1 = Date()
        for _ in 0..<1000 { _ = p.tags(for: "質疑") }
        print(String(format: "POS lookup: %.4fms each", Date().timeIntervalSince(t1)))
    }
}

// timing (real measurement on this machine)
let text = String(repeating: "我今天用聽筆做會議記錄然後整理成文件。", count: 8)
let t0 = Date()
let c = KeywordLayer.correct(text, keywords: kws, store: store)
let t1 = Date()
_ = KeywordInjector.gate(text: text, keywords: kws)
let t2 = Date()
_ = KeywordPostCheck.verify(input: text, output: c.text, keywords: kws)
let t3 = Date()
print(String(format: "TIMING chars=%d keywords=%d correction=%.2fms gate=%.2fms postcheck=%.2fms",
             text.count, kws.count, t1.timeIntervalSince(t0)*1000, t2.timeIntervalSince(t1)*1000, t3.timeIntervalSince(t2)*1000))
print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)

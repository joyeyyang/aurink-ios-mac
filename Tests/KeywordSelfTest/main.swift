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

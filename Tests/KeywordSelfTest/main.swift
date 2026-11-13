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

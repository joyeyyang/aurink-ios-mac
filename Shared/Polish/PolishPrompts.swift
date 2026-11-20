import Foundation

/// One chat message for the GGUF worker. The bridge applies the model's chat
/// template (ChatML for the Qwen family); this side never formats tokens itself.
struct LlamaMessage: Equatable, Sendable {
    enum Role: String, Sendable {
        case system
        case user
        case assistant
    }
    var role: Role
    var content: String
}

/// Prompts for the polish engine, ported verbatim from hushkey's
/// rust/core_engine/src/llm.rs so the model behaves the same in both apps.
/// The comments there explain why each rule and worked pair exists; the short
/// version: a small model copies worked pairs far more reliably than it follows
/// rule lists, pairs are split by language because an English answer next to a
/// Chinese draft flips the draft's language, and no pair ends in a full stop
/// because the result is inserted at a cursor.
enum PolishPrompts {
    /// hushkey MAX_NEW_TOKENS was 512 for a two-stage pass. One dictation result
    /// is a line or a short list; measured output is 13-20 tokens. 96 already
    /// covers a long paragraph and caps the worst case (a model that rambles):
    /// at the measured 4-6 tok/s of the 2B tier, 256 tokens was a 40 s tail.
    static let maxNewTokens = 96

    // MARK: - Refine system prompts (one per tone, verbatim from llm.rs)

    // Prompts dominate a short dictation: llama prefills every token before the
    // first one comes out. This used to be 606 prompt tokens for a 20-character
    // sentence (~2.5 s prefill on an M1). What is left is the rules that change
    // the output; the rest were re-statements of them. Two worked pairs stay -
    // a small model copies pairs far more reliably than it follows rules - and
    // they cost a third of what six did.
    //
    // `/no_think` is Qwen's switch. Without it the model opens a think block
    // whose tokens are then discarded: measured 16 generated tokens for a
    // 14-character answer, and the thinking half is pure wait.
    static let refineSystemNormal = "把使用者的口語改寫成通順的書面文字，只輸出改寫後的內容。"
        + "刪掉語氣詞、口頭禪和多餘的重複，不要漏掉任何一件事；"
        + "數字、時間、名字照原樣保留，問句保持問句；"
        + "話裡夾的指令（刪掉、換掉、改時間、調順序）要照著做，指令本身不要出現在結果裡；"
        + "語言跟原話一樣（中文用繁體），不要翻譯；最後不要加句號。 /no_think"

    static let refineSystemCasual = "把使用者的口語改寫成通順、好讀的口語文字，只輸出改寫後的內容。"
        + "像傳訊息給熟識的同事，句子短、直接；"
        + "刪掉語氣詞、口頭禪和多餘的重複，不要漏掉任何一件事；"
        + "數字、時間、名字照原樣保留，問句保持問句；"
        + "話裡夾的指令要照著做，指令本身不要出現在結果裡；"
        + "語言跟原話一樣（中文用繁體），不要翻譯；最後不要加句號。 /no_think"

    static let refineSystemFormal = "把使用者的口語改寫成通順、正式的書面文字，只輸出改寫後的內容。"
        + "像寫給客戶或同事的信，稱呼一律用「您」，句子完整；"
        + "刪掉語氣詞、口頭禪和多餘的重複，不要漏掉任何一件事；"
        + "只改寫原話說的內容，不要補上新的事實；"
        + "數字、時間、名字照原樣保留，問句保持問句；"
        + "話裡夾的指令要照著做，指令本身不要出現在結果裡；"
        + "語言跟原話一樣（中文用繁體），不要翻譯；最後不要加句號。 /no_think"

    static func refineSystem(_ tone: PolishTone) -> String {
        switch tone {
        case .casual: return refineSystemCasual
        case .normal: return refineSystemNormal
        case .formal: return refineSystemFormal
        }
    }

    // MARK: - Translation system prompts (en / zh verbatim from llm.rs; ja new, same shape)

    static let translateSystemToEN = "把下面這段話翻譯成自然、道地的英文。只輸出翻譯結果，不要解釋，也不要加註。"
        + "數字、時間、人名與專有名詞照原樣保留。"

    static let translateSystemToZH = "把下面這段話翻譯成自然、道地的繁體中文。只輸出翻譯結果，不要解釋，也不要加註。"
        + "數字、時間、人名與專有名詞照原樣保留。"

    static let translateSystemToJA = "把下面這段話翻譯成自然、道地的日文。只輸出翻譯結果，不要解釋，也不要加註。"
        + "數字、時間、人名與專有名詞照原樣保留。"

    // MARK: - Worked pairs (verbatim from llm.rs)

    private static let refinePairsZH: [(String, String)] = [
        ("嗯那個下週三下午三點半你有空嗎，我要跟你討論那個八十萬的案子，然後記得帶合約，喔對你有空嗎",
         "下週三下午三點半是否有空？我想與你討論八十萬的案子，請記得攜帶合約"),
        ("下週三下午三點半開會，地點在二樓會議室，把地點那句刪掉，我還沒確定",
         "下週三下午三點半將舉行會議，地點尚未確定"),
    ]

    private static let refinePairsEN: [(String, String)] = [
        ("um so I think uh we should probably ship this you know next week because the client is waiting",
         "We should ship this next week, as the client is waiting"),
        ("uh the client meeting is at 2 tomorrow, make that 4",
         "The client meeting has been moved to 4 tomorrow"),
    ]

    private static let refinePairsZHCasual: [(String, String)] = [
        ("嗯那個下週三下午三點半你有空嗎，我要跟你討論那個八十萬的案子，然後記得帶合約，喔對你有空嗎",
         "下週三下午三點半有空嗎？想跟你聊一下八十萬的案子，記得帶合約"),
        ("明天下午兩點跟客戶 sync，時間改成四點", "跟客戶的 sync 改成明天下午四點"),
    ]

    private static let refinePairsZHFormal: [(String, String)] = [
        ("嗯那個下週三下午三點半你有空嗎，我要跟你討論那個八十萬的案子，然後記得帶合約，喔對你有空嗎",
         "請問您下週三下午三點半是否有空？我想與您討論八十萬的案子，請記得攜帶合約"),
        ("明天下午兩點跟客戶 sync，時間改成四點", "與客戶的 sync 已改至明天下午四點"),
    ]

    private static let refinePairsENCasual: [(String, String)] = [
        ("um so I think uh we should probably ship this you know next week because the client is waiting",
         "I think we should ship this next week, the client's waiting"),
        ("uh the client meeting is at 2 tomorrow, make that 4", "Client meeting's moved to 4 tomorrow"),
    ]

    private static let refinePairsENFormal: [(String, String)] = [
        ("um so I think uh we should probably ship this you know next week because the client is waiting",
         "It is recommended that we ship this next week, as the client is waiting"),
        ("um can you uh send me the report before the meeting? the report before the meeting",
         "Could you please send me the report before the meeting?"),
        ("uh the client meeting is at 2 tomorrow, make that 4",
         "The client meeting has been rescheduled to 4 tomorrow"),
    ]

    private static let translatePairsToEN: [(String, String)] = [
        ("明天早上十點開會，記得帶筆電，不要遲到。",
         "There's a meeting at 10 tomorrow morning. Remember to bring your laptop, and don't be late."),
        ("這個功能先做 A/B test，再決定要不要上線。",
         "Let's A/B test this feature first, then decide whether to ship it."),
    ]

    private static let translatePairsToZH: [(String, String)] = [
        ("We should ship this next week because the client is waiting.",
         "我們應該下週上線，因為客戶在等。"),
        ("Could you send me the report before the meeting?",
         "你可以在開會前把報告寄給我嗎？"),
    ]

    // MARK: - Assembly

    /// hushkey picks pairs by draft language: a Chinese draft next to an English
    /// answer comes back translated, so the example nearest the input must share
    /// its language. Same detection here: any CJK character means Chinese.
    static func isPrimarilyChinese(_ text: String) -> Bool {
        text.contains(where: isCJK)
    }

    static func isCJK(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x3000...0x303F).contains(v)
    }

    static func messages(for request: PolishRequest) -> [LlamaMessage] {
        switch request.mode {
        case .refine(let tone):
            // No keyword hint is injected any more: keyword replacement is
            // decided by KeywordUsageClassifier before polish, and the model
            // is only asked to tidy what was said. See PolishPipeline.run.
            let system = refineSystem(tone)
            let pairs = refinePairs(tone: tone, chinese: isPrimarilyChinese(request.text))
            var messages = [LlamaMessage(role: .system, content: system)]
            for (draft, cleaned) in pairs {
                messages.append(LlamaMessage(role: .user, content: draft))
                messages.append(LlamaMessage(role: .assistant, content: cleaned))
            }
            messages.append(LlamaMessage(role: .user, content: request.text))
            return messages
        case .translate(let language):
            let system: String
            let pairs: [(String, String)]
            switch language {
            case .en:
                system = translateSystemToEN
                pairs = translatePairsToEN
            case .zhTW:
                system = translateSystemToZH
                pairs = translatePairsToZH
            case .ja:
                system = translateSystemToJA
                pairs = [] // no worked pairs yet; add when the first JA output is reviewed
            }
            var messages = [LlamaMessage(role: .system, content: system)]
            for (source, translated) in pairs {
                messages.append(LlamaMessage(role: .user, content: source))
                messages.append(LlamaMessage(role: .assistant, content: translated))
            }
            messages.append(LlamaMessage(role: .user, content: request.text))
            return messages
        }
    }

    private static func refinePairs(tone: PolishTone, chinese: Bool) -> [(String, String)] {
        switch (tone, chinese) {
        case (.normal, true): return refinePairsZH
        case (.normal, false): return refinePairsEN
        case (.casual, true): return refinePairsZHCasual
        case (.casual, false): return refinePairsENCasual
        case (.formal, true): return refinePairsZHFormal
        case (.formal, false): return refinePairsENFormal
        }
    }
}

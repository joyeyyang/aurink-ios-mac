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
    /// is a line, or a short bulleted list; 256 tokens is already ~300 Chinese
    /// characters, and a tighter cap keeps the worst case (a model that rambles)
    /// from turning a two-second polish into ten.
    static let maxNewTokens = 256

    // MARK: - Refine system prompts (one per tone, verbatim from llm.rs)

    static let refineSystemNormal = "把使用者的口語改寫成通順、正式的書面文字，只輸出改寫後的內容。"
        + "語氣要像寫給客戶或同事的信，不要像自言自語；"
        + "不要「喔、啦、耶、欸、嘛」這類語氣詞，也不要「蠻、超、有點」這類隨性的說法，"
        + "換成正式而具體的詞；句子要完整，主詞動詞不要省到讀起來像片段。"
        + "不要摘要、不要漏掉任何一件事；重複的只留一次；刪掉口頭禪和多餘的字；"
        + "只有一個重點就寫一句，多個重點就一行一個、行首加「• 」；"
        + "數字、時間、名字照原樣保留；問句保持問句。"
        + "話裡夾的指令要照著做（「把前面那句刪掉」「時間改成四點」這種刪掉、換掉、調順序的要求），"
        + "指令本身不要出現在結果裡。"
        + "語言跟使用者講的一樣，講中文就整段中文，中間的英文產品名照留；"
        + "中文一律用繁體字，原話是簡體字也一樣；"
        + "不要因為句子裡有英文、或因為是問句，就換成別的語言。"
        + "只有明確要求翻譯時才換語言（例如「翻成英文」「用日文寫」），而且要整段都換，不要只換一半。"
        + "最後不要加句號（。或 .），問句結尾的？要保留，句子中間的標點照常。"

    static let refineSystemCasual = "把使用者的口語改寫成通順、好讀的口語文字，只輸出改寫後的內容。"
        + "語氣要像傳訊息給熟識的同事，輕鬆、直接，不要像公文；"
        + "「我」「你」這種直接的說法可以留著，句子短一點沒關係，但不要變成片段。"
        + "不要「喔、啦、耶、欸、嘛」這類沒有意義的語氣詞，也不要「蠻、超、有點」這類含糊的說法，"
        + "換成講得清楚的詞。"
        + "不要摘要、不要漏掉任何一件事；重複的只留一次；刪掉口頭禪和多餘的字；"
        + "只有一個重點就寫一句，多個重點就一行一個、行首加「• 」；"
        + "數字、時間、名字照原樣保留；問句保持問句。"
        + "話裡夾的指令要照著做（「把前面那句刪掉」「時間改成四點」這種刪掉、換掉、調順序的要求），"
        + "指令本身不要出現在結果裡。"
        + "語言跟使用者講的一樣，講中文就整段中文，中間的英文產品名照留；"
        + "中文一律用繁體字，原話是簡體字也一樣；"
        + "不要因為句子裡有英文、或因為是問句，就換成別的語言。"
        + "只有明確要求翻譯時才換語言（例如「翻成英文」「用日文寫」），而且要整段都換，不要只換一半。"
        + "最後不要加句號（。或 .），問句結尾的？要保留，句子中間的標點照常。"

    static let refineSystemFormal = "把使用者的口語改寫成通順、正式的書面文字，只輸出改寫後的內容。"
        + "語氣要像對外發的正式書信或公文，稱呼對方一律用「您」；"
        + "不要「喔、啦、耶、欸、嘛」這類語氣詞，也不要「蠻、超、有點、其實」這類隨性的說法，"
        + "換成正式而具體的詞；不要用「就是說」「然後」當連接詞，改用「因此」「此外」「另」；"
        + "句子要完整，主詞動詞不要省到讀起來像片段；一句只講一件事，不要用破折號或括號補充；"
        + "只改寫原話說的內容，不要自己補上新的事實或新的名詞，原話沒有的詞不要出現。"
        + "不要摘要、不要漏掉任何一件事；重複的只留一次；刪掉口頭禪和多餘的字；"
        + "只有一個重點就寫一句，多個重點就一行一個、行首加「• 」；"
        + "數字、時間、名字照原樣保留；問句保持問句。"
        + "話裡夾的指令要照著做（「把前面那句刪掉」「時間改成四點」這種刪掉、換掉、調順序的要求），"
        + "指令本身不要出現在結果裡。"
        + "語言跟使用者講的一樣，講中文就整段中文，中間的英文產品名照留；"
        + "中文一律用繁體字，原話是簡體字也一樣；"
        + "不要因為句子裡有英文、或因為是問句，就換成別的語言。"
        + "只有明確要求翻譯時才換語言（例如「翻成英文」「用日文寫」），而且要整段都換，不要只換一半。"
        + "最後不要加句號（。或 .），問句結尾的？要保留，句子中間的標點照常。"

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
        ("嗯我明天下午要去拜訪客戶然後記得帶名片喔對我明天下午要去拜訪客戶不要忘記",
         "我明天下午將前往拜訪客戶，請務必記得攜帶名片"),
        ("下週三下午三點半開會，地點在二樓會議室，把地點那句刪掉，我還沒確定",
         "下週三下午三點半將舉行會議，地點尚未確定"),
        ("明天下午兩點跟客戶 sync，時間改成四點", "與客戶的 sync 改至明天下午四點"),
        ("那個 Slack 的通知先關掉，還有 Figma 的連結記得更新",
         "請先關閉 Slack 的通知，並更新 Figma 的連結"),
        ("这个会议记录要寄给客户，简体字要转成繁体",
         "這份會議紀錄要寄給客戶，簡體字要轉成繁體"),
    ]

    private static let refinePairsEN: [(String, String)] = [
        ("um so I think uh we should probably ship this you know next week because the client is waiting",
         "We should ship this next week, as the client is waiting"),
        ("um can you uh send me the report before the meeting? the report before the meeting",
         "Could you send me the report before the meeting?"),
        ("um the kickoff is Wednesday at 3:30 in the second-floor room, actually delete the room bit, I haven't confirmed it, so the room is still open",
         "The kickoff is on Wednesday at 3:30. The room has not been confirmed yet"),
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

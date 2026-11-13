import Foundation

/// Guard lexicon: words too common to ever be overwritten by a keyword.
///
/// The single most damaging failure of a post-corrector is silently turning a
/// word the user actually said into a keyword that merely sounds like it
/// (「這是原因之一」→「這是原因知頤」). So any candidate window whose text is a
/// common, valid word is suppressed and reported instead of replaced. Keep
/// this list boring and high-frequency; it is the precision floor.
enum KeywordGuardLexicon {

    /// Traditional Chinese function words and high-frequency words.
    /// Compared after simplified->traditional normalization.
    static let commonWords: Set<String> = [
        // function words / single chars worth guarding
        "繪圖", "串", "才會", "的", "了", "嗎", "呢", "啊", "嘛", "在", "就", "都", "也", "和", "跟", "把", "被", "讓",
        "很", "更", "最", "我", "你", "他", "她", "它", "們", "這", "那", "有", "沒", "是", "不",
        "會", "能", "要", "去", "來", "說", "看", "得", "地", "著", "過",
        // pronouns, demonstratives, adverbs
        "我們", "你們", "他們", "這個", "那個", "一個", "什麼", "怎麼", "為什麼", "可以", "沒有",
        "因為", "所以", "但是", "如果", "已經", "還是", "就是", "只是", "不是", "不要", "不用",
        "不能", "不會", "知道", "覺得", "應該", "可能", "真的", "現在", "今天", "明天", "昨天",
        "自己", "別人", "大家", "有時候", "經常", "通常", "偶爾", "從來", "正在", "將要", "曾經",
        "剛才", "馬上", "立刻", "漸漸", "突然", "忽然", "其實", "當然", "大概", "也許", "恐怕",
        "難道", "究竟", "到底", "反正", "順便", "故意", "特意", "千萬", "根本", "簡直", "幾乎",
        // classic homophone traps for name-like keywords
        "意思", "意見", "意義", "之一", "質疑", "置疑", "語音", "語言", "預言", "寓言", "醫院",
        "意願", "依舊", "依據", "一致", "一直", "一定", "一般", "一樣", "一起", "一下", "一些",
        "原因", "結果", "目的", "目標", "方法", "方式", "方向", "方面", "情況", "狀況", "環境",
        "機會", "關係", "經驗", "習慣", "能力", "壓力", "動力", "心情", "態度", "印象", "感覺",
        "感受", "想法", "看法", "做法", "說法",
        "玉英", "語意", "羽翼", "雨衣", "沐浴", "友人", "有人", "悠然", "油然", "毅然", "依然",
        "不然", "佈置", "不知", "佈局", "局部", "侷促",
        // everyday nouns / verbs (high frequency)
        "時間", "東西", "事情", "地方", "問題", "工作", "上班", "下班", "開會", "會議", "報告",
        "設計", "開發", "測試", "系統", "程式", "軟體", "資料", "數據", "功能", "版本", "更新",
        "安裝", "下載", "上傳", "儲存", "開啟", "關閉", "開始", "結束", "完成", "取消", "確認",
        "同意", "拒絕", "接受", "參加", "出席", "請假", "加班", "休假", "假期", "生日", "慶祝",
        "感謝", "謝謝", "請問", "再見", "你好", "您好",
        "吃飯", "早餐", "午餐", "晚餐", "飲料", "咖啡", "水果", "餐廳", "食物", "衣服", "鞋子",
        "房子", "公寓", "房間", "客廳", "廚房", "浴室", "臥室", "公園", "商店", "市場", "超市",
        "銀行", "郵局", "車站", "機場", "捷運", "火車", "高鐵", "飛機", "計程車", "司機", "乘客",
        "手機", "電話", "電腦", "網路", "網站", "郵件", "訊息", "通知", "新聞", "音樂", "電影",
        "電視", "遊戲", "運動", "旅遊", "旅行", "老師", "同學", "朋友", "家人", "爸爸", "媽媽",
        "哥哥", "姊姊", "弟弟", "妹妹", "先生", "小姐", "醫生", "警察", "老闆", "經理", "員工",
        "客戶", "公司", "學校", "醫院",
        "重要", "困難", "簡單", "容易", "方便", "麻煩", "危險", "安全", "正常", "特別", "普通",
        "奇怪", "有趣", "無聊", "可愛", "可怕", "可惡", "可憐", "可惜", "好笑", "好玩", "好吃",
        "好喝", "好聽", "好看", "難吃", "難看", "難聽",
        "垃圾", "潛水", "滑鼠", "鍵盤", "螢幕", "耳機", "麥克風", "喇叭", "相機", "鏡頭", "電池",
        "充電", "插座", "開關", "燈泡", "桌子", "椅子", "沙發", "枕頭", "棉被", "毛巾", "牙刷",
        "牙膏", "肥皂", "鏡子", "梳子", "吹風機", "洗衣機", "冰箱", "冷氣", "電風扇", "暖氣",
        "微波爐", "烤箱", "電鍋", "水龍頭", "馬桶", "陽台", "窗戶", "門口", "玄關", "走廊",
        "樓梯", "電梯", "地下室", "頂樓", "屋頂", "圍牆", "大門", "門鈴", "管理員", "警衛",
        "鄰居", "住戶", "社區", "大樓",
    ]

    /// English words too common to overwrite with a product-name keyword
    /// (cloud vs Claude, could vs Claude, router vs OpenRouter, ...).
    /// Compared lowercase.
    static let commonEnglish: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "of", "to", "in", "on", "at", "for", "with",
        "from", "by", "is", "are", "was", "were", "be", "been", "it", "its", "this", "that",
        "these", "those", "there", "their", "they", "them", "he", "she", "we", "you", "i", "me",
        "him", "her", "us", "not", "no", "yes", "do", "does", "did", "done", "have", "has", "had",
        "cloud", "could", "should", "would", "close", "closed", "code", "cold", "call", "called",
        "clause", "cause", "course", "card", "care", "core", "curl", "world", "word", "work",
        "open", "router", "route", "routine", "about", "above", "again", "below", "under", "over",
        "after", "before", "between", "into", "out", "off", "up", "down", "left", "right",
    ]
}

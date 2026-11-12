import Foundation

struct HistoryItem: Identifiable {
    enum Kind { case plain, meeting, todo }
    let id = UUID()
    var time: String
    var text: String
    var kind: Kind = .plain
}

struct HistoryDay: Identifiable {
    let id = UUID()
    var title: String
    var items: [HistoryItem]
}

struct MeetingLine: Identifiable {
    let id = UUID()
    var initial: String
    var name: String
    var time: String
    var text: String
    var speaking = false
}

enum Sample {
    static let rawZh = "就是說那個,呃,下週三的 review 我想嗯改成下午兩點,然後然後麻煩你把設計稿那個最新版傳給我。"
    static let polishedZh = "下週三的 review 改成下午兩點。麻煩你把最新版設計稿傳給我。"

    static let history: [HistoryDay] = [
        HistoryDay(title: "今天 — 11月12日", items: [
            HistoryItem(time: "17:02", text: "下週三的 review 改成下午兩點,麻煩把最新版設計稿…"),
            HistoryItem(time: "16:40", text: "V8 訓練進度同步 — 42:18 · 3 位講者", kind: .meeting),
            HistoryItem(time: "15:21", text: "The deploy is blocked: the migration script keeps timing…"),
            HistoryItem(time: "11:08", text: "記得把 AliMeeting 標成 CC BY-SA,跟乾淨授權分開…", kind: .todo),
        ]),
        HistoryDay(title: "昨天 — 11月11日", items: [
            HistoryItem(time: "22:47", text: "動效不要太花俏,讓它不要那麼生硬就好…"),
            HistoryItem(time: "16:31", text: "介面上面那一欄太擠,手機版選單收進左上角…"),
        ]),
    ]

    static let meeting: [MeetingLine] = [
        MeetingLine(initial: "陳", name: "陳以琳", time: "16:38:02", text: "GPU 那邊 V8 跑完之前,9B 的改寫先不要排進去。"),
        MeetingLine(initial: "王", name: "王奕翔", time: "16:38:40", text: "同意。資料池那邊我先把 AliMeeting 分開標。"),
        MeetingLine(initial: "我", name: "你", time: "正在說話", text: "好,那授權標成 CC BY-SA,每筆審過才進訓練 — 時間軸我來對。", speaking: true),
    ]
}

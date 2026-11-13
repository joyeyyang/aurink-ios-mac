import Foundation

/// Slice B can provide an LLM-backed implementation of this. Until then `RuleBasedSummarizer` runs.
protocol MeetingSummarizing: Sendable {
    func summarize(_ segments: [MeetingSegment]) async throws -> MeetingSummary
}

/// Extractive summary from keywords. No model, no network: runs fully offline.
struct RuleBasedSummarizer: MeetingSummarizing {
    static let decisionKeys = ["決定", "決議", "定案", "確定", "同意", "拍板", "就這樣", "decided", "agreed", "we'll go with", "approved", "let's go with"]
    static let actionKeys = ["麻煩", "請你", "請各位", "記得", "負責", "待辦", "跟進", "需要", "要先", "下週", "明天", "action item", "todo", "to-do", "follow up", "need to", "i'll ", "i will ", "will send", "by friday", "by monday"]

    func summarize(_ segments: [MeetingSegment]) async throws -> MeetingSummary {
        var decisions: [String] = []
        var actions: [ActionItem] = []
        var sentences: [String] = []
        for seg in segments {
            for s in Self.sentences(seg.text) {
                sentences.append(s)
                let low = s.lowercased()
                let isAction = Self.actionKeys.contains { low.contains($0) }
                let isDecision = Self.decisionKeys.contains { low.contains($0) }
                if isDecision, !decisions.contains(s) { decisions.append(s) }
                if isAction, !isDecision { actions.append(ActionItem(text: s, owner: seg.speaker)) }
            }
        }
        let people = Array(Set(segments.map(\.speaker))).sorted()
        let span = (segments.last?.end ?? 0) - (segments.first?.start ?? 0)
        var overview = sentences.prefix(2).joined(separator: " ")
        if overview.isEmpty { overview = "沒有可整理的內容。" }
        overview += "\n\(people.count) 位說話者 · \(MeetingFormat.clock(span)) · \(segments.count) 段"
        return MeetingSummary(overview: overview, decisions: Array(decisions.prefix(12)), actions: Array(actions.prefix(20)))
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for ch in text {
            cur.append(ch)
            if "。！？!?\n".contains(ch) || (ch == "." && cur.count > 3) {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t) }
                cur = ""
            }
        }
        let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { out.append(t) }
        return out
    }
}

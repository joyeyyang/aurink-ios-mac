import Foundation

enum MeetingExport {
    static func markdown(_ m: MeetingSession) -> String {
        var s = "# \(m.title)\n\n"
        s += "\(m.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(MeetingFormat.clock(m.duration))\n\n"
        if m.isDemo { s += "> 示範內容,不是真實錄音。\n\n" }
        if let sum = m.summary {
            s += "## 概要\n\n\(sum.overview)\n\n"
            s += "## 決議\n\n"
            s += sum.decisions.isEmpty ? "(無)\n\n" : sum.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            s += "## 待辦\n\n"
            s += sum.actions.isEmpty ? "(無)\n\n" : sum.actions.map { "- [\($0.done ? "x" : " ")] \($0.text)" + ($0.owner.map { " (\($0))" } ?? "") }.joined(separator: "\n") + "\n\n"
        }
        s += "## 逐字稿\n\n"
        for g in m.segments { s += "**\(g.speaker)** [\(MeetingFormat.clock(g.start))] \(g.text)\n\n" }
        return s
    }

    /// Writes the Markdown to a temp file and returns its URL, for ShareLink / save panels.
    static func writeFile(_ m: MeetingSession) throws -> URL {
        let name = m.title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).md")
        try markdown(m).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

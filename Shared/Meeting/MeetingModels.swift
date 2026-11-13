import Foundation

/// One piece of ASR output with timing, as the transcript feed delivers it.
/// `start` / `end` are seconds since the meeting began.
struct TranscriptChunk: Codable, Hashable, Sendable {
    var start: TimeInterval
    var end: TimeInterval
    var text: String
    var speaker: String?
}

/// A readable block of the transcript: consecutive chunks merged by speaker and pauses.
struct MeetingSegment: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var start: TimeInterval
    var end: TimeInterval
    var speaker: String
    var text: String
}

struct ActionItem: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var text: String
    var owner: String?
    var done = false
}

struct MeetingSummary: Codable, Hashable, Sendable {
    var overview: String
    var decisions: [String]
    var actions: [ActionItem]
}

struct MeetingSession: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var startedAt: Date
    var duration: TimeInterval = 0
    var chunks: [TranscriptChunk] = []
    var segments: [MeetingSegment] = []
    var summary: MeetingSummary?
    var ended = false
    /// True when the transcript is built-in demo text, not ASR output.
    var isDemo = false
}

enum MeetingFormat {
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    static func initial(_ name: String) -> String {
        guard let c = name.first else { return "?" }
        return String(c).uppercased()
    }
}

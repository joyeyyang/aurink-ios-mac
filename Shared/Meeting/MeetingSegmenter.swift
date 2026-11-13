import Foundation

/// Merges raw ASR chunks into segments. Pure and deterministic, so it is unit-testable.
struct MeetingSegmenter: Sendable {
    /// A silence longer than this starts a new segment.
    var maxGap: TimeInterval = 2.5
    /// A segment never spans more than this many seconds.
    var maxSpan: TimeInterval = 45
    /// A segment never holds more than this many characters.
    var maxChars = 320
    var defaultSpeaker = "說話者"

    func segment(_ chunks: [TranscriptChunk]) -> [MeetingSegment] {
        var out: [MeetingSegment] = []
        for c in chunks.sorted(by: { $0.start < $1.start }) {
            let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let who = c.speaker ?? defaultSpeaker
            if var last = out.last,
               last.speaker == who,
               c.start - last.end <= maxGap,
               c.end - last.start <= maxSpan,
               last.text.count + text.count <= maxChars {
                last.text = Self.join(last.text, text)
                last.end = max(last.end, c.end)
                out[out.count - 1] = last
            } else {
                out.append(MeetingSegment(start: c.start, end: c.end, speaker: who, text: text))
            }
        }
        return out
    }

    /// Chinese joins without a space, Latin text joins with one.
    static func join(_ a: String, _ b: String) -> String {
        guard let l = a.unicodeScalars.last, let f = b.unicodeScalars.first else { return a + b }
        let latin = { (s: Unicode.Scalar) in s.isASCII && (CharacterSet.alphanumerics.contains(s) || ",.;:!?".unicodeScalars.contains(s)) }
        return latin(l) && latin(f) ? a + " " + b : a + b
    }
}

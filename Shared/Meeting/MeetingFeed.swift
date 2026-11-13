import Foundation

/// Where meeting text comes from. The ASR glue (slice A / B) calls `push` with each recognized chunk.
/// Chunk times are seconds since the meeting started.
final class MeetingFeed: @unchecked Sendable {
    let stream: AsyncStream<TranscriptChunk>
    private let continuation: AsyncStream<TranscriptChunk>.Continuation

    init() {
        var c: AsyncStream<TranscriptChunk>.Continuation!
        stream = AsyncStream { c = $0 }
        continuation = c
    }

    func push(_ chunk: TranscriptChunk) { continuation.yield(chunk) }
    func finish() { continuation.finish() }
}

/// Built-in demo transcript so the UI can be exercised without a model. Always labelled as demo.
enum DemoTranscript {
    static let chunks: [TranscriptChunk] = [
        .init(start: 2, end: 9, text: "今天先對一下進度,GPU 那邊 V8 跑完之前,9B 的改寫先不要排進去。", speaker: "陳以琳"),
        .init(start: 10, end: 14, text: "同意,資料池那邊我先把 AliMeeting 分開標。", speaker: "王奕翔"),
        .init(start: 15, end: 20, text: "我們決定授權標成 CC BY-SA,每筆審過才進訓練。", speaker: "我"),
        .init(start: 21, end: 26, text: "麻煩奕翔下週三前把標註清單傳給大家。", speaker: "陳以琳"),
        .init(start: 40, end: 46, text: "I'll check the license list tomorrow and follow up with legal.", speaker: "我"),
    ]
}

import Foundation
import Observation

/// Runs one meeting: collects transcript chunks, keeps live segments, ends with a summary, saves.
@MainActor @Observable
final class MeetingController {
    private(set) var session: MeetingSession?
    private(set) var running = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var summarizing = false
    var error: String?

    let store: MeetingStore
    var summarizer: MeetingSummarizing = RuleBasedSummarizer()
    var segmenter = MeetingSegmenter()

    private var feed: MeetingFeed?
    private var consumer: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var resumedAt: Date?
    private var banked: TimeInterval = 0

    init(store: MeetingStore? = nil) { self.store = store ?? MeetingStore() }

    var segments: [MeetingSegment] { session?.segments ?? [] }
    var speakerCount: Int { Set(segments.map(\.speaker)).count }

    /// Starts a new meeting. The ASR glue pushes chunks into the returned feed.
    @discardableResult
    func start(title: String? = nil, demo: Bool = false) -> MeetingFeed {
        end(save: false)
        let now = Date()
        let name = title ?? "會議 " + now.formatted(date: .abbreviated, time: .shortened)
        session = MeetingSession(title: name, startedAt: now, isDemo: demo)
        banked = 0; elapsed = 0; error = nil
        let f = MeetingFeed()
        feed = f
        consumer = Task { [weak self] in
            for await c in f.stream { self?.ingest(c) }
        }
        resume()
        return f
    }

    func ingest(_ chunk: TranscriptChunk) {
        guard var s = session else { return }
        s.chunks.append(chunk)
        s.segments = segmenter.segment(s.chunks)
        session = s
        store.save(s)
    }

    func pause() {
        guard running else { return }
        banked = currentElapsed()
        resumedAt = nil
        running = false
        ticker?.cancel(); ticker = nil
        elapsed = banked
    }

    func resume() {
        guard session != nil, !running else { return }
        resumedAt = Date()
        running = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                self.elapsed = self.currentElapsed()
            }
        }
    }

    /// Seconds into the meeting, for stamping chunks from the ASR glue.
    func currentElapsed() -> TimeInterval {
        banked + (resumedAt.map { Date().timeIntervalSince($0) } ?? 0)
    }

    /// Ends the recording, builds the summary, saves.
    func finish() async {
        guard session != nil else { return }
        pause()
        feed?.finish(); feed = nil
        _ = await consumer?.value
        consumer = nil
        guard var s = session else { return }
        s.duration = max(banked, s.chunks.last?.end ?? 0)
        s.segments = segmenter.segment(s.chunks)
        s.ended = true
        elapsed = s.duration
        session = s
        summarizing = true
        do { s.summary = try await summarizer.summarize(s.segments) }
        catch { self.error = "整理失敗:\(error.localizedDescription)" }
        summarizing = false
        session = s
        store.save(s)
    }

    func toggleAction(_ id: UUID) {
        guard var s = session, var sum = s.summary,
              let i = sum.actions.firstIndex(where: { $0.id == id }) else { return }
        sum.actions[i].done.toggle()
        s.summary = sum
        session = s
        store.save(s)
    }

    func open(_ s: MeetingSession) {
        end(save: true)
        session = s
        elapsed = s.duration
    }

    /// Loads the demo transcript, labelled as demo, and ends the meeting.
    func runDemo() async {
        let f = start(title: "示範會議(非真實錄音)", demo: true)
        for c in DemoTranscript.chunks { f.push(c) }
        try? await Task.sleep(nanoseconds: 200_000_000)
        await finish()
    }

    func end(save: Bool) {
        ticker?.cancel(); ticker = nil
        consumer?.cancel(); consumer = nil
        feed?.finish(); feed = nil
        running = false
        if save, let s = session { store.save(s) }
        session = nil
    }
}

import AVFoundation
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
    private var audio: MeetingAudio?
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
        if !demo {
            let audio = MeetingAudio()
            self.audio = audio
            Task { [weak self] in
                do {
                    try await audio.start(feed: f, models: ModelManager.shared.asrDirectory)
                } catch {
                    self?.end(save: false)
                    self?.error = "無法開始會議錄音:\(error.localizedDescription)"
                }
            }
        }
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
        audio?.pause()
        banked = currentElapsed()
        resumedAt = nil
        running = false
        ticker?.cancel(); ticker = nil
        elapsed = banked
    }

    func resume() {
        guard session != nil, !running else { return }
        do { try audio?.resume() } catch { self.error = "麥克風重新啟動失敗:\(error.localizedDescription)" }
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
        await audio?.stop()   // flushes the last open block into the feed first
        audio = nil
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
        audio?.abort(); audio = nil
        ticker?.cancel(); ticker = nil
        consumer?.cancel(); consumer = nil
        feed?.finish(); feed = nil
        running = false
        if save, let s = session { store.save(s) }
        session = nil
    }
}

/// Live audio for meeting mode: mic -> fixed-length blocks -> the ASR engine ->
/// one transcript chunk per spoken block. Timestamps come from the captured
/// sample count, so a pause does not shift them. The speaker is honestly "我":
/// one mic, no diarization. Silent blocks are dropped by the engine's energy
/// gate, so quiet stretches produce no chunks.
///
/// Threading: `ingest` runs on the audio tap thread and only appends under a
/// lock; decoding runs one block at a time on `work`. Everything else is
/// called from the main actor by MeetingController.
final class MeetingAudio: @unchecked Sendable {
    /// Length of one decode block. Short enough to feel live, long enough that
    /// whisper does not starve on context.
    static let blockSeconds = 12.0
    private static let rate = 16000

    enum MeetingAudioError: LocalizedError {
        case micDenied
        var errorDescription: String? {
            "需要麥克風權限。請到系統設定允許 Aurink 使用麥克風。"
        }
    }

    private let lock = NSLock()
    private let work = DispatchQueue(label: "app.aurink.meeting", qos: .userInitiated)
    private var mic: MicCapture?
    private var engine: (any ASREngine)?
    private var feed: MeetingFeed?
    /// Seconds of captured audio before the open block.
    private var blockStart = 0.0
    /// Samples of the open block.
    private var current: [Float] = []
    /// Closed blocks waiting to be decoded: (start seconds, samples).
    private var pending: [(Double, [Float])] = []
    private var pumpRunning = false

    /// Loads the model, asks for the mic, starts capturing. Throws when the
    /// model is not installed or the mic will not open; the caller ends the
    /// meeting on a throw.
    func start(feed: MeetingFeed, models: URL?) async throws {
        let engine = ASREngineFactory.makeDefault()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try engine.load(models: models)
                    try engine.start()
                    cont.resume(returning: ())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        let granted = await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) }
        }
        guard granted else { throw MeetingAudioError.micDenied }
        lock.lock()
        self.engine = engine
        self.feed = feed
        blockStart = 0
        current = []
        pending = []
        lock.unlock()
        let mic = MicCapture()
        mic.onSamples = { [weak self] chunk in self?.ingest(chunk) }
        try mic.start(keepAlive: true)
        lock.lock()
        self.mic = mic
        lock.unlock()
    }

    /// Stops capturing but keeps the open block; `resume` continues it.
    func pause() {
        lock.lock()
        let m = mic; mic = nil
        lock.unlock()
        m?.onSamples = nil
        m?.stop(keepAlive: true)
    }

    func resume() throws {
        lock.lock()
        let already = mic != nil
        lock.unlock()
        guard !already else { return }
        let m = MicCapture()
        m.onSamples = { [weak self] chunk in self?.ingest(chunk) }
        try m.start(keepAlive: true)
        lock.lock()
        mic = m
        lock.unlock()
    }

    /// Stops the mic, decodes whatever is left, and only then returns - the
    /// controller closes the feed after this, so no chunk is lost.
    func stop() async {
        lock.lock()
        let m = mic; mic = nil
        if !current.isEmpty {
            pending.append((blockStart, current))
            current = []
            blockStart = 0
        }
        lock.unlock()
        m?.onSamples = nil
        m?.stop(keepAlive: true)
        pump()
        while true {
            lock.lock()
            let done = pending.isEmpty && !pumpRunning
            lock.unlock()
            if done { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Drops everything without decoding (the session is being discarded).
    func abort() {
        lock.lock()
        let m = mic; mic = nil
        pending.removeAll(); current = []; blockStart = 0
        lock.unlock()
        m?.onSamples = nil
        m?.stop(keepAlive: true)
    }

    // MARK: - internals (lock-protected state, decode on `work`)

    private func ingest(_ chunk: [Float]) {
        lock.lock()
        current.append(contentsOf: chunk)
        let blockSamples = Int(Self.blockSeconds) * Self.rate
        while current.count >= blockSamples {
            let piece = Array(current.prefix(blockSamples))
            current.removeFirst(blockSamples)
            pending.append((blockStart, piece))
            blockStart += Self.blockSeconds
        }
        let shouldPump = !pending.isEmpty && !pumpRunning
        lock.unlock()
        if shouldPump { pump() }
    }

    private func pump() {
        lock.lock()
        guard !pumpRunning else { lock.unlock(); return }
        pumpRunning = true
        lock.unlock()
        work.async { [weak self] in self?.pumpLoop() }
    }

    private func pumpLoop() {
        while true {
            lock.lock()
            guard let next = pending.first else {
                pumpRunning = false
                lock.unlock()
                return
            }
            pending.removeFirst()
            let engine = self.engine
            let feed = self.feed
            lock.unlock()
            var text = ""
            if let engine {
                do {
                    engine.submit(next.1)
                    text = try engine.stopAndDecode()
                } catch {
                    text = ""
                }
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let end = next.0 + Double(next.1.count) / Double(Self.rate)
                feed?.push(TranscriptChunk(start: next.0, end: end, text: trimmed, speaker: "我"))
            }
        }
    }
}

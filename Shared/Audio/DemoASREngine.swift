import Foundation

/// Fake recogniser for demo mode. Same protocol as `WhisperASREngine`, so the
/// recorder, the spool, the keyword layers and the result screen all run exactly
/// as they will with the real model.
///
/// It is not a stub that returns nothing: it returns a fixed transcript after a
/// plausible amount of audio, and it fills `peekPartial()` as the take grows, so
/// the live-text views (the Mac floating panel, the keyboard strip) have
/// something to show. The text is canned on purpose - a real engine never
/// invents a transcript, and neither should a fake one pretend to listen.
final class DemoASREngine: ASREngine {
    /// Canned takes, cycled per recording. They are written as speaker-like
    /// speech (fillers included) so the polish step has real work to do.
    static let takes: [String] = [
        "嗯那個下週三下午三點半你有空嗎,我要跟你討論那個八十萬的案子,然後記得帶合約",
        "um so I think uh we should probably ship this you know next week because the client is waiting",
        "明天下午兩點跟客戶 sync,時間改成四點",
        "那个会议记录要寄给客户,简体字要转成繁体",
    ]

    private let lock = NSLock()
    private var samples: [Float] = []
    private var takeIndex = 0
    /// Deliberate head start so a real-looking take does not need 3 s of audio.
    private let samplesPerCharacter = 1_200

    /// Low-confidence spans of the last decode. The demo fills one so the result
    /// screen's 辨識不確定 block is exercised.
    private(set) var lastCandidates: [String] = []

    func load(models: URL?) throws {}

    func start() throws {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func submit(_ chunk: [Float]) {
        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()
    }

    /// Reveals the canned take character by character as audio arrives, which is
    /// what a streaming recogniser would do.
    func peekPartial() -> String {
        lock.lock(); let count = samples.count; lock.unlock()
        let text = Self.takes[takeIndex % Self.takes.count]
        let shown = min(text.count, count / samplesPerCharacter)
        return shown > 0 ? String(text.prefix(shown)) : ""
    }

    func stopAndDecode() throws -> String {
        lock.lock()
        let count = samples.count
        samples.removeAll()
        lock.unlock()
        // Too short to be speech: say so rather than inventing a take.
        guard count > 8_000 else { lastCandidates = []; return "" }
        let text = Self.takes[takeIndex % Self.takes.count]
        takeIndex += 1
        lastCandidates = ["雨傘", "李總"]
        return ChineseNormalize.toTraditional(text)
    }
}

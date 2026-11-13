import AVFoundation
import Foundation
import OSLog

/// The take, on disk as a standard 16 kHz mono 16-bit PCM WAV, while it is
/// still being recorded.
///
/// Same reasoning as hushkey's spool: a recording held only in memory is lost
/// when the system reclaims the app mid-sentence, so every chunk is written
/// straight through. The WAV doubles as the artifact meeting mode (slice D)
/// and history (slice E) can keep or export; `prune` bounds the folder.
///
/// All methods are called from the audio worker queue after creation, so the
/// type is deliberately not thread-safe: one writer at a time, in order.
final class AudioSpool {
    static let sampleRate: Double = 16_000

    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "app.aurink", category: "audio"
    )

    /// Where takes go. Application Support today; once slice C/E adds the App
    /// Group, point `directoryOverride` at the shared container so the
    /// keyboard extension and the app see the same files.
    static var directoryOverride: URL?
    static var directory: URL {
        if let directoryOverride { return directoryOverride }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Aurink/spool", isDirectory: true)
    }

    let url: URL
    private var file: AVAudioFile?
    private let writeFormat: AVAudioFormat
    private(set) var frames: AVAudioFramePosition = 0

    init() throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        url = Self.directory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        writeFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: Self.sampleRate,
            channels: 1, interleaved: true
        )!
        file = try AVAudioFile(
            forWriting: url, settings: settings,
            commonFormat: .pcmFormatInt16, interleaved: true
        )
    }

    /// Seconds of audio on disk so far.
    var duration: Double { Double(frames) / Self.sampleRate }

    /// One 16 kHz mono float32 chunk, converted to 16-bit PCM on the way in.
    /// A failed write is logged and dropped: the recogniser already has the
    /// samples in memory, and losing one chunk beats refusing the whole take.
    func append(_ samples: [Float]) {
        guard let file, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: writeFormat, frameCapacity: AVAudioFrameCount(samples.count)
              ),
              let channel = buffer.int16ChannelData
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (i, s) in samples.enumerated() {
            let clamped = max(-1, min(1, s))
            channel[0][i] = Int16((clamped * 32767).rounded())
        }
        do {
            try file.write(from: buffer)
            frames += AVAudioFramePosition(samples.count)
        } catch {
            Self.log.error("spool write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Flushes and closes. The file stays; `discard()` is what removes it.
    func close() {
        file = nil
    }

    func discard() {
        close()
        try? FileManager.default.removeItem(at: url)
    }

    /// Keeps the newest `limit` takes, deletes the rest. Call once per
    /// finished recording so a phone that dictates a lot does not fill up
    /// (each minute is ~1.9 MB at 16 kHz mono PCM16).
    static func prune(keeping limit: Int = 20) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        let dated: [(URL, Date)] = names.filter { $0.hasSuffix(".wav") }.compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let attributes = try? manager.attributesOfItem(atPath: url.path),
                  let modified = attributes[.modificationDate] as? Date
            else { return nil }
            return (url, modified)
        }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(limit) {
            try? manager.removeItem(at: url)
        }
    }
}

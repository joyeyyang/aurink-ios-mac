import Foundation

/// Speaker diarization for meeting mode: who spoke when, merged into the
/// transcript after the meeting ends.
///
/// Design: whisper transcribes the whole stream first (it keeps its context),
/// diarization only supplies speaker time spans, and each transcript chunk is
/// relabeled by majority time overlap (`DiarizationMerge`). The merge is pure
/// Swift so it compiles and can be tested without sherpa-onnx; the sherpa
/// bridge (`SherpaMeetingDiarizer`) is compiled only when the SherpaOnnxC
/// module is linked, like the ASR fallback engine.
///
/// Meeting mode only - voice input / dictation never touches this.

/// One diarization result: `speaker` (a cluster id) talks from `start` to
/// `end`, seconds since the recording began. Spans of different speakers may
/// overlap (overlap speech).
struct DiarizationSpan: Sendable, Equatable {
    var start: Double
    var end: Double
    var speaker: Int
}

enum DiarizationMerge {
    /// A span counts toward a chunk's label only with at least this much overlap.
    static var minOverlap = 0.05

    /// Relabels each chunk with the speaker whose spans cover most of it.
    /// Cluster ids become 說話人 1, 說話人 2, ... in order of first appearance.
    /// Chunks no span covers keep their existing label.
    static func relabel(_ chunks: [TranscriptChunk], spans: [DiarizationSpan]) -> [TranscriptChunk] {
        guard !spans.isEmpty else { return chunks }
        var firstSeen: [Int: Double] = [:]
        for s in spans { firstSeen[s.speaker] = min(firstSeen[s.speaker] ?? .infinity, s.start) }
        var name: [Int: String] = [:]
        for (i, sp) in firstSeen.sorted(by: { $0.value < $1.value }).map(\.key).enumerated() {
            name[sp] = "說話人 \(i + 1)"
        }
        return chunks.map { chunk in
            var best: (speaker: Int, overlap: Double)?
            for s in spans {
                let overlap = min(chunk.end, s.end) - max(chunk.start, s.start)
                if overlap >= minOverlap, overlap > (best?.overlap ?? 0) {
                    best = (s.speaker, overlap)
                }
            }
            guard let best, let label = name[best.speaker] else { return chunk }
            var c = chunk
            c.speaker = label
            return c
        }
    }
}

#if canImport(SherpaOnnxC)
import AVFoundation
import SherpaOnnxC

/// Runs the whole pipeline over a finished meeting recording on a worker
/// queue. Returns nil when the audio cannot be read or is too short.
enum MeetingDiarization {
    static func run(wav: URL, segmentation: URL, embedding: URL) -> [DiarizationSpan]? {
        guard let samples = readWAV(wav), samples.count > 16_000 else { return nil }
        guard let d = SherpaMeetingDiarizer(segmentation: segmentation, embedding: embedding) else { return nil }
        return d.process(samples)
    }

    /// 16 kHz mono PCM16 WAV -> float samples (the spool's format).
    static func readWAV(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: file.processingFormat,
                  frameCapacity: AVAudioFrameCount(file.length)),
              let channel = buffer.int16ChannelData
        else { return nil }
        try? file.read(into: buffer)
        let n = Int(buffer.frameLength)
        guard n > 0 else { return nil }
        var out = [Float](repeating: 0, count: n)
        for i in 0 ..< n { out[i] = Float(channel[0][i]) / 32768 }
        return out
    }
}

/// sherpa-onnx offline speaker diarization: pyannote segmentation-3.0 (int8,
/// 1.5 MB) finds speech spans, a swappable zh-cn speaker embedding (CAM++ by
/// default) fingerprints them, and sherpa's clustering groups them. All
/// methods are called from the audio worker queue; processing a long meeting
/// blocks for seconds to minutes, so never call from the main actor.
final class SherpaMeetingDiarizer {
    private let sd: UnsafePointer<SherpaOnnxOfflineSpeakerDiarization>

    init?(segmentation: URL, embedding: URL, threads: Int32 = 2) {
        var cfg = SherpaOnnxOfflineSpeakerDiarizationConfig()
        cfg.segmentation.pyannote.model = cstr(segmentation.path)
        cfg.segmentation.num_threads = threads
        cfg.segmentation.debug = 0
        cfg.segmentation.provider = cstr("cpu")
        cfg.embedding.model = cstr(embedding.path)
        cfg.embedding.num_threads = threads
        cfg.embedding.debug = 0
        cfg.embedding.provider = cstr("cpu")
        cfg.clustering.num_clusters = -1   // unknown speaker count
        cfg.clustering.threshold = 0.5
        cfg.min_duration_on = 0.2
        cfg.min_duration_off = 0.5
        guard let sd = SherpaOnnxCreateOfflineSpeakerDiarization(&cfg) else { return nil }
        self.sd = sd
    }

    deinit { SherpaOnnxDestroyOfflineSpeakerDiarization(sd) }

    private func cstr(_ s: String) -> UnsafePointer<CChar>? { UnsafePointer(strdup(s)) }

    /// Speaker spans over the whole recording, sorted by start time.
    func process(_ samples: [Float]) -> [DiarizationSpan] {
        let result = samples.withUnsafeBufferPointer { buf in
            SherpaOnnxOfflineSpeakerDiarizationProcess(sd, buf.baseAddress, Int32(samples.count))
        }
        guard let result else { return [] }
        defer { SherpaOnnxOfflineSpeakerDiarizationDestroyResult(result) }
        let n = Int(SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(result))
        guard n > 0, let segs = SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(result)
        else { return [] }
        defer { SherpaOnnxOfflineSpeakerDiarizationDestroySegment(segs) }
        var out: [DiarizationSpan] = []
        out.reserveCapacity(n)
        for i in 0 ..< n {
            let s = segs[i]
            out.append(DiarizationSpan(start: Double(s.start), end: Double(s.end), speaker: Int(s.speaker)))
        }
        return out
    }
}
#else

/// No sherpa-onnx linked (current CI and any target without Vendor/): diarization
/// is simply unavailable and the meeting keeps its live speaker labels.
enum MeetingDiarization {
    static func run(wav: URL, segmentation: URL, embedding: URL) -> [DiarizationSpan]? { nil }
}
#endif

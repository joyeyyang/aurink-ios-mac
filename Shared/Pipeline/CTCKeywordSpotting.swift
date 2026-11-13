import Foundation

// Layer 8 hook: keyword spotting on the recogniser's CTC log-probabilities (CTC-WS).
// NOT IMPLEMENTED. The default spotter returns no hits, so nothing changes. A real one needs
// per-frame log-probs from the model, which the sherpa-onnx C API does not expose for Dolphin
// (needs a patched sherpa-onnx or running onnxruntime directly).

struct CTCLogProbs: Sendable {
    var frames: Int
    var vocabSize: Int
    /// frames * vocabSize values, row-major.
    var data: [Float]
    var tokens: [String]
}

struct CTCKeywordHit: Equatable, Sendable {
    var keyword: String
    var startFrame: Int
    var endFrame: Int
    /// Emit-frame-averaged alignment score; planned threshold about -4.5.
    var score: Double
}

protocol CTCKeywordSpotting {
    func spot(keywords: [String], logProbs: CTCLogProbs) -> [CTCKeywordHit]
}

struct NoOpCTCKeywordSpotter: CTCKeywordSpotting {
    func spot(keywords: [String], logProbs: CTCLogProbs) -> [CTCKeywordHit] { [] }
}

enum CTCSpotting {
    nonisolated(unsafe) static var current: any CTCKeywordSpotting = NoOpCTCKeywordSpotter()
}

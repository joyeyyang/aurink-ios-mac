import Foundation

// Model-agnostic pieces around the offline recogniser. Pure Swift, no sherpa-onnx needed,
// so they compile and run in the self-test. The sherpa bridge (ASREngine.swift) uses them.

/// Which offline model the recogniser loads. Default stays Dolphin until the user decides.
enum ASRModelKind: String, CaseIterable, Sendable {
    case dolphinBaseInt8
    case whisperSmall

    static let defaultsKey = "asrModelKind"

    static var current: ASRModelKind {
        get { ASRModelKind(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .dolphinBaseInt8 }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    /// File names inside the model folder.
    var requiredFiles: [String] {
        switch self {
        case .dolphinBaseInt8: return ["model.int8.onnx", "tokens.txt"]
        case .whisperSmall: return ["small-encoder.int8.onnx", "small-decoder.int8.onnx", "small-tokens.txt"]
        }
    }

    func isInstalled(in dir: URL) -> Bool {
        requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }
}

/// Energy gate before the recogniser: finds the speech inside a recording, drops long silence,
/// and refuses audio with no speech at all (so the model never decodes noise into text).
enum EnergyGate {
    static let sampleRate = 16000
    static let frame = 320            // 20 ms
    static let minSpeechFrames = 5    // 100 ms of speech
    static let padFrames = 10         // 200 ms kept around speech
    static let minModelSamples = 8000 // 0.5 s: never hand the model a tiny clip

    /// Returns the speech part (with padding), or nil when there is no speech.
    static func trim(_ samples: [Float]) -> [Float]? {
        guard samples.count >= frame * minSpeechFrames else { return nil }
        let n = samples.count / frame
        var rms = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var sum: Float = 0
            for j in (i * frame)..<((i + 1) * frame) { sum += samples[j] * samples[j] }
            rms[i] = (sum / Float(frame)).squareRoot()
        }
        let sorted = rms.sorted()
        let floor = sorted[n / 10]
        let threshold = max(0.008, floor * 3)
        let active = rms.map { $0 > threshold }
        // speech = at least 3 frames in a row above the threshold
        var first = -1, last = -1, run = 0, count = 0
        for i in 0..<n {
            if active[i] { run += 1 } else { run = 0 }
            if run >= 3 {
                if first < 0 { first = i - 2 }
                last = i
            }
            if active[i] { count += 1 }
        }
        guard first >= 0, count >= minSpeechFrames else { return nil }
        let lo = max(0, first - padFrames) * frame
        let hi = min(n, last + 1 + padFrames) * frame
        return Array(samples[lo..<hi])
    }

    /// Pads with silence up to the minimum length the model accepts safely.
    static func padForModel(_ samples: [Float]) -> [Float] {
        guard samples.count < minModelSamples else { return samples }
        return samples + [Float](repeating: 0, count: minModelSamples - samples.count)
    }
}

enum ASRPostprocess {
    /// Punctuation, symbols or whitespace only: treated as "no text recognised".
    static func isPunctuationOnly(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy {
            CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0)
                || CharacterSet.whitespacesAndNewlines.contains($0)
        }
    }

    /// Final transcript: nil when nothing real was heard, otherwise Traditional Chinese
    /// (Dolphin and Whisper both return mostly Simplified).
    static func finalText(raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !isPunctuationOnly(t) else { return nil }
        return ChineseNormalize.toTraditional(t)
    }
}

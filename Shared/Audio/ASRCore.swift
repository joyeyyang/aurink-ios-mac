import Foundation

// Model-agnostic pieces around the offline recogniser. Pure Swift, no sherpa-onnx needed,
// so they compile and run in the self-test. The sherpa bridge (ASREngine.swift) uses them.

/// Which offline model the recogniser loads. Default: whisper.cpp small q5_1.
enum ASRModelKind: String, CaseIterable, Sendable {
    case dolphinBaseInt8
    case whisperSmall            // sherpa-onnx Whisper (int8 onnx), not used by default
    case whisperCppSmallQ5       // whisper.cpp ggml-small-q5_1, selected for on-phone ASR
    case whisperCppMediumQ5      // whisper.cpp ggml-medium-q5_0, more accurate but slower
    case whisperCppLargeV3TurboQ5 // whisper.cpp ggml-large-v3-turbo-q5_0, best accuracy, slowest

    static let defaultsKey = "asrModelKind"

    static var current: ASRModelKind {
        get { ASRModelKind(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .whisperCppSmallQ5 }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    /// File names inside the model folder.
    var requiredFiles: [String] {
        switch self {
        case .dolphinBaseInt8: return ["model.int8.onnx", "tokens.txt"]
        case .whisperSmall: return ["small-encoder.int8.onnx", "small-decoder.int8.onnx", "small-tokens.txt"]
        case .whisperCppSmallQ5: return ["ggml-small-q5_1.bin"]
        case .whisperCppMediumQ5: return ["ggml-medium-q5_0.bin"]
        case .whisperCppLargeV3TurboQ5: return ["ggml-large-v3-turbo-q5_0.bin"]
        }
    }

    /// True for the whisper.cpp ggml tiers (small/medium/large-v3-turbo), which
    /// WhisperASREngine handles.
    var isWhisperCpp: Bool {
        self == .whisperCppSmallQ5 || self == .whisperCppMediumQ5 || self == .whisperCppLargeV3TurboQ5
    }

    /// The kind whose PRIMARY model file this catalog spec downloads (dolphin's
    /// tokens row maps to nothing, so selection controls land on the model row).
    static func forSpec(_ spec: ModelSpec) -> ASRModelKind? {
        guard spec.role == .asr else { return nil }
        return allCases.first { kind in
            kind.requiredFiles.first.map { spec.file.hasSuffix("/" + $0) } ?? false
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
    private static func normalized(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter {
            !(CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0)
              || CharacterSet.whitespacesAndNewlines.contains($0))
        })
    }

    /// True when the output is empty or only repeats (part of) the keyword prompt.
    static func isPromptEcho(_ text: String, prompt: String) -> Bool {
        let t = normalized(text)
        if t.isEmpty { return true }
        let p = normalized(prompt)
        return t.count >= 2 && p.contains(t)
    }

    /// True when one short phrase repeats many times (Whisper's typical hallucination).
    static func isRepetitionLoop(_ text: String) -> Bool {
        let c = Array(normalized(text))
        let n = c.count
        guard n >= 8 else { return false }
        for start in 0..<n {
            let maxU = min(12, (n - start) / 4)
            guard maxU >= 1 else { break }
            for u in 1...maxU {
                var reps = 1
                var pos = start + u
                while pos + u <= n && Array(c[pos..<(pos + u)]) == Array(c[start..<(start + u)]) { reps += 1; pos += u }
                if reps >= 4 && reps * u >= max(8, n / 2) { return true }
            }
        }
        return false
    }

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

/// The sentence handed to Whisper as its prompt. Hints only; echoes are dropped after decode.
enum WhisperPrompt {
    static let maxKeywords = 20
    static let maxChars = 200

    static func make(keywords: [String]) -> String {
        let base = "以下是繁體中文的語音內容"
        var picked: [String] = []
        var len = base.count + 8
        for k in keywords.prefix(maxKeywords) {
            let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !picked.contains(t), len + t.count + 1 <= maxChars else { continue }
            picked.append(t); len += t.count + 1
        }
        return picked.isEmpty ? base + "。" : base + ",可能提到:" + picked.joined(separator: "、") + "。"
    }
}

/// Splits long audio into 15 s windows with 1 s overlap (one window up to 28 s).
enum ChunkPlanner {
    static let rate = 16000
    static let single = 28 * rate
    static let window = 15 * rate
    static let overlap = rate

    static func chunks(count: Int) -> [Range<Int>] {
        guard count > single else { return [0..<count] }
        var out: [Range<Int>] = []
        var start = 0
        while start < count {
            let end = min(count, start + window)
            out.append(start..<end)
            if end == count { break }
            start = end - overlap
        }
        if out.count > 1, let last = out.last, last.count < 2 * rate {
            out.removeLast()
            let prev = out.removeLast()
            out.append(prev.lowerBound..<count)
        }
        return out
    }
}

/// Joins chunk transcripts, dropping text the 1 s overlap decoded twice.
enum TextStitcher {
    static func join(_ parts: [String]) -> String {
        var acc = Array(parts.first ?? "")
        for part in parts.dropFirst() {
            let next = Array(part)
            var cut = 0
            for k in stride(from: min(30, acc.count, next.count), through: 3, by: -1)
            where Array(acc.suffix(k)) == Array(next.prefix(k)) { cut = k; break }
            acc += next.dropFirst(cut)
        }
        return String(acc)
    }
}

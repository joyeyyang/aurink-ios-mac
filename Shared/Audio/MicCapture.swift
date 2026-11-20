import AVFoundation
import Foundation
#if os(iOS) && !AURINK_KEYBOARD
import UIKit
#endif

/// Microphone in, 16 kHz mono float32 out, with a rough loudness per chunk.
///
/// Ported from hushkey's two capture types (iOS `MicCapture`, macOS
/// `MicrophoneCapture`) into one cross-platform type: same conversion target,
/// same -55…0 dBFS level curve, so a level that "looks like speech" means the
/// same thing on both platforms.
///
/// The tap runs on a real-time audio thread: `onSamples` and `onLevel` must
/// not block and must hop elsewhere for real work. Safe to compile into the
/// keyboard extension (no UIApplication, no non-extension APIs).
final class MicCapture {
    static let sampleRate: Double = 16_000

    enum CaptureError: LocalizedError {
        case noMicrophone
        case background

        var errorDescription: String? {
            switch self {
            case .noMicrophone: return "找不到可用的麥克風。"
            // The exact wording matters: `RecordingDriverAdapter` classifies a
            // failure by it, and "bg-mic" is what makes the keyboard hand the
            // take to the app in the foreground instead of showing a dead end.
            case .background: return "iOS 不讓背景 App 錄音，請切到 Aurink 錄音"
            }
        }
    }

    private let engine = AVAudioEngine()
    private let countLock = NSLock()
    private var _capturedFrames = 0
    /// Frames delivered by the input tap since `start()`. Diagnostics only: it
    /// is how we tell "the mic was opened but iOS gave us nothing" (background
    /// capture refused) from "we got audio and the recogniser found no speech".
    var capturedFrames: Int { countLock.lock(); defer { countLock.unlock() }; return _capturedFrames }
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
    )!

    /// One converted chunk, ~0.09 s of 16 kHz mono. Called on the audio thread.
    var onSamples: (([Float]) -> Void)?
    /// Loudness of the same chunk, 0…1. Called on the audio thread, same rate.
    var onLevel: ((Float) -> Void)?

    /// RMS in dBFS mapped onto 0…1 over the -55…0 dB range, which covers
    /// speech without pinning the meter. Same curve as hushkey.
    static func level(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        let rms = (sum / Float(samples.count)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))
        return max(0, min(1, (db + 55) / 55))
    }

    /// `keepAlive` leaves the iOS audio session active on stop — meeting mode's
    /// long recordings live inside other apps' playback and must not tear the
    /// session down between segments. Ordinary dictation leaves it false.
    func start(keepAlive: Bool = false) async throws {
        countLock.lock(); _capturedFrames = 0; countLock.unlock()
        #if os(iOS) && !AURINK_KEYBOARD
        // Open it even while backgrounded: an app that holds the `audio`
        // background mode and an active session (StandbyAudio) is documented to
        // keep recording. Some iOS builds still start the engine and feed it
        // silence, so the attempt is never trusted on its own - after a second
        // `KeyboardSessionHost` checks `capturedFrames` and fails the take with
        // code "bg-mic" when nothing arrived. Judging by real frames is what
        // makes a zero-switching take possible without lying to the user when
        // the platform refuses.
        AurinkBridge.diag("mic", "start appState=\(UIApplication.shared.applicationState == .background ? "background" : "foreground")")
        #endif
        #if os(iOS)
        // Foreground takes always configure and activate here: trusting a
        // previously "armed" session without checking was wrong, because
        // standby's reassert can fail and leave the session inactive.
        let session = AVAudioSession.sharedInstance()
        #if !AURINK_KEYBOARD
        if UIApplication.shared.applicationState == .background {
            // Background takes must not try to reuse the armed session:
            // it corrupts the audio session (error 2003329396 'what') and
            // kills the silent loop that keeps the process alive.
            // Fail fast with bg-mic so the keyboard handoff path is used.
            AurinkBridge.diag("mic", "background take refused (bg-mic)")
            throw CaptureError.background
        }
        #endif
        if keepAlive {
            try session.setCategory(.playAndRecord, mode: .spokenAudio,
                                    options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker])
        } else {
            // .mixWithOthers, not .duckOthers: dictation must not kill the
            // user's music (the Typeless behavior). .measurement stays: it is
            // the raw signal whisper was tuned on.
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker])
        }
        do {
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            // A session left active in a different shape (the silent standby
            // loop, or an interruption that never reported its end) can refuse
            // a plain activate. One explicit round normally clears it, and if it
            // does not, the caller gets the real error instead of a fake start.
            AurinkBridge.diag("mic", "activate failed: \(error.localizedDescription), retrying")
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        }
        AurinkBridge.diag("mic", "cat=\(session.category.rawValue) inputAvailable=\(session.isInputAvailable) rate=\(Int(session.sampleRate))")
        #endif

        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        #if os(iOS)
        AurinkBridge.diag("mic", "input fmt=\(Int(format.sampleRate))x\(Int(format.channelCount)) available=\(AVAudioSession.sharedInstance().isInputAvailable)")
        #endif
        guard format.sampleRate > 0 else {
            throw CaptureError.noMicrophone
        }
        converter = AVAudioConverter(from: format, to: target)

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self, let converter = self.converter else { return }
            let ratio = self.target.sampleRate / format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
            guard let out = AVAudioPCMBuffer(pcmFormat: self.target, frameCapacity: capacity),
                  let channel = out.floatChannelData else { return }
            var error: NSError?
            var supplied = false
            let status = converter.convert(to: out, error: &error) { _, state in
                if supplied {
                    state.pointee = .noDataNow
                    return nil
                }
                supplied = true
                state.pointee = .haveData
                return buffer
            }
            guard status != .error, error == nil, out.frameLength > 0 else { return }
            self.countLock.lock()
            self._capturedFrames += Int(out.frameLength)
            self.countLock.unlock()
            let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(out.frameLength)))
            self.onLevel?(Self.level(of: samples))
            self.onSamples?(samples)
        }

        engine.prepare()
        // Some iOS builds fail the first engine.start() with 'what' (2003329396)
        // even in the foreground when the audio session was just activated.
        // Retry once after a brief settle; if it still fails, surface the error.
        var lastError: Error?
        for attempt in 1...2 {
            do {
                try engine.start()
                // Verify the input tap is actually receiving data.
                // Give it a moment for the first callback to fire.
                try? await Task.sleep(nanoseconds: 300_000_000)
                let frames = capturedFrames
                if frames > 0 {
                    AurinkBridge.diag("mic", "engine started, frames=\(frames) (attempt \(attempt))")
                    break
                }
                AurinkBridge.diag("mic", "engine started but 0 frames, retrying… (attempt \(attempt))")
                engine.stop()
                lastError = NSError(domain: "MicCapture", code: -1, userInfo: [NSLocalizedDescriptionKey: "engine started but no input frames"])
            } catch {
                let ns = error as NSError
                AurinkBridge.diag("mic", "engine start failed: \(ns.domain) \(ns.code) inFmt=\(Int(format.sampleRate))x\(Int(format.channelCount)) (attempt \(attempt))")
                lastError = error
                if attempt == 1 {
                    engine.stop()
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
        if capturedFrames == 0, let err = lastError {
            throw err
        }
    }

    func stop(keepAlive: Bool = false) {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        #if os(iOS)
        guard !keepAlive else { return }
        #if !AURINK_KEYBOARD
        // The standby silent loop shares this session. Deactivating it here
        // would stop that loop and let iOS suspend the process, which is what
        // the keyboard needs alive to hand a take over quickly. The engine is
        // stopped and the tap removed, so no audio is captured in between: the
        // mic only runs while a take is actually recording.
        if StandbyAudio.shared.inputReady { return }
        #endif
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

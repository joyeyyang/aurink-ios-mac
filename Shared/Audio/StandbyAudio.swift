#if os(iOS) && !AURINK_KEYBOARD
import AVFoundation
import Foundation
import OSLog

/// Keeps the app alive after the user switches to another app, so the keyboard
/// can dictate without bringing Aurink to the foreground.
///
/// Why this has to live in the app: a custom keyboard has no microphone access
/// (Apple's App Extension Programming Guide: "Custom keyboards … have no access
/// to the device microphone, so dictation input is not possible"). Recording,
/// recognition and polish therefore all have to happen in this process — and
/// iOS only lets a backgrounded app keep running while it is producing audio.
///
/// So the app renders silence through `AVAudioPlayer`: nothing is audible, the
/// session mixes with (never interrupts) other apps' audio, and the microphone
/// indicator stays off because the input side is untouched. When a dictation
/// session starts, `MicCapture` switches the category to record; this type then
/// keeps the player rolling so transcription and polish can finish in the
/// background.
///
/// Cost: the app stays resident (~the ASR model plus the polish model) instead
/// of being suspended, so it uses more battery than an idle app. That is the
/// trade the "zero switching" keyboard experience is built on, which is why it
/// has a switch in Settings.
@MainActor
final class StandbyAudio {
    static let shared = StandbyAudio()

    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "app.aurink", category: "standby"
    )

    private(set) var isRunning = false
    private var player: AVAudioPlayer?

    private init() {}

    /// Starts (or resumes) the silent loop. Safe to call repeatedly.
    func start() {
        guard !isRunning else {
            reassert()
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // .playback + mixWithOthers: keeps the process in the audio
            // background state without stealing audio from the user's music.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                let p = try AVAudioPlayer(data: Self.silentWAV())
                p.numberOfLoops = -1
                p.volume = 1
                p.prepareToPlay()
                player = p
            }
            player?.play()
            isRunning = true
            Self.log.notice("standby audio started")
            AurinkBridge.diag("standby", "started")
            observeAppLifecycle()
        } catch {
            isRunning = false
            Self.log.error("standby audio failed: \(error.localizedDescription, privacy: .public)")
            AurinkBridge.diag("standby", "start failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isRunning = false
        Self.log.notice("standby audio stopped")
        AurinkBridge.diag("standby", "stopped")
    }

    /// Puts the silent loop back after a recording session reconfigured the
    /// audio session, and returns the category to playback-only so the mic
    /// indicator goes away and other apps' audio is not left ducked.
    /// Only call when no take is recording.
    func reassert() {
        guard isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            Self.log.error("standby reassert failed: \(error.localizedDescription, privacy: .public)")
            AurinkBridge.diag("standby", "reassert failed: \(error.localizedDescription)")
        }
        if player?.isPlaying != true { player?.play() }
    }

    private func observeAppLifecycle() {
        guard !observed else { return }
        observed = true
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                // A phone call, Siri, an alarm: restart the loop when it ends.
                if type == .ended { self?.start() }
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player = nil
                self.isRunning = false
                self.start()
            }
        }
    }

    private var observed = false

    /// One second of 16-bit mono silence. Generating it in memory keeps the
    /// bundle free of a dummy asset that someone could mistake for real audio.
    private static func silentWAV(seconds: Int = 1, sampleRate: Int = 8_000) -> Data {
        let frameCount = sampleRate * seconds
        let dataBytes = frameCount * 2
        var data = Data(capacity: 44 + dataBytes)
        func append(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }

        append("RIFF")
        append(UInt32(36 + dataBytes))
        append("WAVE")
        append("fmt ")
        append(UInt32(16))
        append(UInt16(1))                                  // PCM
        append(UInt16(1))                                  // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))                     // byte rate
        append(UInt16(2))                                  // block align
        append(UInt16(16))                                 // bits per sample
        append("data")
        append(UInt32(dataBytes))
        data.append(Data(count: dataBytes))                // silence
        return data
    }
}
#endif

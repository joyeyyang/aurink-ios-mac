#if os(iOS) && !AURINK_KEYBOARD
import AVFoundation
import Foundation
import OSLog
import UIKit

/// Keeps the app alive after the user switches to another app, so the keyboard
/// can dictate without bringing Aurink to the foreground.
///
/// Why this has to live in the app: a custom keyboard has no microphone access
/// (Apple's App Extension Programming Guide: "Custom keyboards … have no access
/// to the device microphone, so dictation input is not possible"). Recording,
/// recognition and polish therefore all have to happen in this process — and
/// iOS only lets a backgrounded app keep running while it is producing audio.
///
/// Two parts:
///
/// 1. Keep-alive: the app renders silence through `AVAudioPlayer`. Nothing is
///    audible, the session mixes with (never interrupts) other apps' audio.
///
/// 2. An input-capable session, kept ready. On iOS the microphone is only
///    available to an app that is on screen - a backgrounded app gets 'what'
///    (kAudioFormatUnspecifiedError) from the engine, or silence when the
///    engine starts on an armed session (both verified on iOS 26). So a
///    keyboard take cannot record here; it is handed to the app, which the
///    user brings forward. Keeping `.playAndRecord` armed still pays off:
///    the take starts without a session change, and the silent loop is what
///    keeps this process resident so that handover starts instantly instead
///    of cold-launching.
///
/// The microphone itself is still opened per take (`RecorderModel` installs
/// the input tap on start and removes it on stop), so the status-bar mic
/// indicator appears only while something is actually recording. Between
/// takes no audio is captured: the session is armed, not listening.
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
    /// True while the active session is `.playAndRecord`: the mic permission is
    /// granted and a take can be opened without any new activation. Also tells
    /// `MicCapture.stop` to leave the session up, so the silent loop that keeps
    /// this process alive is not torn down between takes.
    ///
    /// Read from the capture queue (`MicCapture.start` runs off the main
    /// actor), so it is deliberately unchecked: a plain flag whose worst case
    /// is reading it one take too early.
    nonisolated(unsafe) private(set) var inputReady = false
    private var player: AVAudioPlayer?

    private init() {}

    /// Starts (or resumes) the silent loop and the armed session. Safe to call
    /// repeatedly; re-evaluates the mic permission every time.
    func start() {
        if isRunning {
            reassert()
            return
        }
        do {
            try configureSession()
            if player == nil {
                let p = try AVAudioPlayer(data: Self.silentWAV())
                p.numberOfLoops = -1
                p.volume = 1
                p.prepareToPlay()
                player = p
            }
            player?.play()
            isRunning = true
            Self.log.notice("standby audio started (inputReady=\(self.inputReady))")
            AurinkBridge.diag("standby", "started inputReady=\(inputReady)")
            observeAppLifecycle()
        } catch {
            isRunning = false
            inputReady = false
            Self.log.error("standby audio failed: \(error.localizedDescription, privacy: .public)")
            AurinkBridge.diag("standby", "start failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isRunning = false
        inputReady = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Self.log.notice("standby audio stopped")
        AurinkBridge.diag("standby", "stopped")
    }

    /// Restores the standby session after a take (or an interruption) changed
    /// it, and makes sure the silent loop is still rolling. Only call when no
    /// take is recording.
    func reassert() {
        guard isRunning else { return }
        // Never reconfigure the session from the background: it throws '!act'
        // (560557684) and leaves the session INACTIVE, which is worse than
        // leaving it alone - the next keyboard take would then have no session
        // to reuse. While backgrounded, only keep the silent loop rolling.
        if UIApplication.shared.applicationState != .background {
            do {
                try configureSession()
            } catch {
                Self.log.error("standby reassert failed: \(error.localizedDescription, privacy: .public)")
                AurinkBridge.diag("standby", "reassert failed: \(error.localizedDescription)")
            }
        }
        if player?.isPlaying != true { player?.play() }
    }

    /// The one place the standby session is configured. `.playAndRecord` when
    /// the mic permission is granted (armed for keyboard takes, mixing with
    /// other audio, same `.measurement` mode dictation uses so a take needs no
    /// session change at all); plain `.playback` when it is not.
    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        let wantsInput = AVAudioApplication.shared.recordPermission == .granted
        if wantsInput {
            try session.setCategory(
                .playAndRecord, mode: .measurement,
                options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker]
            )
        } else {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try session.setActive(true)
        inputReady = wantsInput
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
                self.inputReady = false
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

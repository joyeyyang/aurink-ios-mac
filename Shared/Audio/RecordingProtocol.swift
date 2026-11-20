import Foundation

/// Where one recording is in its lifecycle. Drives the UI (the 聽 glyph, the
/// clock, the keyboard strip) and tells sibling features when text is coming.
enum RecorderPhase: Equatable {
    case idle
    /// Permission request and engine startup. Not recording yet.
    case preparing
    case recording
    /// Capture has stopped; the ASR engine is finishing the tail.
    case transcribing
    /// Something the user should hear about (permission denied, no input
    /// device, engine failed to start). The message is display-ready.
    case failed(String)
}

/// What one finished recording produced.
///
/// Slice B (polish) consumes `rawText`; slice E (store) persists the whole
/// value; slice D (meeting) chains many of these. `rawText` is the honest ASR
/// transcript: it is empty when no ASR engine is installed (the stub), never
/// sample text.
struct RecordingResult {
    let id: UUID
    let startedAt: Date
    let duration: TimeInterval
    /// Raw ASR transcript of the take. Empty when the stub engine is in use.
    let rawText: String
    /// Spots the recogniser was unsure of (whisper only). Shown on the result
    /// screen as candidates; nothing auto-changes them.
    var candidates: [String] = []
    /// 16 kHz mono WAV of the take on disk, when spooling was on.
    let wavURL: URL?
}

/// The contract slices B, C and D code against.
///
/// `RecorderModel` is the live implementation and the only one that touches
/// the microphone; previews and tests can substitute their own. Everything is
/// MainActor: read properties straight from SwiftUI, wire `onResult` once at
/// the app root.
///
/// Changes to this file are owned by slice A. Need something more? Ask for a
/// change instead of editing around it.
@MainActor
protocol RecordingControlling: AnyObject {
    /// Full lifecycle. `isRecording` stays for the old call sites.
    var phase: RecorderPhase { get }
    var isRecording: Bool { get }
    /// Seconds since capture started. Ticks at 10 Hz while recording.
    var elapsed: TimeInterval { get }
    /// Live microphone loudness, 0…1, for the ink wave. ~12 updates/second.
    var level: Float { get }
    /// The words recognised so far in the open take. Empty with the stub
    /// engine; the sherpa-onnx bridge fills it from the engine's partials.
    var partialText: String { get }
    /// Frames the input tap has delivered since the take started, -1 when no
    /// capture is open. Zero after a second means iOS is not feeding this
    /// process the microphone (the background-take probe), which is a
    /// different failure from "the user said nothing".
    var capturedFrames: Int { get }
    /// The most recent finished take.
    var lastResult: RecordingResult? { get }
    /// Called once per finished take, on the main actor, after `lastResult`
    /// is set. This is the polish pipeline's entry point.
    var onResult: ((RecordingResult) -> Void)? { get set }

    func toggle()
    /// Starts a take. Asks for microphone permission first if needed.
    /// No-ops while recording or transcribing.
    func start()
    /// Ends the take and transcribes the tail. The result arrives via
    /// `onResult`; `phase` is `.transcribing` in between.
    func stop()
    /// Ends the take and throws the audio away. No result is delivered.
    func cancel()
}

extension RecordingControlling {
    /// Ends the take, with a reason for the diagnostics log ("" = the user
    /// pressed stop; anything else is the app deciding, e.g. "app left
    /// foreground"). Default: plain `stop()`.
    func stop(reason: String) { stop() }
}
